import Foundation

/** Kfz-Kennzeichen: Kürzel → Ort, Landkreis und Bundesland (Kennzeichen-Spiel). Daten offline in `Resources/Plates.json`. */
struct Plate: Equatable {
    let code: String
    /** Herkunft des Kürzels, tragende Buchstaben in `*…*` („*WO*lf*R*atshausen“); leer = frei gewählt. */
    let origin: String
    let districts: [String]
    /** „DE-BY“; bei wenigen Kürzeln zwei Länder, leer bei Bundesbehörden. */
    let states: [String]

    /** Herkunft in Stücken: fett = Buchstabe im Kürzel. */
    var originParts: [(text: String, bold: Bool)] {
        origin.components(separatedBy: "*").enumerated()
            .map { (text: $0.element, bold: $0.offset % 2 == 1) }
            .filter { !$0.text.isEmpty }
    }

    /** Ohne Hervorhebung, normal geschrieben: „*WO*lf*R*atshausen“ → „Wolfratshausen“. */
    var plainOrigin: String {
        var result = ""
        for part in originParts {
            for letter in part.text {
                let insideWord = part.bold && (result.last?.isLetter ?? false)
                result += insideWord ? letter.lowercased() : String(letter)
            }
        }
        return result
    }

    /** Name für Listen: Herkunft, sonst der erste Kreis. */
    var title: String { plainOrigin.isEmpty ? (districts.first ?? code) : plainOrigin }
}

enum Plates {
    /** Alle Kürzel; wird erst beim ersten Zugriff geladen. */
    static let all: [String: Plate] = {
        guard let url = Bundle.main.url(forResource: "Plates", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return parse(data)
    }()

    static func parse(_ data: Data) -> [String: Plate] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: [Any]] else { return [:] }
        var result: [String: Plate] = [:]
        for (code, entry) in root where entry.count == 3 {
            result[code] = Plate(code: code, origin: entry[0] as? String ?? "", districts: entry[1] as? [String] ?? [],
                                 states: (entry[2] as? [String] ?? []).map { "DE-" + $0 })
        }
        return result
    }

    /** Eingabe → Kürzel: „wor-ab 12“, „WOR AB“ und „wor“ werden zu „WOR“. */
    static func normalize(_ text: String) -> String {
        let letters = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(with: Locale(identifier: "de_DE"))
        let first = letters.prefix { $0.isLetter }
        return String(first.prefix(3))
    }

    /** Kürzel, die mit [prefix] beginnen, kurze zuerst (Vorschläge beim Tippen). */
    static func suggestions(_ prefix: String, in plates: [String: Plate], limit: Int = 8) -> [Plate] {
        guard !prefix.isEmpty else { return [] }
        return plates.values.filter { $0.code.hasPrefix(prefix) }
            .sorted { ($0.code.count, $0.code) < ($1.code.count, $1.code) }
            .prefix(limit).map { $0 }
    }

    /** Wie viele Kürzel gehören zu diesem Land? */
    static func count(state: String, in plates: [String: Plate]) -> Int {
        plates.values.filter { $0.states.contains(state) }.count
    }

    /** Anzahl der Kürzel je Land (einmal gezählt, die Übersicht fragt oft danach). */
    static let totals: [String: Int] = all.values.reduce(into: [:]) { totals, plate in
        for state in plate.states { totals[state, default: 0] += 1 }
    }

    /** Alle Kürzel eines Landes, alphabetisch. */
    static func plates(in state: String) -> [Plate] {
        all.values.filter { $0.states.contains(state) }.sorted { $0.code.localizedCompare($1.code) == .orderedAscending }
    }

    // MARK: - Ausland

    struct Country: Equatable {
        /** Nationalitätszeichen („A“, „CH“). */
        let sign: String
        /** Ländercode für Name und Flagge („AT“). */
        let iso: String
    }

    static let countries: [Country] = [
        ("A", "AT"), ("AL", "AL"), ("AND", "AD"), ("B", "BE"), ("BG", "BG"), ("BIH", "BA"), ("CH", "CH"), ("CY", "CY"),
        ("CZ", "CZ"), ("DK", "DK"), ("E", "ES"), ("EST", "EE"), ("F", "FR"), ("FIN", "FI"), ("FL", "LI"), ("GR", "GR"),
        ("H", "HU"), ("HR", "HR"), ("I", "IT"), ("IRL", "IE"), ("IS", "IS"), ("L", "LU"), ("LT", "LT"), ("LV", "LV"),
        ("M", "MT"), ("MC", "MC"), ("MD", "MD"), ("MNE", "ME"), ("N", "NO"), ("NL", "NL"), ("NMK", "MK"), ("P", "PT"),
        ("PL", "PL"), ("RKS", "XK"), ("RO", "RO"), ("RSM", "SM"), ("S", "SE"), ("SK", "SK"), ("SLO", "SI"), ("SRB", "RS"),
        ("TR", "TR"), ("UA", "UA"), ("UK", "GB"),
    ].map { Country(sign: $0.0, iso: $0.1) }

    static func country(sign: String) -> Country? { countries.first { $0.sign == sign } }
}

/** Ein gesehenes Kennzeichen in der Sammlung. */
struct SeenPlate: Codable, Hashable, Identifiable {
    let code: String
    let foreign: Bool
    var firstSeen: Date
    var count: Int

    /** „D:WOR“ bzw. „X:CH“ — „B“ ist sonst Berlin und Belgien zugleich. */
    var id: String { (foreign ? "X:" : "D:") + code }
}

/** Reihenfolge im Sammelalbum. */
enum PlateSort: String, CaseIterable, Identifiable {
    case newest, name, count
    var id: String { rawValue }

    var label: String {
        switch self {
        case .newest: return L("Neueste")
        case .name: return L("A–Z")
        case .count: return L("Am häufigsten")
        }
    }

    /** Die Sammlung liegt schon mit dem neuesten Kennzeichen zuerst vor. */
    func apply(_ plates: [SeenPlate]) -> [SeenPlate] {
        switch self {
        case .newest: return plates
        case .name: return plates.sorted { $0.code.localizedCompare($1.code) == .orderedAscending }
        case .count: return plates.sorted { ($1.count, $0.code) < ($0.count, $1.code) }
        }
    }
}

/** Stand des Spiels. */
struct PlateProgress {
    let german: Int
    let countries: Int
    /** Land („DE-BY“) → gesammelte Kürzel. */
    let byState: [String: Int]

    init(_ seen: [SeenPlate], plates: [String: Plate]) {
        german = seen.filter { !$0.foreign }.count
        countries = seen.filter(\.foreign).count
        var counts: [String: Int] = [:]
        for entry in seen where !entry.foreign {
            for state in plates[entry.code]?.states ?? [] { counts[state, default: 0] += 1 }
        }
        byState = counts
    }

    /** Bundesländer mit mindestens einem Kennzeichen. */
    var states: Int { byState.count }
}
