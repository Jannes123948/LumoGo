import Foundation

/** Parkplatz oder Parkhaus in Laufweite des Ziels (OpenStreetMap). */
struct ParkingSpot: Identifiable, Equatable {
    let id: Int64
    let name: String
    let point: LatLon
    let walkMeters: Double
    /** nil = in OpenStreetMap nicht angegeben. */
    let fee: Bool?
    let capacity: Int?
    let garage: Bool

    /** „≈ 250 m zu Fuß · kostenpflichtig · 120 Plätze“ */
    var detail: String {
        var parts = [L("≈ %@ zu Fuß", FormatUtils.formatDistance(walkMeters))]
        if let fee { parts.append(fee ? L("kostenpflichtig") : L("kostenlos")) }
        if let capacity { parts.append(L("%lld Plätze", capacity)) }
        return parts.joined(separator: " · ")
    }
}

enum DestinationParkingClient {
    static func fetch(near destination: LatLon) async throws -> [ParkingSpot] {
        let at = String(format: "%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), destination.latitude, destination.longitude)
        let data = try await OverpassClient.rawQuery("[out:json][timeout:15];nwr(around:700,\(at))[\"amenity\"=\"parking\"];out center tags 80;", retryCount: 2)
        return try parse(data, destination: destination)
    }

    static func parse(_ data: Data, destination: LatLon) throws -> [ParkingSpot] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let elements = root["elements"] as? [[String: Any]] else { throw AppError.parse }
        let spots = elements.compactMap { element -> ParkingSpot? in
            let tags = element["tags"] as? [String: String] ?? [:]
            // Nur, was jeder benutzen darf (Kundenparkplätze sind oft auf Einkäufe beschränkt).
            guard ["yes", "public", "permissive"].contains(tags["access"] ?? "yes"), let id = (element["id"] as? NSNumber)?.int64Value else { return nil }
            let place = element["center"] as? [String: Any] ?? element
            guard let lat = place["lat"] as? Double, let lon = place["lon"] as? Double else { return nil }
            let type = tags["parking"] ?? ""
            let garage = ["multi-storey", "underground"].contains(type)
            // Einzelne Längsparkstreifen helfen nicht beim Ansteuern.
            guard type != "street_side", type != "lane" else { return nil }
            let point = LatLon(lat, lon)
            return ParkingSpot(id: id, name: tags["name"] ?? (garage ? L("Parkhaus") : L("Parkplatz")), point: point,
                               walkMeters: GeoUtils.distanceMeters(point, destination) * 1.3,
                               fee: tags["fee"].flatMap { $0 == "no" ? false : $0 == "yes" ? true : nil },
                               capacity: tags["capacity"].flatMap { Int($0) }, garage: garage)
        }
        return Array(spots.sorted { $0.walkMeters < $1.walkMeters }.prefix(4))
    }
}
