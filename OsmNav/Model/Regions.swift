import Foundation

/** Bundesland („DE-BY“) oder Land („AT“). */
struct Region: Equatable, Identifiable {
    let id: String

    var isGermanState: Bool { id.hasPrefix("DE-") }
    var country: String { isGermanState ? "DE" : id }

    var name: String {
        if let state = Self.states[id] { return L(state.name) }
        return Self.countryName(id)
    }

    static func countryName(_ code: String) -> String {
        code == "GB" ? L("Großbritannien") : (AppLanguage.locale.localizedString(forRegionCode: code) ?? code)
    }

    /** Flagge als Emoji (aus dem Ländercode). */
    static func flag(_ code: String) -> String {
        String(String.UnicodeScalarView(code.unicodeScalars.compactMap { UnicodeScalar(0x1F1E6 + $0.value - 65) }))
    }

    /** „in Bayern“, „im Saarland“, „in der Schweiz“ — auf Englisch „to Bavaria“. */
    private static func place(_ id: String, _ name: String) -> String {
        if AppLanguage.isEnglish { return id == "NL" ? "to the Netherlands" : "to \(name)" }
        switch id {
        case "DE-SL": return "im \(name)"
        case "CH", "SK": return "in der \(name)"
        case "NL": return "in den Niederlanden"
        default: return "in \(name)"
        }
    }

    static func welcome(_ id: String) -> String {
        let region = Region(id: id)
        return AppLanguage.isEnglish ? "Welcome \(place(id, region.name))!" : "Willkommen \(place(id, region.name))!"
    }

    static func welcome(country: String) -> String {
        AppLanguage.isEnglish ? "Welcome \(place(country, countryName(country)))!" : "Willkommen \(place(country, countryName(country)))!"
    }

    /** Landesfarben (Streifen von oben nach unten) — bewusst ohne Wappen, deren Nutzung ist geschützt. */
    var stripes: [UInt32] { Self.states[id]?.colors ?? [] }
    var capital: String? { Self.states[id]?.capital }

    struct State { let name: String; let capital: String?; let colors: [UInt32] }

    static let states: [String: State] = [
        "DE-BW": State(name: "Baden-Württemberg", capital: "Stuttgart", colors: [0x1A1A1A, 0xFFD100]),
        "DE-BY": State(name: "Bayern", capital: "München", colors: [0xFFFFFF, 0x0098D4]),
        "DE-BE": State(name: "Berlin", capital: nil, colors: [0xE2001A, 0xFFFFFF, 0xE2001A]),
        "DE-BB": State(name: "Brandenburg", capital: "Potsdam", colors: [0xE2001A, 0xFFFFFF]),
        "DE-HB": State(name: "Bremen", capital: nil, colors: [0xE2001A, 0xFFFFFF, 0xE2001A, 0xFFFFFF]),
        "DE-HH": State(name: "Hamburg", capital: nil, colors: [0xE2001A, 0xFFFFFF, 0xE2001A]),
        "DE-HE": State(name: "Hessen", capital: "Wiesbaden", colors: [0xE2001A, 0xFFFFFF]),
        "DE-MV": State(name: "Mecklenburg-Vorpommern", capital: "Schwerin", colors: [0x0066B3, 0xFFFFFF, 0xFFD100, 0xFFFFFF, 0xE2001A]),
        "DE-NI": State(name: "Niedersachsen", capital: "Hannover", colors: [0x1A1A1A, 0xE2001A, 0xFFD100]),
        "DE-NW": State(name: "Nordrhein-Westfalen", capital: "Düsseldorf", colors: [0x009036, 0xFFFFFF, 0xE2001A]),
        "DE-RP": State(name: "Rheinland-Pfalz", capital: "Mainz", colors: [0x1A1A1A, 0xE2001A, 0xFFD100]),
        "DE-SL": State(name: "Saarland", capital: "Saarbrücken", colors: [0x1A1A1A, 0xE2001A, 0xFFD100]),
        "DE-SN": State(name: "Sachsen", capital: "Dresden", colors: [0xFFFFFF, 0x009036]),
        "DE-ST": State(name: "Sachsen-Anhalt", capital: "Magdeburg", colors: [0xFFD100, 0x1A1A1A]),
        "DE-SH": State(name: "Schleswig-Holstein", capital: "Kiel", colors: [0x0066B3, 0xFFFFFF, 0xE2001A]),
        "DE-TH": State(name: "Thüringen", capital: "Erfurt", colors: [0xFFFFFF, 0xE2001A]),
    ]
}

/** Verkehrsregeln für Pkw beim Grenzübertritt (ohne Gewähr). Tempo als Text, `nil` = keine Autobahn. */
struct CountryRules {
    let town: String
    let rural: String
    let motorway: String?
    let toll: String
    var notes: [String] = []

    var speedText: String {
        if let motorway { return L("Innerorts %@, außerorts %@, Autobahn %@.", town, rural, motorway) }
        return L("Innerorts %@, außerorts %@.", town, rural)
    }

    var spoken: String { ([speedText, toll] + notes).joined(separator: " ") }

    static func rules(_ country: String) -> CountryRules? {
        let vignette = L("Auf Autobahnen brauchst du eine Vignette.")
        let toll = L("Autobahnen kosten Maut.")
        let free = L("Für Pkw gibt es keine allgemeine Maut.")
        let light = L("Licht auch am Tag einschalten.")
        let zero = L("Es gilt null Promille.")
        switch country {
        case "DE": return CountryRules(town: "50", rural: "100", motorway: L("Richtgeschwindigkeit 130"), toll: free)
        case "AT": return CountryRules(town: "50", rural: "100", motorway: "130", toll: L("Auf Autobahnen und Schnellstraßen brauchst du eine Vignette, einige Tunnel und Pässe kosten extra."))
        case "CH": return CountryRules(town: "50", rural: "80", motorway: "120", toll: vignette, notes: [light, L("Blitzer-Warner sind verboten.")])
        case "LI": return CountryRules(town: "50", rural: "80", motorway: nil, toll: free, notes: [light])
        case "FR": return CountryRules(town: "50", rural: "80", motorway: "130", toll: toll, notes: [L("Bei Regen auf der Autobahn höchstens 110."), L("Manche Städte verlangen eine Umweltplakette.")])
        case "LU": return CountryRules(town: "50", rural: "90", motorway: "130", toll: free, notes: [L("Bei Regen auf der Autobahn höchstens 110.")])
        case "BE": return CountryRules(town: "50", rural: L("70 in Flandern, 90 in der Wallonie"), motorway: "120", toll: free, notes: [L("Einige Städte haben Umweltzonen mit Anmeldung.")])
        case "NL": return CountryRules(town: "50", rural: "80", motorway: L("tagsüber 100"), toll: free)
        case "DK": return CountryRules(town: "50", rural: "80", motorway: "130", toll: L("Maut nur auf der Storebælt- und der Øresundbrücke."), notes: [light])
        case "PL": return CountryRules(town: "50", rural: "90", motorway: "140", toll: L("Einige Autobahnabschnitte kosten Maut."), notes: [light])
        case "CZ": return CountryRules(town: "50", rural: "90", motorway: "130", toll: L("Auf Autobahnen brauchst du eine elektronische Vignette."), notes: [light, zero])
        case "SK": return CountryRules(town: "50", rural: "90", motorway: "130", toll: L("Auf Autobahnen brauchst du eine elektronische Vignette."), notes: [light, zero])
        case "HU": return CountryRules(town: "50", rural: "90", motorway: "130", toll: L("Auf Autobahnen brauchst du eine elektronische Vignette."), notes: [L("Außerorts Licht auch am Tag einschalten."), zero])
        case "SI": return CountryRules(town: "50", rural: "90", motorway: "130", toll: L("Auf Autobahnen brauchst du eine elektronische Vignette."), notes: [light])
        case "HR": return CountryRules(town: "50", rural: "90", motorway: "130", toll: toll)
        case "IT": return CountryRules(town: "50", rural: "90", motorway: "130", toll: toll, notes: [L("Bei Regen auf der Autobahn höchstens 110."), L("Außerorts Licht auch am Tag einschalten."), L("Viele Altstädte sind für fremde Autos gesperrt.")])
        case "ES": return CountryRules(town: L("30 bis 50"), rural: "90", motorway: "120", toll: L("Einige Autobahnen kosten Maut."))
        case "PT": return CountryRules(town: "50", rural: "90", motorway: "120", toll: toll)
        case "SE": return CountryRules(town: "50", rural: L("70 bis 100"), motorway: L("110 bis 120"), toll: L("Maut in Stockholm und Göteborg und auf einzelnen Brücken."), notes: [light])
        case "NO": return CountryRules(town: "50", rural: "80", motorway: L("90 bis 110"), toll: L("Viele Straßen kosten Maut, sie wird automatisch erfasst."), notes: [light])
        case "GB": return CountryRules(town: L("30 Meilen pro Stunde"), rural: L("60 Meilen pro Stunde"), motorway: L("70 Meilen pro Stunde"), toll: L("London und andere Städte verlangen eine City-Maut."), notes: [L("Achtung, Linksverkehr!")])
        case "IE": return CountryRules(town: "50", rural: L("60 bis 100"), motorway: "120", toll: L("Einige Autobahnen kosten Maut."), notes: [L("Achtung, Linksverkehr!")])
        default: return nil
        }
    }
}

/**
 * In welchem Bundesland/Land liegt ein Punkt? Vereinfachte Grenzen aus OpenStreetMap liegen in der App
 * (`Regions.json`, Koordinaten × 10 000 als Differenzen) — ohne Netz und ohne den Standort zu senden.
 * Genauigkeit ≈ 300 m; Löcher (Berlin in Brandenburg) zählen über gerade/ungerade.
 */
enum RegionLookup {
    private struct Shape {
        let id: String
        let rings: [[(x: Double, y: Double)]]
        let west: Double, east: Double, south: Double, north: Double
    }
    private struct Raw: Decodable {
        let id: String
        let rings: [[Int]]
    }

    /** Nur für Tests: Daten statt aus dem Bundle. */
    static var testData: Data?

    private static let shapes: [Shape] = {
        guard let data = testData ?? Bundle.main.url(forResource: "Regions", withExtension: "json").flatMap({ try? Data(contentsOf: $0) }),
              let raw = try? JSONDecoder().decode([Raw].self, from: data) else { return [] }
        return raw.map { item in
            let rings = item.rings.map { flat -> [(x: Double, y: Double)] in
                var x = 0, y = 0
                return stride(from: 0, to: flat.count - 1, by: 2).map { i in
                    x += flat[i]
                    y += flat[i + 1]
                    return (Double(x) / 10_000, Double(y) / 10_000)
                }
            }
            let points = rings.flatMap { $0 }
            return Shape(id: item.id, rings: rings, west: points.map(\.x).min() ?? 0, east: points.map(\.x).max() ?? 0,
                         south: points.map(\.y).min() ?? 0, north: points.map(\.y).max() ?? 0)
        }
    }()

    /** Im Hintergrund vorladen, damit der erste Fix nicht warten muss. */
    static func warmUp() { Task.detached(priority: .utility) { _ = shapes.count } }

    static func region(at p: LatLon) -> String? {
        let x = p.longitude, y = p.latitude
        return shapes.first { shape in
            guard x >= shape.west, x <= shape.east, y >= shape.south, y <= shape.north else { return false }
            var inside = false
            for ring in shape.rings {
                var j = ring.count - 1
                for i in ring.indices {
                    let a = ring[i], b = ring[j]
                    if (a.y > y) != (b.y > y), x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
                    j = i
                }
            }
            return inside
        }?.id
    }
}

/**
 * Erkennt Grenzübertritte: Ein neues Gebiet gilt erst nach drei Prüfungen und 300 m, sonst löste eine
 * Straße entlang der Grenze dauernd Ansagen aus. Wer innerhalb von 20 Minuten zurückfährt, hört nichts.
 */
struct BorderDetector {
    struct Crossing: Equatable {
        let from: String
        let to: String
        /** Gerade erst dort gewesen (Pendeln über die Grenze) → nicht ansagen. */
        let recentlySeen: Bool
    }

    private(set) var current: String?
    private var candidate: (id: String, first: LatLon, count: Int)?
    private var lastCheck: LatLon?
    private var leftAt: [String: Date] = [:]

    mutating func update(_ position: LatLon, now: Date = Date(), lookup: (LatLon) -> String? = RegionLookup.region) -> Crossing? {
        if let last = lastCheck {
            let moved = GeoUtils.distanceMeters(last, position)
            guard moved >= 100 else { return nil }
            // Sprung (App war zu, GPS-Ausreißer): neu anfangen statt eine Grenze zu melden.
            if moved > 5000 {
                current = nil
                candidate = nil
            }
        }
        lastCheck = position
        guard let id = lookup(position) else { return nil }
        guard let from = current else {
            current = id
            return nil
        }
        guard id != from else {
            candidate = nil
            return nil
        }
        if candidate?.id != id { candidate = (id, position, 0) }
        candidate?.count += 1
        guard let seen = candidate, seen.count >= 3, GeoUtils.distanceMeters(seen.first, position) >= 300 else { return nil }
        candidate = nil
        current = id
        let recent = leftAt[id].map { now.timeIntervalSince($0) < 20 * 60 } ?? false
        leftAt[from] = now
        return Crossing(from: from, to: id, recentlySeen: recent)
    }
}
