import Foundation

/** Arten der Unwetterwarnungen (je Art ein Schalter). */
enum WeatherWarningKind: String, CaseIterable, Identifiable {
    case wind, thunder, rain, ice, fog

    var id: String { rawValue }

    var label: String {
        switch self {
        case .wind: return L("Sturm")
        case .thunder: return L("Gewitter")
        case .rain: return L("Starkregen")
        case .ice: return L("Schnee und Glätte")
        case .fog: return L("Nebel")
        }
    }
    var symbol: String {
        switch self {
        case .wind: return "wind"
        case .thunder: return "cloud.bolt.rain.fill"
        case .rain: return "cloud.heavyrain.fill"
        case .ice: return "snowflake"
        case .fog: return "cloud.fog.fill"
        }
    }

    /** Aus den DWD-Feldern `EC_GROUP`/`EVENT`; nil = fürs Fahren nicht wichtig (Frost, Hitze, UV). */
    static func from(group: String, event: String) -> WeatherWarningKind? {
        let text = group.uppercased() + " " + event.uppercased()
        if text.contains("THUNDER") || text.contains("GEWITTER") || text.contains("TORNADO") { return .thunder }
        if text.contains("SLIPPER") || text.contains("SNOW") || text.contains("GLÄTTE") || text.contains("SCHNEE")
            || text.contains("GLATTEIS") { return .ice }
        if text.contains("RAIN") || text.contains("REGEN") || text.contains("THAW") || text.contains("TAUWETTER") { return .rain }
        if text.contains("WIND") || text.contains("STURM") || text.contains("ORKAN") || text.contains("BÖEN") { return .wind }
        if text.contains("FOG") || text.contains("NEBEL") { return .fog }
        return nil
    }
}

/** Eine amtliche Warnung des Deutschen Wetterdienstes. */
struct WeatherWarning {
    let id: String
    let kind: WeatherWarningKind
    /** 1 = Wetterwarnung, 2 = markantes Wetter, 3 = Unwetter, 4 = extremes Unwetter. */
    let level: Int
    let event: String
    let text: String
    let instruction: String
    let onset: Date
    let expires: Date
    /** Gilt erst ab dieser Höhe (m), 0 = überall. */
    let minAltitude: Int
    /** Flächen: je Fläche Außenring und Löcher. */
    let areas: [Area]

    struct Area {
        let rings: [[LatLon]]
        let bounds: BoundingBox

        init?(rings: [[LatLon]]) {
            guard let outer = rings.first, outer.count >= 3 else { return nil }
            self.rings = rings
            let lats = outer.map(\.latitude), lons = outer.map(\.longitude)
            bounds = BoundingBox(south: lats.min()!, north: lats.max()!, west: lons.min()!, east: lons.max()!)
        }

        func contains(_ p: LatLon) -> Bool {
            guard p.latitude >= bounds.south, p.latitude <= bounds.north,
                  p.longitude >= bounds.west, p.longitude <= bounds.east else { return false }
            var inside = false
            for ring in rings {
                var j = ring.count - 1
                for i in ring.indices {
                    let a = ring[i], b = ring[j]
                    if (a.latitude > p.latitude) != (b.latitude > p.latitude),
                       p.longitude < (b.longitude - a.longitude) * (p.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude {
                        inside.toggle()
                    }
                    j = i
                }
            }
            return inside
        }
    }

    func contains(_ point: LatLon) -> Bool { areas.contains { $0.contains(point) } }

    /** „STURMBÖEN“ → „Sturmböen“ (auf Englisch die Art, der DWD schreibt nur deutsch). */
    var title: String {
        if AppLanguage.isEnglish { return kind.label }
        return event.lowercased().components(separatedBy: " ").map { word in
            ["und", "mit", "vor", "in", "bis", "durch"].contains(word) ? word : word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    static func levelLabel(_ level: Int) -> String {
        switch level {
        case 4: return L("Extremes Unwetter")
        case 3: return L("Unwetter")
        case 2: return L("Markantes Wetter")
        default: return L("Wetterwarnung")
        }
    }

    /** Warnfarben des DWD. */
    static func colorHex(_ level: Int) -> UInt32 {
        switch level {
        case 4: return 0x880E4F
        case 3: return 0xE53935
        case 2: return 0xFB8C00
        default: return 0xF9C300
        }
    }
}

/** Eine Warnung auf der Route: von/bis in Metern ab Routenstart. */
struct WeatherWarningOnRoute: Identifiable {
    let warning: WeatherWarning
    let from: Double
    let to: Double
    var id: String { "\(warning.id)|\(Int(from / 1000))" }

    /** Nur in höheren Lagen: wird aufgelistet, aber nicht angesagt. */
    var onlyHighGround: Bool { warning.minAltitude >= 300 }
}

enum WeatherWarningParser {
    static func parse(_ data: Data) -> [WeatherWarning]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else { return nil }
        let dates = ISO8601DateFormatter()
        return features.compactMap { feature in
            guard let p = feature["properties"] as? [String: Any], let geometry = feature["geometry"] as? [String: Any],
                  (p["STATUS"] as? String ?? "Actual") == "Actual", (p["MSGTYPE"] as? String ?? "Alert") != "Cancel" else { return nil }
            let event = p["EVENT"] as? String ?? ""
            guard let kind = WeatherWarningKind.from(group: p["EC_GROUP"] as? String ?? "", event: event),
                  let onset = (p["ONSET"] as? String ?? p["EFFECTIVE"] as? String).flatMap({ dates.date(from: $0) }),
                  let expires = (p["EXPIRES"] as? String).flatMap({ dates.date(from: $0) }) else { return nil }
            let level: Int
            switch p["SEVERITY"] as? String {
            case "Extreme": level = 4
            case "Severe": level = 3
            case "Moderate": level = 2
            default: level = 1
            }
            let areas = polygons(geometry).compactMap { WeatherWarning.Area(rings: $0) }
            guard !areas.isEmpty else { return nil }
            let feet = (p["ALTITUDE"] as? NSNumber)?.doubleValue ?? 0
            return WeatherWarning(id: p["IDENTIFIER"] as? String ?? UUID().uuidString, kind: kind, level: level, event: event,
                                  text: p["DESCRIPTION"] as? String ?? "", instruction: p["INSTRUCTION"] as? String ?? "",
                                  onset: onset, expires: expires, minAltitude: Int((feet * 0.3048 / 10).rounded()) * 10, areas: areas)
        }
    }

    private static func polygons(_ geometry: [String: Any]) -> [[[LatLon]]] {
        func ring(_ raw: [[Double]]) -> [LatLon] { raw.compactMap { $0.count >= 2 ? LatLon($0[1], $0[0]) : nil } }
        switch geometry["type"] as? String {
        case "Polygon": return [(geometry["coordinates"] as? [[[Double]]] ?? []).map(ring)]
        case "MultiPolygon": return (geometry["coordinates"] as? [[[[Double]]]] ?? []).map { $0.map(ring) }
        default: return []
        }
    }
}

/** Welche Warnungen gelten, wenn man dort vorbeikommt? Rechnet auf dem iPhone, die Route verlässt es nicht. */
enum WeatherWarningMatcher {
    /** Lücken bis hierher gelten als dieselbe Strecke (Gemeindegrenzen). */
    private static let gapMeters = 8000.0
    /** Spielraum, weil Ankunftszeit und Warnbeginn ungenau sind. */
    private static let tolerance: TimeInterval = 20 * 60

    static func match(_ warnings: [WeatherWarning], line: [LatLon], duration: TimeInterval, departure: Date,
                      startAlong: Double = 0) -> [WeatherWarningOnRoute] {
        guard line.count >= 2, !warnings.isEmpty else { return [] }
        let samples = sample(line)
        guard let total = samples.last?.along, total > 0 else { return [] }
        var result: [WeatherWarningOnRoute] = []
        for warning in warnings {
            var open: (from: Double, to: Double)?
            func close() {
                if let stretch = open { result.append(WeatherWarningOnRoute(warning: warning, from: stretch.from, to: stretch.to)) }
                open = nil
            }
            for sample in samples where sample.along >= startAlong - 500 {
                let time = departure.addingTimeInterval(duration * max(0, sample.along - startAlong) / max(1, total - startAlong))
                guard time >= warning.onset.addingTimeInterval(-tolerance), time <= warning.expires,
                      warning.contains(sample.point) else { continue }
                if let stretch = open, sample.along - stretch.to <= gapMeters {
                    open = (stretch.from, sample.along)
                } else {
                    close()
                    open = (sample.along, sample.along)
                }
            }
            close()
        }
        return merged(result).sorted { ($0.from, -$0.warning.level) < ($1.from, -$1.warning.level) }
    }

    /** Gleiche Art und Stufe direkt hintereinander (Nachbarkreise) ist für den Fahrer eine Warnung. */
    private static func merged(_ list: [WeatherWarningOnRoute]) -> [WeatherWarningOnRoute] {
        var result: [WeatherWarningOnRoute] = []
        for item in list.sorted(by: { $0.from < $1.from }) {
            if let index = result.lastIndex(where: {
                $0.warning.kind == item.warning.kind && $0.warning.level == item.warning.level
                    && $0.onlyHighGround == item.onlyHighGround && item.from - $0.to <= gapMeters
            }) {
                let old = result[index]
                result[index] = WeatherWarningOnRoute(warning: old.warning, from: old.from, to: max(old.to, item.to))
            } else {
                result.append(item)
            }
        }
        return result
    }

    /** Punkte alle ≈ 500 m, auf langen Routen höchstens 2000. */
    private static func sample(_ line: [LatLon]) -> [(point: LatLon, along: Double)] {
        let cumulative = AlongRouteSearch.cumulativeDistances(line)
        let total = cumulative.last ?? 0
        let spacing = max(500, total / 2000)
        var result: [(point: LatLon, along: Double)] = []
        var index = 0, next = 0.0
        while next < total {
            while index < line.count - 2, cumulative[index + 1] < next { index += 1 }
            let length = cumulative[index + 1] - cumulative[index]
            let f = length > 0 ? (next - cumulative[index]) / length : 0
            let a = line[index], b = line[index + 1]
            result.append((LatLon(a.latitude + (b.latitude - a.latitude) * f, a.longitude + (b.longitude - a.longitude) * f), next))
            next += spacing
        }
        result.append((line[line.count - 1], total))
        return result
    }
}

/**
 * Warnungen für ganz Deutschland (Geodaten des DWD, CC BY 4.0, Quellenangabe „Deutscher Wetterdienst“
 * Pflicht). Der Dienst braucht rund 25 s und liefert ≈ 500 KB, deshalb höchstens alle 15 Minuten.
 */
enum WeatherWarningClient {
    static let refresh: TimeInterval = 15 * 60
    private static let session = HTTP.session(requestTimeout: 90)

    private static var request: URLRequest {
        URLRequest(url: HTTP.url("https://maps.dwd.de/geoserver/dwd/ows", [
            ("service", "WFS"), ("version", "2.0.0"), ("request", "GetFeature"),
            ("typeName", "dwd:Warnungen_Gemeinden_vereinigt"), ("outputFormat", "application/json"),
        ]))
    }

    static func load() async throws -> [WeatherWarning] {
        let data = try await HTTP.data(session, for: request)
        guard let warnings = WeatherWarningParser.parse(data) else { throw AppError.parse }
        return warnings
    }
}

/** Texte für Liste und Routen-Panel. */
enum WeatherWarningText {
    /** „km 12 bis 45“, mit Zusatz bei Warnungen nur für höhere Lagen. */
    static func place(_ item: WeatherWarningOnRoute) -> String {
        let from = Int((item.from / 1000).rounded()), to = Int((item.to / 1000).rounded())
        let stretch = from == to ? L("bei km %lld", from) : L("km %lld bis %lld", from, to)
        return item.onlyHighGround ? stretch + " · " + L("nur oberhalb %lld m", item.warning.minAltitude) : stretch
    }

    static func period(_ warning: WeatherWarning) -> String {
        L("%@ bis %@", Fmt.smart(warning.onset), Fmt.smart(warning.expires))
    }
}
