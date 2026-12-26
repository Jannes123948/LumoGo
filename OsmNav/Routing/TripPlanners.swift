import Foundation

/** Stück einer Linie zwischen zwei Strecken ab Anfang, mit Zwischenpunkten an den Enden. */
enum LineSlice {
    static func slice(_ line: [LatLon], cumulative: [Double], from: Double, to: Double) -> [LatLon] {
        guard line.count >= 2, let total = cumulative.last, to > from else { return [] }
        let start = max(0, from), end = min(total, to)
        guard end > start else { return [] }
        var result = [AlongRouteSearch.point(at: start, on: line, cumulative: cumulative)]
        for i in line.indices where cumulative[i] > start && cumulative[i] < end { result.append(line[i]) }
        result.append(AlongRouteSearch.point(at: end, on: line, cumulative: cumulative))
        return result
    }
}

// MARK: - Tankplaner

/** Tankstelle mit Bewertung: Was bringt sie gegenüber dem Tanken ohne Umweg? */
struct FuelOption: Identifiable, Equatable {
    let place: AlongRoutePlace
    /** Ersparnis in Euro nach Abzug des Umwegs; nil = Preise unbekannt. */
    let netSaving: Double?
    /** Restreichweite bei Ankunft an der Tankstelle (km). */
    let rangeLeftKm: Double
    var recommended = false
    var id: String { place.id }

    /** Umweg lohnt sich: mindestens 1 € und 20 Cent je Minute. */
    var worthIt: Bool { netSaving.map { $0 >= 1 && $0 >= Double(place.detourMinutes) * 0.2 } ?? false }
}

enum FuelPlanner {
    /** So weit vor dem Reichweiten-Ende wird gesucht (mehr überlastet die Server). */
    static let windowMeters = 200_000.0

    /** Suchbereich auf der Route; nil = Reichweite reicht bis zum Ziel. */
    static func window(rangeKm: Double, reserveKm: Double, routeMeters: Double) -> (from: Double, to: Double)? {
        let reach = max(rangeKm - reserveKm, 5) * 1000
        guard reach < routeMeters else { return nil }
        return (max(0, reach - windowMeters), reach)
    }

    /**
     * Bewertet die Tankstellen: Vergleichspreis ist die günstigste ohne nennenswerten Umweg (≤ 300 m neben der
     * Route), sonst der mittlere Preis. [liters] = Menge, die getankt wird. Umweg: hin und zurück, 30 % Zuschlag
     * auf die Luftlinie. Empfohlen wird die größte Ersparnis abzüglich 20 Cent je Minute Umweg; ohne Preise die
     * mit dem kleinsten Umweg, bei gleichem Umweg die spätere.
     */
    static func rank(_ places: [AlongRoutePlace], rangeKm: Double, consumption: Double, liters: Double) -> [FuelOption] {
        let priced = places.filter { $0.price != nil }
        guard !priced.isEmpty else {
            var options = places.map { FuelOption(place: $0, netSaving: nil, rangeLeftKm: rangeKm - $0.alongMeters / 1000) }
                .sorted { ($0.place.detourMinutes, -$0.place.alongMeters) < ($1.place.detourMinutes, -$1.place.alongMeters) }
            if !options.isEmpty { options[0].recommended = true }
            return options
        }
        let near = priced.filter { $0.offsetMeters <= 300 }.compactMap(\.price)
        let sorted = priced.compactMap(\.price).sorted()
        let reference = near.min() ?? sorted[sorted.count / 2]
        func score(_ option: FuelOption) -> Double { (option.netSaving ?? 0) - Double(option.place.detourMinutes) * 0.2 }
        var options = priced.map { place -> FuelOption in
            let price = place.price ?? reference
            let detourKm = 2 * place.offsetMeters * 1.3 / 1000
            return FuelOption(place: place, netSaving: (reference - price) * liters - detourKm * consumption / 100 * price,
                              rangeLeftKm: rangeKm - place.alongMeters / 1000)
        }
        .sorted { score($0) > score($1) }
        options[0].recommended = true
        return options
    }

    static func search(line: [LatLon], rangeKm: Double, reserveKm: Double, corridor: Double, consumption: Double, liters: Double,
                       fuel: (key: String, type: FuelType)?) async throws -> [FuelOption] {
        let cumulative = AlongRouteSearch.cumulativeDistances(line)
        guard let window = window(rangeKm: rangeKm, reserveKm: reserveKm, routeMeters: cumulative.last ?? 0) else { return [] }
        let part = LineSlice.slice(line, cumulative: cumulative, from: window.from, to: window.to)
        let found = try await AlongRouteSearch.search(.fuel, ahead: part, corridorMeters: corridor, fuel: fuel).map { place in
            AlongRoutePlace(id: place.id, name: place.name, point: place.point, alongMeters: place.alongMeters + window.from,
                            offsetMeters: place.offsetMeters, detail: place.detail, price: place.price, fuelType: place.fuelType)
        }
        return rank(found, rangeKm: rangeKm, consumption: consumption, liters: liters)
    }
}

// MARK: - Pausenplaner

/** Rastplatz-Vorschlag für eine Pause. */
struct BreakSpot: Identifiable, Equatable {
    let id: String
    let name: String
    let point: LatLon
    let alongMeters: Double
    let offsetMeters: Double
    var amenities: Set<RestAmenity>

    var place: AlongRoutePlace {
        AlongRoutePlace(id: id, name: name, point: point, alongMeters: alongMeters, offsetMeters: offsetMeters, detail: nil, price: nil)
    }
}

/** Eine geplante Pause: Wunschzeit und die besten Plätze dafür (bester zuerst; leer = nichts gefunden). */
struct PlannedBreak: Identifiable, Equatable {
    let id: Int
    /** Fahrzeit bis zur Pause in Sekunden. */
    let afterSeconds: Double
    let spots: [BreakSpot]
}

enum BreakPlanner {
    /** Pausenzeiten in Sekunden Fahrzeit: alle [interval], aber keine mehr in den letzten 40 Minuten. */
    static func targets(duration: Double, interval: Double) -> [Double] {
        guard interval > 0 else { return [] }
        return Array(stride(from: interval, to: duration - 40 * 60, by: interval))
    }

    /** Suchbereich um die Wunschzeit: 30 Minuten vorher bis 10 Minuten nachher. */
    static func window(target: Double, duration: Double, total: Double) -> (from: Double, to: Double) {
        let speed = total / max(duration, 1)
        return (max(0, (target - 1800) * speed), min(total, (target + 600) * speed))
    }

    /** Erfüllte Wünsche zählen am meisten, dann Nähe zur Wunschzeit, dann ein größeres Angebot. */
    static func score(_ spot: BreakSpot, wishes: Set<RestAmenity>, target: Double, windowLength: Double) -> Double {
        Double(spot.amenities.intersection(wishes).count) * 3
            + Double(spot.amenities.count) * 0.15
            - abs(spot.alongMeters - target) / max(windowLength, 1) * 2
            - spot.offsetMeters / 1000
    }

    static func plan(line: [LatLon], duration: Double, interval: Double, wishes: Set<RestAmenity>) async throws -> [PlannedBreak] {
        let cumulative = AlongRouteSearch.cumulativeDistances(line)
        guard let total = cumulative.last, total > 0 else { return [] }
        var result: [PlannedBreak] = []
        for (index, target) in targets(duration: duration, interval: interval).enumerated() {
            try Task.checkCancellation()
            let window = window(target: target, duration: duration, total: total)
            let part = LineSlice.slice(line, cumulative: cumulative, from: window.from, to: window.to)
            guard part.count >= 2 else { continue }
            let spots = try await spots(on: part, wishes: wishes).map { spot in
                BreakSpot(id: spot.id, name: spot.name, point: spot.point, alongMeters: spot.alongMeters + window.from,
                          offsetMeters: spot.offsetMeters, amenities: spot.amenities)
            }
            let aim = target * total / max(duration, 1), length = window.to - window.from
            let best = spots.sorted { score($0, wishes: wishes, target: aim, windowLength: length) > score($1, wishes: wishes, target: aim, windowLength: length) }
            result.append(PlannedBreak(id: index, afterSeconds: target, spots: Array(best.prefix(5))))
        }
        return result
    }

    private static func spots(on line: [LatLon], wishes: Set<RestAmenity>) async throws -> [BreakSpot] {
        let cumulative = AlongRouteSearch.cumulativeDistances(line)
        let simplified = AlongRouteSearch.simplify(line, cumulative: cumulative, spacing: max(1000, (cumulative.last ?? 0) / 80))
        let coords = simplified.map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) }.joined(separator: ",")
        let query = """
        [out:json][timeout:25];
        nwr["highway"~"^(services|rest_area)$"](around:700,\(coords))->.r;
        .r out tags center qt;
        (nwr["amenity"~"^(fuel|charging_station|restaurant|fast_food|food_court|cafe|toilets)$"](around.r:350);
        nwr["leisure"="playground"](around.r:350););
        out tags center qt;
        """
        let areas = parse(try await OverpassClient.rawQuery(query, retryCount: 2), line: line, cumulative: cumulative)
        if !areas.isEmpty { return areas }
        // Landstraße ohne Rastplätze: Lokale, Tankstellen oder Toiletten direkt an der Strecke.
        let wish = RestAmenity.allCases.first { wishes.contains($0) && $0 != .playground } ?? .food
        let tags: [(String, String)]
        switch wish {
        case .fuel: tags = [("amenity", "fuel")]
        case .charging: tags = [("amenity", "charging_station")]
        case .food: tags = [("amenity", "restaurant"), ("amenity", "fast_food")]
        case .cafe: tags = [("amenity", "cafe")]
        case .toilets: tags = [("amenity", "toilets")]
        case .playground: tags = [("leisure", "playground")]
        }
        return try await OverpassClient.fetchAlongLine(simplified, radiusMeters: 400, tags: tags, fallbackName: wish.label).compactMap { place in
            let point = LatLon(place.lat, place.lon)
            let (along, offset) = AlongRouteSearch.project(point, onto: line, cumulative: cumulative)
            guard offset <= 400 else { return nil }
            return BreakSpot(id: "\(place.lat),\(place.lon)", name: place.locality.map { "\(place.name) (\($0))" } ?? place.name, point: point,
                             alongMeters: along, offsetMeters: offset, amenities: [wish])
        }
    }

    /** Rastplätze der eigenen Fahrtrichtung mit dem Angebot im Umkreis. */
    static func parse(_ data: Data, line: [LatLon], cumulative: [Double]) -> [BreakSpot] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let elements = root["elements"] as? [[String: Any]] else { return [] }
        func point(_ el: [String: Any]) -> LatLon? {
            let center = el["center"] as? [String: Any]
            guard let lat = (el["lat"] as? Double) ?? (center?["lat"] as? Double),
                  let lon = (el["lon"] as? Double) ?? (center?["lon"] as? Double) else { return nil }
            return LatLon(lat, lon)
        }
        var spots: [BreakSpot] = []
        for el in elements {
            guard let tags = el["tags"] as? [String: String], let highway = tags["highway"], let p = point(el) else { continue }
            let (along, offset) = AlongRouteSearch.project(p, onto: line, cumulative: cumulative)
            guard offset <= 700 else { continue }
            // Autohöfe (hinter der Ausfahrt) sind von beiden Seiten erreichbar, Rastplätze nur in Fahrtrichtung.
            let behindExit = tags["atmotorway"] == "no" || (tags["name"] ?? "").lowercased().contains("autohof")
            if !behindExit {
                let a = AlongRouteSearch.point(at: max(0, along - 40), on: line, cumulative: cumulative)
                let b = AlongRouteSearch.point(at: along + 40, on: line, cumulative: cumulative)
                let leftHand = ["GB", "IE"].contains(RegionLookup.region(at: p) ?? "")
                guard MotorwayInfo.isRightOf(p, from: a, to: b) != leftHand else { continue }
            }
            let fallback = highway == "services" ? L("Rastanlage") : L("Rastplatz")
            var spot = BreakSpot(id: "\(el["type"] ?? "")\(el["id"] ?? "")", name: tags["name"] ?? fallback, point: p, alongMeters: along,
                                 offsetMeters: offset, amenities: tags["toilets"] == "yes" ? [.toilets] : [])
            // Dieselbe Anlage doppelt eingetragen (Punkt und Fläche).
            if let same = spots.firstIndex(where: { GeoUtils.distanceMeters($0.point, p) < 250 }) {
                if spots[same].name == fallback, tags["name"] != nil {
                    spot.amenities.formUnion(spots[same].amenities)
                    spots[same] = spot
                }
                continue
            }
            spots.append(spot)
        }
        for el in elements {
            guard let tags = el["tags"] as? [String: String], tags["highway"] == nil, let p = point(el) else { continue }
            let amenity = tags["leisure"] == "playground" ? RestAmenity.playground : tags["amenity"].flatMap(RestAmenity.init(osmAmenity:))
            guard let amenity, let nearest = spots.indices.min(by: { GeoUtils.distanceMeters(spots[$0].point, p) < GeoUtils.distanceMeters(spots[$1].point, p) }),
                  GeoUtils.distanceMeters(spots[nearest].point, p) <= 400 else { continue }
            spots[nearest].amenities.insert(amenity)
        }
        return spots
    }
}
