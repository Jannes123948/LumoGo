import Foundation

/** Einbahn-Abschnitt in erlaubter Fahrtrichtung a → b (Autobahnfahrbahn, Rampe, Einbahnstraße). */
struct OneWaySegment {
    let a: LatLon
    let b: LatLon
    let motorway: Bool
}

/**
 * Erkennt Fahren gegen die Einbahnrichtung. Fehlalarme sind hier schlimmer als eine späte Warnung:
 * nur bei verlässlichem GPS-Kurs, nur wenn KEINE andere Straße in Fahrtrichtung in der Nähe liegt
 * (Gegenfahrbahn der Autobahn liegt oft nur 11–20 m daneben) und erst nach mehreren Treffern.
 */
struct WrongWayDetector {
    private static let maxOffset = 9.0
    /** So nah darf keine passende Fahrbahn liegen (GPS-Fehler + Gegenfahrbahn). */
    private static let clearOffset = 25.0
    private static let neededHits = 4
    private static let minMeters = 40.0

    private var hits = 0
    private var firstHit: LatLon?

    mutating func reset() {
        hits = 0
        firstHit = nil
    }

    /** true, sobald sicher genug; [others] = Straßen in beide Richtungen (dort ist nichts verboten). */
    mutating func update(position: LatLon, course: Double, speedMps: Double, accuracy: Double,
                         oneWays: [OneWaySegment], others: [(LatLon, LatLon)]) -> (wrong: Bool, motorway: Bool) {
        guard speedMps > 4, accuracy >= 0, accuracy <= 15 else { return (false, false) }
        var against: (distance: Double, motorway: Bool)?
        var legal = Double.infinity
        for segment in oneWays {
            let distance = Self.distance(position, segment.a, segment.b)
            guard distance <= Self.clearOffset else { continue }
            let difference = Self.angle(course, GeoUtils.bearing(segment.a, segment.b))
            if difference >= 150 {
                if distance < against?.distance ?? .infinity { against = (distance, segment.motorway) }
            } else if difference <= 60 {
                legal = min(legal, distance)
            }
        }
        for (a, b) in others {
            let distance = Self.distance(position, a, b)
            guard distance <= Self.clearOffset else { continue }
            let difference = Self.angle(course, GeoUtils.bearing(a, b))
            if min(difference, 180 - difference) <= 40 { legal = min(legal, distance) }
        }
        guard let against, against.distance <= Self.maxOffset, legal > Self.clearOffset else {
            reset()
            return (false, false)
        }
        hits += 1
        let start = firstHit ?? position
        firstHit = start
        let sure = hits >= Self.neededHits && GeoUtils.distanceMeters(start, position) >= Self.minMeters
        return (sure, against.motorway)
    }

    private static func distance(_ p: LatLon, _ a: LatLon, _ b: LatLon) -> Double {
        GeoUtils.distanceMeters(p, GeoUtils.closestPointOnSegment(p, a, b))
    }

    private static func angle(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }
}

/** Straßen rund um die Position (Overpass): Einbahnrichtungen und normale Straßen. */
enum OneWayClient {
    static func fetch(around p: LatLon) async throws -> (oneWays: [OneWaySegment], others: [(LatLon, LatLon)]) {
        let at = String(format: "%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), p.latitude, p.longitude)
        let query = "[out:json][timeout:15];(way(around:900,\(at))[\"highway\"~\"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|service|(motorway|trunk|primary|secondary|tertiary)_link)$\"];"
            + "way(around:2500,\(at))[\"highway\"~\"^motorway(_link)?$\"];);out tags geom;"
        return try parse(try await OverpassClient.rawQuery(query, retryCount: 1))
    }

    static func parse(_ data: Data) throws -> (oneWays: [OneWaySegment], others: [(LatLon, LatLon)]) {
        guard let root = try? JSONDecoder().decode(Root.self, from: data) else { throw AppError.parse }
        var oneWays: [OneWaySegment] = [], others: [(LatLon, LatLon)] = []
        for way in root.elements {
            let tags = way.tags ?? [:]
            var points = (way.geometry ?? []).map { LatLon($0.lat, $0.lon) }
            let motorway = tags["highway"]?.hasPrefix("motorway") ?? false
            let oneway = tags["oneway"] ?? ""
            // Autobahnfahrbahnen und Kreisverkehre sind auch ohne Tag Einbahnen; wechselnde Richtung zählt nicht.
            let isOneWay = ["yes", "true", "1", "-1"].contains(oneway)
                || (oneway.isEmpty && (tags["highway"] == "motorway" || tags["junction"] == "roundabout"))
            if oneway == "-1" { points.reverse() }
            for (a, b) in zip(points, points.dropFirst()) {
                if isOneWay { oneWays.append(OneWaySegment(a: a, b: b, motorway: motorway)) } else { others.append((a, b)) }
            }
        }
        return (oneWays, others)
    }

    private struct Root: Decodable { let elements: [Way] }
    private struct Way: Decodable {
        let tags: [String: String]?
        let geometry: [Point]?
    }
    private struct Point: Decodable { let lat: Double; let lon: Double }
}
