import Foundation

/** Ein Ort, zu dem es etwas zu erzählen gibt. */
struct GuidePlace: Identifiable, Equatable {
    /** Wikidata-Nummer, sonst „de:Titel“ — bei Flüssen gleich für den ganzen Lauf (nur einmal erzählen). */
    let id: String
    let name: String
    let category: GuideCategory
    /** Mitte; bei Gewässern irgendein Punkt des Verlaufs. */
    let point: LatLon
    /** Ab dieser Entfernung wird erzählt. */
    let radius: Double
    let wikipedia: String?
    let wikidata: String?
    /** Verlauf (nur Flüsse/Kanäle). */
    var lines: [[LatLon]] = []

    static func == (a: GuidePlace, b: GuidePlace) -> Bool { a.id == b.id }

    /** Entfernung zum Ort bzw. zum nächsten Stück Fluss. */
    func distance(from p: LatLon) -> Double {
        guard !lines.isEmpty else { return GeoUtils.distanceMeters(p, point) }
        return nearest(to: p).distance
    }

    func nearest(to p: LatLon) -> (point: LatLon, distance: Double) {
        var best = (point: point, distance: GeoUtils.distanceMeters(p, point))
        for line in lines where line.count >= 2 {
            for i in 0..<(line.count - 1) {
                let foot = GeoUtils.closestPointOnSegment(p, line[i], line[i + 1])
                let d = GeoUtils.distanceMeters(p, foot)
                if d < best.distance { best = (foot, d) }
            }
        }
        return best
    }

    /** Kreuzt die Strecke vor dem Auto [path] das Gewässer? */
    func crosses(_ path: [LatLon]) -> Bool {
        guard path.count >= 2 else { return false }
        let west = path.map(\.longitude).min()!, east = path.map(\.longitude).max()!
        let south = path.map(\.latitude).min()!, north = path.map(\.latitude).max()!
        for line in lines where line.count >= 2 {
            for i in 0..<(line.count - 1) {
                let a = line[i], b = line[i + 1]
                if max(a.longitude, b.longitude) < west || min(a.longitude, b.longitude) > east
                    || max(a.latitude, b.latitude) < south || min(a.latitude, b.latitude) > north { continue }
                for j in 0..<(path.count - 1) where Self.intersects(a, b, path[j], path[j + 1]) { return true }
            }
        }
        return false
    }

    private static func intersects(_ a: LatLon, _ b: LatLon, _ c: LatLon, _ d: LatLon) -> Bool {
        func side(_ p: LatLon, _ q: LatLon, _ r: LatLon) -> Double {
            (q.longitude - p.longitude) * (r.latitude - p.latitude) - (q.latitude - p.latitude) * (r.longitude - p.longitude)
        }
        return side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0
    }
}

/** Fertige Geschichte zum Vorlesen und Nachlesen. */
struct GuideStory: Identifiable, Equatable {
    let place: GuidePlace
    /** Einstieg („Gleich überquerst du …“), Einleitung, Überleitung, Geschichte — Satz für Satz. */
    let sentences: [String]
    let articleURL: URL?
    var id: String { place.id }
    var text: String { sentences.joined(separator: " ") }
}

/**
 * Datenquellen des Reiseführers: Orte, Burgen, Flüsse … mit Wikidata-Nummer aus OpenStreetMap (Overpass)
 * und die Texte aus Wikipedia (CC BY-SA 4.0, Quelle steht in der Anzeige). Der Standort geht nur grob
 * gerundet (≈ 1 km) an Overpass, Wikipedia erfährt nur den Titel des Artikels.
 */
enum GuideClient {
    private static let session = HTTP.session(requestTimeout: 15)

    static func places(around center: LatLon, radius: Int) async throws -> [GuidePlace] {
        let around = String(format: "(around:%d,%.2f,%.2f)", radius, center.latitude, center.longitude)
        let query = """
        [out:json][timeout:25];
        (node["place"~"^(city|town|village|hamlet|suburb)$"]["wikidata"]\(around);
        nwr["historic"~"^(castle|ruins|monastery|fort|city_gate|palace|manor|archaeological_site|monument)$"]["wikidata"]\(around);
        nwr["amenity"~"^(place_of_worship|monastery)$"]["wikidata"]\(around);
        nwr["tourism"~"^(museum|attraction|zoo|theme_park|viewpoint)$"]["wikidata"]\(around);
        nwr["natural"~"^(peak|water|cave_entrance)$"]["wikidata"]\(around);
        nwr["man_made"~"^(bridge|tower|lighthouse|windmill|watermill)$"]["wikidata"]\(around););
        out tags center qt 1200;
        way["waterway"~"^(river|canal)$"]["name"]\(around)->.w;
        .w out tags geom qt;
        rel(bw.w)["type"="waterway"];
        out tags;
        """
        return try parse(try await OverpassClient.rawQuery(query, retryCount: 1))
    }

    static func parse(_ data: Data) throws -> [GuidePlace] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let elements = root["elements"] as? [[String: Any]] else { throw AppError.parse }
        // Die Wikipedia-Angabe eines Flusses steht meist an der Relation, der Verlauf an den Wegen.
        var rivers: [String: (wikipedia: String?, wikidata: String)] = [:]
        for el in elements where el["type"] as? String == "relation" {
            guard let tags = el["tags"] as? [String: String], tags["type"] == "waterway", let name = tags["name"],
                  let wikidata = tags["wikidata"] else { continue }
            rivers[name] = (tags["wikipedia"], wikidata)
        }
        var seen = Set<String>(), result: [GuidePlace] = [], water: [String: GuidePlace] = [:]
        for el in elements {
            guard let tags = el["tags"] as? [String: String], tags["type"] != "waterway",
                  let name = tags["name"], !name.isEmpty, let category = GuideCategory(tags: tags) else { continue }
            if category.isWater {
                let line = ((el["geometry"] as? [[String: Any]]) ?? []).compactMap { p -> LatLon? in
                    guard let lat = p["lat"] as? Double, let lon = p["lon"] as? Double else { return nil }
                    return LatLon(lat, lon)
                }
                guard line.count >= 2 else { continue }
                let known = rivers[name] ?? tags["wikidata"].map { (tags["wikipedia"], $0) }
                guard let known else { continue }
                if water[known.wikidata] == nil {
                    water[known.wikidata] = GuidePlace(id: known.wikidata, name: name, category: category, point: line[0], radius: 300,
                                                       wikipedia: known.wikipedia, wikidata: known.wikidata)
                }
                water[known.wikidata]?.lines.append(line)
                continue
            }
            let center = el["center"] as? [String: Any]
            guard let wikidata = tags["wikidata"], let lat = (el["lat"] as? Double) ?? (center?["lat"] as? Double),
                  let lon = (el["lon"] as? Double) ?? (center?["lon"] as? Double), seen.insert(wikidata).inserted else { continue }
            result.append(GuidePlace(id: wikidata, name: name, category: category, point: LatLon(lat, lon),
                                     radius: radius(category, place: tags["place"]), wikipedia: tags["wikipedia"], wikidata: wikidata))
        }
        return result + water.values.filter { !seen.contains($0.id) }.sorted { $0.id < $1.id }
    }

    private static func radius(_ category: GuideCategory, place: String?) -> Double {
        switch category {
        case .city: return place == "city" ? 3500 : 2200
        case .village: return place == "village" ? 1300 : 800
        case .castle: return 2500
        case .mountain: return 3000
        case .lake: return 2000
        case .sight: return 1200
        case .bridge: return 800
        case .church, .museum: return 600
        case .river, .canal: return 300
        }
    }

    // MARK: - Wikipedia

    struct Article { let title: String; let extract: String; let url: URL? }

    static func article(for place: GuidePlace, language: String) async throws -> Article {
        guard let title = try await title(for: place, language: language) else { throw AppError.noResults }
        let url = HTTP.url("https://\(language).wikipedia.org/w/api.php", [
            ("action", "query"), ("format", "json"), ("formatversion", "2"), ("prop", "extracts"), ("explaintext", "1"),
            ("exsectionformat", "wiki"), ("redirects", "1"), ("titles", title),
        ])
        let data = try await HTTP.data(session, for: URLRequest(url: url))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let query = root["query"] as? [String: Any], let page = (query["pages"] as? [[String: Any]])?.first,
              let extract = page["extract"] as? String, !extract.isEmpty else { throw AppError.noResults }
        let name = page["title"] as? String ?? title
        let path = name.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return Article(title: name, extract: extract, url: URL(string: "https://\(language).wikipedia.org/wiki/\(path)"))
    }

    /** Artikelname in der App-Sprache: direkt aus OSM oder über Wikidata. */
    private static func title(for place: GuidePlace, language: String) async throws -> String? {
        if let tag = place.wikipedia, tag.hasPrefix("\(language):") {
            return String(tag.dropFirst(language.count + 1)).components(separatedBy: "#").first
        }
        guard let id = place.wikidata?.components(separatedBy: ";").first else { return nil }
        let url = HTTP.url("https://www.wikidata.org/w/api.php", [
            ("action", "wbgetentities"), ("format", "json"), ("ids", id), ("props", "sitelinks"), ("sitefilter", "\(language)wiki"),
        ])
        let data = try await HTTP.data(session, for: URLRequest(url: url))
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entity = (root["entities"] as? [String: Any])?[id] as? [String: Any],
              let links = entity["sitelinks"] as? [String: Any],
              let link = links["\(language)wiki"] as? [String: Any] else { return nil }
        return link["title"] as? String
    }

    static func story(for place: GuidePlace, side: GuideText.Side, length: GuideLength, number: Int) async throws -> GuideStory {
        let english = AppLanguage.isEnglish
        let article = try await article(for: place, language: AppLanguage.code)
        guard let text = GuideText.story(article.extract, category: place.category, length: length, english: english) else { throw AppError.noResults }
        var sentences = [GuideText.opening(name: place.name, category: place.category, side: side, intro: article.extract, english: english)]
        sentences += text.intro
        if !text.story.isEmpty { sentences += [GuideText.bridge(number, english: english)] + text.story }
        return GuideStory(place: place, sentences: sentences, articleURL: article.url)
    }
}
