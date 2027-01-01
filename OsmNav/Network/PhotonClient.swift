import Foundation

/**
 * Suche beim Tippen über Photon (komoot, OpenStreetMap-Daten): findet schon Wortanfänge („Ratze“ →
 * Ratzeburg) und bevorzugt Orte in der Nähe des Standorts. Nominatim kennt nur ganze Wörter — „Ratze“
 * lieferte dort eine Straße „Ratze“ irgendwo, nicht das nahe Ratzeburg.
 */
enum PhotonClient {

    private static let session = HTTP.session(requestTimeout: 8)

    static func search(_ query: String, near: LatLon?) async throws -> [SearchResult] {
        let query = SearchRanking.cleaned(query)
        let hits = try await fetch(query, near: near)
        // Nichts in der Nähe: zusammengeschrieben noch einmal („Kauf land“), nahe Treffer davon zuerst.
        if let near = near, !SearchRanking.hasNear(hits, near: near), let joined = SearchRanking.joined(query),
           let more = try? await fetch(joined, near: near), SearchRanking.hasNear(more, near: near) {
            return SearchRanking.arranged(more, query: joined, near: near)
        }
        return SearchRanking.arranged(hits, query: query, near: near)
    }

    private static func fetch(_ query: String, near: LatLon?) async throws -> [SearchRanking.Hit] {
        var params: [(String, String)] = [
            ("q", query),
            ("limit", "8"),
            ("lang", AppLanguage.code),
        ]
        if let near = near {
            params.append(("lat", String(format: "%.5f", near.latitude)))
            params.append(("lon", String(format: "%.5f", near.longitude)))
            // Nähe stark gewichten (Standard 0.2): Orte in der Umgebung vor gleichnamigen weit weg.
            params.append(("location_bias_scale", "0.5"))
        }
        let data = try await HTTP.data(session, for: URLRequest(url: HTTP.url("https://photon.komoot.io/api/", params)))
        guard let root = try? JSONDecoder().decode(Root.self, from: data) else { throw AppError.parse }
        return root.features.compactMap { feature in
            guard feature.geometry.coordinates.count >= 2 else { return nil }
            let p = feature.properties
            var bbox: BoundingBox?
            // Photon: extent = [West, Nord, Ost, Süd].
            if let e = p.extent, e.count == 4 {
                bbox = BoundingBox(south: min(e[1], e[3]), north: max(e[1], e[3]), west: min(e[0], e[2]), east: max(e[0], e[2]))
            }
            let result = SearchResult(displayName: displayName(p), lat: feature.geometry.coordinates[1],
                                      lon: feature.geometry.coordinates[0], boundingBox: bbox)
            return SearchRanking.Hit(result: result, osmKey: p.osm_key ?? "", name: p.name ?? "")
        }
    }

    /** „Name, Straße 12, 23879 Mölln, Schleswig-Holstein, Deutschland“ — wie Nominatims display_name. */
    private static func displayName(_ p: Properties) -> String {
        let street = [p.street, p.housenumber].compactMap { $0 }.joined(separator: " ")
        let place = [p.postcode, p.city ?? p.district].compactMap { $0 }.joined(separator: " ")
        var parts: [String] = []
        for part in [p.name ?? "", street, place, p.state ?? "", p.country ?? ""] where !part.isEmpty {
            // Ort selbst („Ratzeburg“) nicht doppelt als Name und Stadt.
            if parts.last == part || (part == p.city && p.name == p.city) { continue }
            parts.append(part)
        }
        return parts.joined(separator: ", ")
    }

    private struct Root: Decodable {
        let features: [Feature]
    }

    private struct Feature: Decodable {
        let properties: Properties
        let geometry: Geometry
    }

    private struct Geometry: Decodable {
        let coordinates: [Double]
    }

    private struct Properties: Decodable {
        let name: String?
        let street: String?
        let housenumber: String?
        let postcode: String?
        let city: String?
        let district: String?
        let state: String?
        let country: String?
        let extent: [Double]?
        let osm_key: String?
    }
}
