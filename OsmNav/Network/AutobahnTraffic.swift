import Foundation

// MARK: - Modell

/** Art einer Verkehrsmeldung der Autobahn GmbH. */
enum TrafficEventKind: String, Equatable {
    case jam, slow, accident, warning, closure, rampClosure, roadworks

    /** Passende Warnung für die Navi-Leiste/Ansage. */
    var hazardKind: HazardKind {
        switch self {
        case .jam: return .trafficJam
        case .slow: return .slowTraffic
        case .accident: return .accident
        case .warning: return .trafficWarning
        case .closure: return .closure
        case .rampClosure: return .rampClosure
        case .roadworks: return .roadworks
        }
    }

    var label: String { hazardKind.label }
    var symbol: String { hazardKind.symbol }

    /** Farbe auf der Karte (Linie + Plakette). */
    var colorHex: UInt32 {
        switch self {
        case .jam, .accident: return 0xD32F2F
        case .slow: return 0xF57C00
        case .warning: return 0xFBC02D
        case .closure, .rampClosure: return 0x7B1414
        case .roadworks: return 0xFF8F00
        }
    }

    /** Gruppe für die Kartenebene (je Gruppe eine Linienfarbe). */
    var mapGroup: String {
        switch self {
        case .jam, .accident: return "jam"
        case .slow, .warning: return "slow"
        case .closure, .rampClosure: return "closure"
        case .roadworks: return "roadworks"
        }
    }

    /** Stau, stockender Verkehr, Unfall, sonstige Gefahr. */
    var isTrafficFlow: Bool { self == .jam || self == .slow || self == .accident || self == .warning }
    var isClosure: Bool { self == .closure || self == .rampClosure }
}

/** Eine Meldung (Stau, Sperrung, Baustelle) mit Verlauf auf der Autobahn. */
struct TrafficEvent: Identifiable, Equatable {
    let id: String
    let kind: TrafficEventKind
    /** „A7“ */
    let road: String
    /** „A7 | Leubastal - Füssen“ */
    let title: String
    /** „Ulm -> Füssen/Reutte“ */
    let subtitle: String
    /** Beschreibung (ohne Leerzeilen). */
    let details: [String]
    /** „Reisezeitverlust“ in Minuten, falls gemeldet. */
    let delayMinutes: Int?
    /** „Durchschnittsgeschwindigkeit“ in km/h, falls gemeldet. */
    let averageKmh: Int?
    /** Verlauf in Fahrtrichtung (kann leer sein, dann nur [point]). */
    let line: [LatLon]
    let point: LatLon

    /** „+18 min“ / „Ø 30 km/h“ — Zusatz in der Navi-Leiste. */
    var shortDetail: String? {
        if let delayMinutes, delayMinutes > 0 { return String(localized: "+\(delayMinutes) min") }
        if let averageKmh { return String(localized: "Ø \(averageKmh) km/h") }
        return nil
    }

    /** Text für die Detailanzeige (Tipp auf die Karte / Liste). */
    var fullText: String {
        ([subtitle.trimmingCharacters(in: .whitespaces)] + details).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/** Meldung, die auf der eigenen Route liegt (Strecke ab Routenstart). */
struct TrafficOnRoute: Identifiable, Equatable {
    let event: TrafficEvent
    /** Beginn auf der Route (m ab Routenstart). */
    let along: Double
    /** Ende auf der Route. */
    let alongEnd: Double
    var id: String { event.id }
}

/** Ladesäule oder Rast-/Lkw-Parkplatz an der Autobahn. */
struct AutobahnPoi: Identifiable, Equatable {
    enum Kind: String { case charger, parking }
    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let details: [String]
    let point: LatLon

    var symbol: String { kind == .charger ? "bolt.car.fill" : "parkingsign" }
    var colorHex: UInt32 { kind == .charger ? 0x2E7D32 : 0x2962FF }
    var fullText: String {
        ([subtitle.trimmingCharacters(in: .whitespaces)] + details).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/** Alles, was für eine Route von der Autobahn-API geladen wurde. */
struct RouteTraffic: Equatable {
    let routeId: UUID
    /** Alle Meldungen der befahrenen Autobahnen (beide Richtungen) — für die Karte. */
    let events: [TrafficEvent]
    /** Davon auf der eigenen Route, nach Strecke sortiert. */
    let onRoute: [TrafficOnRoute]
    let pois: [AutobahnPoi]
    let loadedAt: Date

    /** Summe der gemeldeten Verzögerungen (Stau, stockender Verkehr, Unfall) auf der Route. */
    var totalDelayMinutes: Int {
        onRoute.filter { $0.event.kind.isTrafficFlow }.compactMap(\.event.delayMinutes).reduce(0, +)
    }
}

// MARK: - Abruf

/**
 * Offene Schnittstelle der Autobahn GmbH des Bundes (verkehr.autobahn.de) — kostenlos, ohne Schlüssel.
 * Liefert je Autobahn Warnungen (Stau, Unfall, Gefahr), Sperrungen, Baustellen, Ladesäulen und
 * Lkw-Parkplätze; nur deutsche Autobahnen, keine Live-Geschwindigkeit. Webcams sind dort leer.
 */
actor AutobahnClient {

    static let shared = AutobahnClient()

    enum Service: String, CaseIterable {
        case warning, closure, roadworks
        case charger = "electric_charging_station"
        case parking = "parking_lorry"

        /** So lange gilt eine geladene Antwort. */
        var maxAge: TimeInterval {
            switch self {
            case .warning: return 3 * 60
            case .closure: return 10 * 60
            case .roadworks: return 30 * 60
            case .charger, .parking: return 12 * 3600
            }
        }

        /** Schlüssel des Arrays in der Antwort. */
        var arrayKey: String { rawValue }
    }

    /** Ausgewertete Antwort eines Dienstes für eine Autobahn. */
    struct Batch {
        var events: [TrafficEvent] = []
        var pois: [AutobahnPoi] = []
    }

    private static let base = "https://verkehr.autobahn.de/o/autobahn/"
    private let session = HTTP.session(requestTimeout: 15)
    private var cache: [String: (at: Date, batch: Batch)] = [:]

    /** Meldungen/Orte einer Autobahn; bei Fehlern leer (eine fehlende Autobahn soll nichts blockieren). */
    func batch(road: String, service: Service) async -> Batch {
        let key = "\(road)/\(service.rawValue)"
        if let hit = cache[key], Date().timeIntervalSince(hit.at) < service.maxAge { return hit.batch }
        guard let url = URL(string: Self.base + road + "/services/" + service.rawValue),
              let data = try? await HTTP.data(session, for: URLRequest(url: url)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root[service.arrayKey] as? [[String: Any]] else {
            return cache[key]?.batch ?? Batch()
        }
        var batch = Batch()
        switch service {
        case .warning, .closure, .roadworks:
            batch.events = items.compactMap { AutobahnParser.event($0, road: road, service: service) }
        case .charger, .parking:
            batch.pois = items.compactMap { AutobahnParser.poi($0, service: service) }
        }
        cache[key] = (Date(), batch)
        return batch
    }

    /** Lädt die gewünschten Dienste für alle [roads] (parallel). */
    func load(roads: [String], services: Set<Service>) async -> (events: [TrafficEvent], pois: [AutobahnPoi]) {
        var events: [TrafficEvent] = []
        var pois: [AutobahnPoi] = []
        await withTaskGroup(of: Batch.self) { group in
            for road in roads {
                for service in services {
                    group.addTask { await self.batch(road: road, service: service) }
                }
            }
            for await batch in group {
                events.append(contentsOf: batch.events)
                pois.append(contentsOf: batch.pois)
            }
        }
        // Dieselbe Meldung kann bei zwei Autobahnen stehen (Kreuze) → einmal.
        var seen = Set<String>()
        events = events.filter { seen.insert($0.id).inserted }
        var seenPois = Set<String>()
        pois = pois.filter { seenPois.insert($0.id).inserted }
        return (events, pois)
    }

    /** Autobahnen der Route aus den Straßennummern der Schritte („A 7“, „A 7; E 45“ → „A7“). */
    static func roads(of route: OsrmRoute) -> [String] {
        var result: [String] = []
        for step in route.legs.flatMap(\.steps) {
            guard let ref = step.ref, !ref.isEmpty else { continue }
            for road in roads(inRef: ref) where !result.contains(road) { result.append(road) }
        }
        return result
    }

    static func roads(inRef ref: String) -> [String] {
        ref.split(whereSeparator: { $0 == ";" || $0 == "," || $0 == "/" }).compactMap { part -> String? in
            let compact = part.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "")
            guard compact.count >= 2, compact.count <= 4, compact.first == "A",
                  compact.dropFirst().allSatisfy(\.isNumber) else { return nil }
            return compact
        }
    }
}

// MARK: - Auswertung der Antwort

enum AutobahnParser {

    static func event(_ item: [String: Any], road: String, service: AutobahnClient.Service) -> TrafficEvent? {
        guard let id = item["identifier"] as? String else { return nil }
        // Erst später gültige Baustellen/Sperrungen ignorieren.
        if bool(item["future"]) { return nil }
        let displayType = (item["display_type"] as? String ?? "").uppercased()
        let details = (item["description"] as? [String] ?? [])
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let text = details.joined(separator: "\n")
        let kind: TrafficEventKind
        switch service {
        case .closure:
            kind = displayType == "CLOSURE_ENTRY_EXIT" ? .rampClosure : .closure
        case .roadworks:
            kind = .roadworks
        default:
            if text.localizedCaseInsensitiveContains("Unfall") {
                kind = .accident
            } else if text.localizedCaseInsensitiveContains("Stillstand") || text.localizedCaseInsensitiveContains("Stau") {
                kind = .jam
            } else if text.localizedCaseInsensitiveContains("Stockend") || text.localizedCaseInsensitiveContains("Angespannte Verkehrslage")
                        || text.localizedCaseInsensitiveContains("zähfließend") {
                kind = .slow
            } else if text.localizedCaseInsensitiveContains("Vollsperrung") {
                kind = .closure
            } else {
                kind = .warning
            }
        }
        let line = geometry(item["geometry"])
        guard let point = coordinate(item["coordinate"]) ?? line.first else { return nil }
        return TrafficEvent(
            id: id,
            kind: kind,
            road: road,
            title: (item["title"] as? String ?? road).trimmingCharacters(in: .whitespaces),
            subtitle: (item["subtitle"] as? String ?? "").trimmingCharacters(in: .whitespaces),
            details: details,
            delayMinutes: delayMinutes(in: details),
            averageKmh: number(after: "Durchschnittsgeschwindigkeit", in: details),
            line: line,
            point: point
        )
    }

    static func poi(_ item: [String: Any], service: AutobahnClient.Service) -> AutobahnPoi? {
        guard let id = item["identifier"] as? String, let point = coordinate(item["coordinate"]) else { return nil }
        let details = (item["description"] as? [String] ?? [])
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return AutobahnPoi(
            id: id,
            kind: service == .charger ? .charger : .parking,
            title: (item["title"] as? String ?? "").trimmingCharacters(in: .whitespaces),
            subtitle: (item["subtitle"] as? String ?? "").trimmingCharacters(in: .whitespaces),
            details: details,
            point: point
        )
    }

    /** „Reisezeitverlust: 18 Minuten“, „… 1 Stunde 5 Minuten“ → Minuten. */
    static func delayMinutes(in lines: [String]) -> Int? {
        guard let line = lines.first(where: { $0.contains("Reisezeitverlust") }) else { return nil }
        let hours = number(before: ["Stunde", "Std"], in: line) ?? 0
        let minutes = number(before: ["Minute", "Min"], in: line) ?? 0
        let total = hours * 60 + minutes
        return total > 0 ? total : nil
    }

    /** Erste Zahl nach „[label]“ in einer der Zeilen. */
    private static func number(after label: String, in lines: [String]) -> Int? {
        guard let line = lines.first(where: { $0.contains(label) }),
              let range = line.range(of: label) else { return nil }
        let digits = line[range.upperBound...].drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(digits)
    }

    /** Zahl direkt vor einem der Wörter („18 Minuten“). */
    private static func number(before words: [String], in line: String) -> Int? {
        for word in words {
            guard let range = line.range(of: word) else { continue }
            let before = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            let digits = String(before.reversed().prefix { $0.isNumber }.reversed())
            if let value = Int(digits) { return value }
        }
        return nil
    }

    private static func bool(_ value: Any?) -> Bool {
        if let b = value as? Bool { return b }
        if let s = value as? String { return s.lowercased() == "true" }
        if let n = value as? NSNumber { return n.boolValue }
        return false
    }

    private static func double(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    /** {"lat": …, "long": …} (Zahlen oder Texte). */
    private static func coordinate(_ value: Any?) -> LatLon? {
        guard let dict = value as? [String: Any],
              let lat = double(dict["lat"]), let lon = double(dict["long"] ?? dict["lon"]),
              lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180, !(lat == 0 && lon == 0) else { return nil }
        return LatLon(lat, lon)
    }

    /** GeoJSON-LineString/MultiLineString → Punkte ([lon, lat]). */
    private static func geometry(_ value: Any?) -> [LatLon] {
        guard let dict = value as? [String: Any] else { return [] }
        let type = dict["type"] as? String ?? ""
        var raw: [[Any]] = []
        if type == "LineString" {
            raw = dict["coordinates"] as? [[Any]] ?? []
        } else if type == "MultiLineString" {
            raw = (dict["coordinates"] as? [[[Any]]] ?? []).flatMap { $0 }
        }
        return raw.compactMap { pair -> LatLon? in
            guard pair.count >= 2, let lon = double(pair[0]), let lat = double(pair[1]) else { return nil }
            return LatLon(lat, lon)
        }
    }
}

// MARK: - Abgleich mit der Route

/**
 * Legt Meldungen auf die Route. Die Meldungen haben einen Verlauf in Fahrtrichtung; die Gegenfahrbahn
 * liegt oft nur 15–30 m daneben. Deshalb zählt eine Meldung nur, wenn mehrere ihrer Punkte dicht an der
 * Route liegen UND in derselben Richtung aufeinander folgen.
 */
struct TrafficMatcher {
    private let line: [LatLon]
    private let cumulative: [Double]
    /** Raster (≈ 1 km) → Segmente der Route, die es berühren. */
    private var cells: [Int64: [Int]] = [:]
    private static let cellSize = 0.01
    static let maxOffset = 45.0

    init(line: [LatLon], cumulative: [Double]) {
        self.line = line
        self.cumulative = cumulative
        guard line.count >= 2 else { return }
        for i in 0..<(line.count - 1) {
            let a = line[i], b = line[i + 1]
            let (x0, y0) = Self.cell(a), (x1, y1) = Self.cell(b)
            for x in min(x0, x1)...max(x0, x1) {
                for y in min(y0, y1)...max(y0, y1) {
                    cells[Self.key(x, y), default: []].append(i)
                }
            }
        }
    }

    private static func cell(_ p: LatLon) -> (Int, Int) {
        (Int((p.longitude / cellSize).rounded(.down)), Int((p.latitude / cellSize).rounded(.down)))
    }

    private static func key(_ x: Int, _ y: Int) -> Int64 { Int64(x) << 32 | Int64(UInt32(bitPattern: Int32(truncatingIfNeeded: y))) }

    /** Strecke ab Routenstart + Abstand zur Route; nil = weit weg. */
    func project(_ p: LatLon) -> (along: Double, offset: Double)? {
        let (cx, cy) = Self.cell(p)
        var best: (along: Double, offset: Double)?
        var visited = Set<Int>()
        for dx in -1...1 {
            for dy in -1...1 {
                for i in cells[Self.key(cx + dx, cy + dy)] ?? [] where visited.insert(i).inserted {
                    let foot = GeoUtils.closestPointOnSegment(p, line[i], line[i + 1])
                    let offset = GeoUtils.distanceMeters(p, foot)
                    if offset < (best?.offset ?? .greatestFiniteMagnitude) {
                        best = (cumulative[i] + GeoUtils.distanceMeters(line[i], foot), offset)
                    }
                }
            }
        }
        return best
    }

    func match(_ event: TrafficEvent) -> TrafficOnRoute? {
        let path = event.line.count >= 2 ? event.line : [event.point]
        if path.count == 1 {
            // Nur ein Punkt: Richtung unbekannt → nur ganz dicht an der Route.
            guard let hit = project(path[0]), hit.offset <= 20 else { return nil }
            return TrafficOnRoute(event: event, along: hit.along, alongEnd: hit.along)
        }
        // Bis zu 9 gleichmäßig verteilte Punkte des Verlaufs.
        let lengths = AlongRouteSearch.cumulativeDistances(path)
        let length = lengths.last ?? 0
        let sampleCount = length < 60 ? 2 : 9
        // Gesperrte Aus-/Auffahrt: zählt nur, wenn die Route die Rampe ganz befährt — sonst trifft die
        // neben der Fahrbahn einmündende Rampe auch Routen, die einfach vorbeifahren.
        let ramp = event.kind == .rampClosure
        let maxOffset = ramp ? 20 : Self.maxOffset
        var hits: [Double] = []
        for k in 0..<sampleCount {
            let d = length * Double(k) / Double(sampleCount - 1)
            let p = AlongRouteSearch.point(at: d, on: path, cumulative: lengths)
            if let hit = project(p), hit.offset <= maxOffset { hits.append(hit.along) }
        }
        guard hits.count >= (ramp ? sampleCount : min(3, sampleCount)), let first = hits.first, let last = hits.last else { return nil }
        // Gleiche Richtung: die Punkte folgen auf der Route vorwärts aufeinander. Gemessen (A8): eigene
        // Fahrbahn 0–11 m neben der Route, Gegenfahrbahn 11–20 m — der Abstand allein trennt sie nicht,
        // die Richtung schon (Gegenrichtung läuft rückwärts).
        for (a, b) in zip(hits, hits.dropFirst()) where b < a - 30 { return nil }
        if length >= 60, last - first < min(length * 0.5, 200) { return nil }
        return TrafficOnRoute(event: event, along: hits.min() ?? first, alongEnd: hits.max() ?? last)
    }

    func matchAll(_ events: [TrafficEvent]) -> [TrafficOnRoute] {
        events.compactMap { match($0) }.sorted { $0.along < $1.along }
    }
}

// MARK: - Sperrung umfahren

enum TrafficDetour {
    /**
     * Kleine Sperrflächen (≈ 24 × 24 m) auf dem gesperrten Abschnitt — Valhalla meidet jede Straße, die
     * eine davon schneidet. Klein, damit die Gegenfahrbahn und Nebenstraßen frei bleiben.
     */
    static func polygons(for events: [TrafficEvent]) -> [[LatLon]] {
        events.flatMap { event -> [[LatLon]] in
            let path = event.line.count >= 2 ? event.line : [event.point]
            let lengths = AlongRouteSearch.cumulativeDistances(path)
            let length = lengths.last ?? 0
            let fractions: [Double] = length < 100 ? [0.5] : [0.3, 0.7]
            return fractions.map { box(around: path.count == 1 ? path[0] : AlongRouteSearch.point(at: length * $0, on: path, cumulative: lengths)) }
        }
    }

    private static func box(around p: LatLon, halfMeters: Double = 12) -> [LatLon] {
        let dLat = halfMeters / 111_320
        let dLon = halfMeters / (111_320 * max(cos(p.latitude * .pi / 180), 0.01))
        return [
            LatLon(p.latitude - dLat, p.longitude - dLon),
            LatLon(p.latitude - dLat, p.longitude + dLon),
            LatLon(p.latitude + dLat, p.longitude + dLon),
            LatLon(p.latitude + dLat, p.longitude - dLon),
            LatLon(p.latitude - dLat, p.longitude - dLon),
        ]
    }
}
