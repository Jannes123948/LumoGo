import Foundation

/**
 * Beste Reihenfolge der Zwischenstopps: Start = aktuelle Position, das letzte Ziel bleibt das Ziel.
 * Online über den OSRM-`trip`-Dienst (echte Fahrzeiten, bis ≈ 100 Punkte), ohne Netz über eine eigene
 * Näherung (nächster Nachbar + 2-opt auf Luftlinie) — beides ohne Obergrenze bei der Zahl der Stopps.
 */
enum StopOptimizer {

    private static let session = HTTP.session(requestTimeout: 20)

    private static func tripUrl(_ profile: RoutingProfile) -> String {
        switch profile {
        case .car: return "https://router.project-osrm.org/trip/v1/driving/"
        case .bike: return "https://routing.openstreetmap.de/routed-bike/trip/v1/bike/"
        case .foot: return "https://routing.openstreetmap.de/routed-foot/trip/v1/foot/"
        }
    }

    /**
     * [points] = Start + alle Ziele (das letzte ist das Endziel). Ergebnis: Reihenfolge der Ziele als
     * Indizes in die Ziel-Liste (ohne Start), das Endziel steht immer hinten.
     */
    static func order(_ points: [LatLon], profile: RoutingProfile) async -> [Int] {
        let stops = points.count - 1
        guard stops >= 3 else { return Array(0..<max(stops, 0)) }
        if let online = try? await osrmOrder(points, profile: profile) { return online }
        return localOrder(points)
    }

    private static func osrmOrder(_ points: [LatLon], profile: RoutingProfile) async throws -> [Int] {
        let coordinates = points.map { "\($0.longitude),\($0.latitude)" }.joined(separator: ";")
        let url = HTTP.url(tripUrl(profile) + coordinates, [
            ("source", "first"), ("destination", "last"), ("roundtrip", "false"), ("overview", "false")
        ])
        let data = try await HTTP.data(session, for: URLRequest(url: url))
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["code"] as? String == "Ok",
              let waypoints = root["waypoints"] as? [[String: Any]], waypoints.count == points.count else {
            throw AppError.parse
        }
        // waypoints[i].waypoint_index = Position von Eingabepunkt i in der Fahrt.
        let positions = waypoints.compactMap { ($0["waypoint_index"] as? NSNumber)?.intValue }
        guard positions.count == points.count, Set(positions).count == points.count, positions[0] == 0,
              positions[points.count - 1] == points.count - 1 else { throw AppError.parse }
        return (1..<points.count).sorted { positions[$0] < positions[$1] }.map { $0 - 1 }
    }

    /** Nächster Nachbar ab dem Start, dann 2-opt (Start und Endziel bleiben fest). */
    static func localOrder(_ points: [LatLon]) -> [Int] {
        let n = points.count
        let last = n - 1
        var route = [0]
        var open = Set(1..<last)
        while !open.isEmpty {
            let from = points[route.last!]
            let next = open.min { GeoUtils.distanceMeters(from, points[$0]) < GeoUtils.distanceMeters(from, points[$1]) }!
            route.append(next)
            open.remove(next)
        }
        route.append(last)

        func d(_ a: Int, _ b: Int) -> Double { GeoUtils.distanceMeters(points[route[a]], points[route[b]]) }
        var improved = true
        var rounds = 0
        while improved, rounds < 50 {
            improved = false
            rounds += 1
            for i in 1..<(route.count - 2) {
                for k in (i + 1)..<(route.count - 1) {
                    let before = d(i - 1, i) + d(k, k + 1)
                    let after = d(i - 1, k) + d(i, k + 1)
                    if after + 1 < before {
                        route[i...k].reverse()
                        improved = true
                    }
                }
            }
        }
        return route.dropFirst().map { $0 - 1 }
    }
}

/** Wo die letzte Fahrt begonnen hat — für „Zurück zum Start“. */
struct ReturnTripStart: Codable, Equatable {
    let lat: Double
    let lon: Double
    var name: String
    let startedAt: Date

    var point: LatLon { LatLon(lat, lon) }
}

enum ReturnTripStore {
    private static let key = "return_trip_start"

    static func load() -> ReturnTripStart? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ReturnTripStart.self, from: data)
    }

    static func save(_ start: ReturnTripStart) {
        if let data = try? JSONEncoder().encode(start) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}
