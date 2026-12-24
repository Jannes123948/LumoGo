import Foundation

/** Was die Route meiden soll (nur Profil Auto, nur online). */
struct RouteAvoidOptions: Equatable {
    var tolls = false
    var motorways = false
    var ferries = false
    /** Gesperrte Stellen (kleine Flächen, siehe `TrafficDetour`) — nur über Valhalla. */
    var excludePolygons: [[LatLon]] = []

    /** Fahrzeugmaße (Wohnmobil …), nil = normales Auto — nur über Valhalla. */
    var vehicle: VehicleDimensions?

    static let none = RouteAvoidOptions()

    var isActive: Bool { tolls || motorways || ferries || !excludePolygons.isEmpty || vehicle != nil }
}

/** Ergebnis einer Valhalla-Anfrage: Streckenverlauf je Etappe + was sich nicht vermeiden ließ. */
struct AvoidPlan {
    let legs: [[LatLon]]
    let hasToll: Bool
    let hasFerry: Bool
}

/**
 * Die öffentlichen OSRM-Server können weder Maut noch Autobahn noch Fähren ausschließen
 * (`exclude=…` → „not supported“). Der FOSSGIS-Valhalla-Server kann es — liefert aber andere
 * Antworten (keine Fahrstreifen, keine OSM-Knoten für die Tempolimits). Deshalb nutzen wir Valhalla
 * nur für den **Streckenverlauf**: daraus werden Zwischenpunkte abgeleitet, durch die OSRM die
 * eigentliche Route (mit allen Hinweisen) rechnet.
 */
enum ValhallaClient {

    private static let url = URL(string: "https://valhalla1.openstreetmap.de/route")!
    private static let session = HTTP.session(requestTimeout: 25)

    static func plan(_ points: [LatLon], avoid: RouteAvoidOptions) async throws -> AvoidPlan {
        var costing: [String: Any] = avoid.vehicle?.costingOptions ?? [:]
        let model = avoid.vehicle?.costing ?? "auto"
        if avoid.tolls { costing["use_tolls"] = 0 }
        if avoid.motorways { costing["use_highways"] = 0 }
        if avoid.ferries { costing["use_ferry"] = 0 }
        var body: [String: Any] = [
            "locations": points.map { ["lat": $0.latitude, "lon": $0.longitude] },
            "costing": model,
            "costing_options": [model: costing],
            "directions_type": "none"
        ]
        if !avoid.excludePolygons.isEmpty {
            // Ringe aus [lon, lat]; Valhalla meidet jede Straße, die eine Fläche schneidet.
            body["exclude_polygons"] = avoid.excludePolygons.map { ring in ring.map { [$0.longitude, $0.latitude] } }
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await HTTP.data(session, for: request)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let trip = root["trip"] as? [String: Any],
              let legs = trip["legs"] as? [[String: Any]], legs.count == points.count - 1 else {
            throw AppError.parse
        }
        let shapes = legs.compactMap { ($0["shape"] as? String).map(decodePolyline6) }
        guard shapes.count == legs.count, shapes.allSatisfy({ $0.count >= 2 }) else { throw AppError.parse }
        let summary = trip["summary"] as? [String: Any]
        return AvoidPlan(legs: shapes,
                         hasToll: summary?["has_toll"] as? Bool ?? false,
                         hasFerry: summary?["has_ferry"] as? Bool ?? false)
    }

    /** Valhalla-Polyline (Genauigkeit 6 Nachkommastellen). */
    static func decodePolyline6(_ encoded: String) -> [LatLon] {
        let bytes = Array(encoded.utf8)
        var index = 0, lat = 0, lon = 0
        var result: [LatLon] = []

        func nextValue() -> Int? {
            var value = 0, shift = 0
            while index < bytes.count {
                let byte = Int(bytes[index]) - 63
                index += 1
                value |= (byte & 0x1F) << shift
                shift += 5
                if byte < 0x20 { return (value & 1) != 0 ? ~(value >> 1) : value >> 1 }
            }
            return nil
        }

        while index < bytes.count {
            guard let dLat = nextValue(), let dLon = nextValue() else { break }
            lat += dLat
            lon += dLon
            result.append(LatLon(Double(lat) / 1e6, Double(lon) / 1e6))
        }
        return result
    }

    /**
     * Zwischenpunkte entlang [path], etwa alle [spacing] Meter (nicht in den ersten/letzten
     * halben Abstand). Mehr Punkte = OSRM bleibt näher am Valhalla-Verlauf, aber mehr Etappen.
     */
    static func viaPoints(_ path: [LatLon], spacing: Double, denseNear: [LatLon] = []) -> [LatLon] {
        guard path.count > 2 else { return [] }
        var total = 0.0
        for i in 1..<path.count { total += GeoUtils.distanceMeters(path[i - 1], path[i]) }
        var result: [LatLon] = []
        var sinceLast = 0.0, traveled = 0.0
        for i in 1..<path.count {
            let d = GeoUtils.distanceMeters(path[i - 1], path[i])
            sinceLast += d
            traveled += d
            // Um eine Sperrung herum dichter (alle 700 m), sonst nimmt OSRM zwischen zwei weit
            // auseinanderliegenden Punkten wieder die gesperrte Autobahn.
            let dense = denseNear.contains { GeoUtils.distanceMeters($0, path[i]) < 8000 }
            let needed = dense ? min(spacing, 700) : spacing
            if sinceLast >= needed, total - traveled > needed * 0.5 {
                result.append(path[i])
                sinceLast = 0
            }
        }
        return result
    }
}

/**
 * „Meiden“ über OpenRouteService (eigener, kostenloser Schlüssel, zuverlässiger als der freie
 * FOSSGIS-Valhalla-Server). Wie bei Valhalla
 * wird nur der **Streckenverlauf** genutzt; die Route mit allen Hinweisen rechnet danach OSRM.
 */
enum OpenRouteServiceClient {
    static let keyDefaultsKey = "ors_key"
    /** Anmeldung für einen kostenlosen Schlüssel. */
    static let signupURL = URL(string: "https://account.heigit.org/signup")!
    /** api.openrouteservice.org ist seit 24.11.2026 abgeschaltet (410), Nachfolger: api.heigit.org. */
    private static let url = URL(string: "https://api.heigit.org/openrouteservice/v2/directions/driving-car/geojson")!
    private static let session = HTTP.session(requestTimeout: 25)

    /** Eingetragener Schlüssel (leer = nicht eingerichtet). */
    static var key: String {
        (UserDefaults.standard.string(forKey: keyDefaultsKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func plan(_ points: [LatLon], avoid: RouteAvoidOptions, key: String) async throws -> AvoidPlan {
        var features: [String] = []
        if avoid.tolls { features.append("tollways") }
        if avoid.motorways { features.append("highways") }
        if avoid.ferries { features.append("ferries") }
        let body: [String: Any] = [
            "coordinates": points.map { [$0.longitude, $0.latitude] },
            "options": ["avoid_features": features],
            "extra_info": ["tollways", "waytype"],
            "instructions": false,
            // Start/Ziel dürfen weiter als die üblichen 350 m von einer Straße entfernt liegen.
            "radiuses": points.map { _ in -1 },
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/geo+json, application/json", forHTTPHeaderField: "Accept")
        request.setValue(key, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await HTTP.data(session, for: request)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let feature = (root["features"] as? [[String: Any]])?.first,
              let geometry = feature["geometry"] as? [String: Any],
              let coordinates = geometry["coordinates"] as? [[Double]],
              let properties = feature["properties"] as? [String: Any],
              let wayPoints = properties["way_points"] as? [Int], wayPoints.count == points.count else {
            throw AppError.parse
        }
        let path = coordinates.compactMap { $0.count >= 2 ? LatLon($0[1], $0[0]) : nil }
        guard path.count == coordinates.count else { throw AppError.parse }
        var legs: [[LatLon]] = []
        for i in 0..<(wayPoints.count - 1) {
            let from = wayPoints[i], to = wayPoints[i + 1]
            guard from >= 0, to < path.count, from <= to else { throw AppError.parse }
            let leg = Array(path[from...to])
            legs.append(leg.count >= 2 ? leg : [leg[0], leg[0]])
        }
        // extras: {"tollways": {"values": [[von, bis, wert], …]}} — Maut: wert 1; Wegart 9 = Fähre.
        let extras = properties["extras"] as? [String: Any]
        func hasValue(_ name: String, _ value: Int) -> Bool {
            let values = (extras?[name] as? [String: Any])?["values"] as? [[Int]] ?? []
            return values.contains { $0.count >= 3 && $0[2] == value }
        }
        return AvoidPlan(legs: legs, hasToll: hasValue("tollways", 1), hasFerry: hasValue("waytype", 9))
    }
}

extension OsrmRoute {

    /**
     * Fasst die Zwischenpunkt-Etappen wieder zu den Etappen des Nutzers zusammen: [groups] gibt je
     * Nutzer-Etappe an, aus wie vielen OSRM-Etappen sie besteht. Der „Ankunft“-Schritt am Zwischenpunkt
     * entfällt; der „Start“-Schritt der Folgeetappe wird dem vorherigen Schritt zugeschlagen, damit
     * Strecke und Zeit stimmen und nicht „Sie haben Ihr Ziel erreicht“ mitten auf der Strecke kommt.
     */
    func mergingLegs(groups: [Int]) -> OsrmRoute {
        guard groups.reduce(0, +) == legs.count, groups.contains(where: { $0 > 1 }) else { return self }
        var mergedLegs: [OsrmLeg] = []
        var mergedNodes: [[Int64]] = []
        var cursor = 0
        for count in groups {
            var steps: [OsrmStep] = []
            var nodes: [Int64] = []
            for j in cursor..<(cursor + count) {
                var incoming = legs[j].steps
                if j > cursor {
                    if steps.last?.maneuver.type == "arrive" { steps.removeLast() }
                    if let depart = incoming.first, depart.maneuver.type == "depart" {
                        incoming.removeFirst()
                        if let last = steps.popLast() {
                            steps.append(last.extended(distance: depart.distance, duration: depart.duration))
                        }
                    }
                }
                steps.append(contentsOf: incoming)
                if j < nodeLegs.count {
                    let legNodes = nodeLegs[j]
                    nodes.append(contentsOf: (j > cursor && nodes.last == legNodes.first) ? Array(legNodes.dropFirst()) : legNodes)
                }
            }
            mergedLegs.append(OsrmLeg(steps: steps))
            mergedNodes.append(nodes)
            cursor += count
        }
        var merged = OsrmRoute(geometry: geometry, legs: mergedLegs, distance: distance, duration: duration)
        merged.nodeLegs = nodeLegs.isEmpty ? [] : mergedNodes
        return merged
    }
}

private extension OsrmStep {
    func extended(distance extra: Double, duration extraDuration: Double) -> OsrmStep {
        OsrmStep(maneuver: maneuver, name: name, distance: distance + extra, duration: duration + extraDuration,
                 destinations: destinations, exits: exits, lanes: lanes, ref: ref)
    }
}
