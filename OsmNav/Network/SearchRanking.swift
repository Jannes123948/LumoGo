import Foundation

/**
 * Ordnet Online-Treffer: „Mc donalds“ brachte Straßen in Indien und Flüsse in den USA statt der Filiale im
 * Nachbarort (Nutzermeldung). Gibt es passende Geschäfte in der Nähe, stehen sie nach Entfernung oben.
 */
enum SearchRanking {

    struct Hit {
        let result: SearchResult
        /** Art in OpenStreetMap: „amenity“, „shop“, „place“, „highway“ … */
        let osmKey: String
        let name: String
    }

    static let nearMeters = 75_000.0
    private static let businessKeys: Set<String> = ["amenity", "shop", "leisure", "tourism", "office", "craft", "healthcare"]
    /** Diese Arten bleiben auch weit weg sinnvoll (Städte, Sehenswürdigkeiten, Bahnhöfe). */
    private static let travelKeys: Set<String> = ["place", "boundary", "tourism", "historic", "natural", "railway", "aeroway"]

    /** „Mc donalds“/„MC Donald“ → „Mcdonalds“: Mit Leerzeichen findet kein Suchdienst die Kette. */
    static func cleaned(_ query: String) -> String {
        query.replacingOccurrences(of: #"(?i)\bmc\s+(?=\p{L})"#, with: "Mc", options: .regularExpression)
    }

    /** Wörter zusammengeschrieben („Kauf land“ → „Kaufland“) für einen zweiten Versuch; nil = nicht sinnvoll. */
    static func joined(_ query: String) -> String? {
        let words = query.split(whereSeparator: { $0.isWhitespace })
        guard (2...3).contains(words.count), !query.contains(where: { $0.isNumber || $0 == "," }) else { return nil }
        return words.joined()
    }

    static func hasNear(_ hits: [Hit], near: LatLon) -> Bool {
        hits.contains { GeoUtils.distanceMeters(near, $0.result.point) <= nearMeters }
    }

    static func arranged(_ hits: [Hit], query: String, near: LatLon?) -> [SearchResult] {
        guard let near = near else { return hits.map { $0.result } }
        let close = hits.filter { GeoUtils.distanceMeters(near, $0.result.point) <= nearMeters }
        let far = hits.filter { GeoUtils.distanceMeters(near, $0.result.point) > nearMeters }
        let wanted = nameKey(query)
        func matches(_ hit: Hit) -> Bool { businessKeys.contains(hit.osmKey) && nameKey(hit.name).contains(wanted) }
        // Nur wenn wirklich ein Geschäft gemeint ist — sonst fiele bei einer fernen Adresse das Ziel weg.
        guard !wanted.isEmpty, let first = close.first(where: { $0.osmKey != "landuse" }), matches(first) else {
            return (close + far).map { $0.result }
        }
        let branches = sorted(close.filter(matches).map { $0.result }, near: near)
        let others = close.filter { !matches($0) && $0.osmKey != "landuse" }
        let worthwhile = far.filter { travelKeys.contains($0.osmKey) }
        return branches + (others + worthwhile).map { $0.result }
    }

    static func sorted(_ results: [SearchResult], near: LatLon?) -> [SearchResult] {
        guard let near = near else { return results }
        return results.map { ($0, GeoUtils.distanceMeters(near, $0.point)) }.sorted { $0.1 < $1.1 }.map { $0.0 }
    }

    /** Filialen aus Overpass zuerst; dieselbe Filiale aus der Ortssuche (≤ 80 m, gleicher Name) nicht doppelt. */
    static func merged(_ branches: [SearchResult], _ results: [SearchResult]) -> [SearchResult] {
        branches + results.filter { result in
            !branches.contains { branch in
                let key = firstPart(branch.displayName)
                return !key.isEmpty && firstPart(result.displayName) == key && GeoUtils.distanceMeters(branch.point, result.point) <= 80
            }
        }
    }

    /** Name vor Ort, Adresse oder Öffnungszeit: „McDonald's (Ratzeburg) · geöffnet“ → „mcdonalds“. */
    private static func firstPart(_ displayName: String) -> String {
        nameKey(displayName.components(separatedBy: CharacterSet(charactersIn: ",(·")).first ?? "")
    }

    /** Klein, ohne Akzente, Leer- und Satzzeichen: „McDonald’s“ = „mcdonalds“. */
    private static func nameKey(_ name: String) -> String {
        String(name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber })
    }
}
