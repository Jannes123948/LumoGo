import Foundation

/** Fahrzeugmaße (Meter, Tonnen) für „Fahrzeugprofil“. */
struct VehicleDimensions: Equatable {
    var height: Double
    var width: Double
    var length: Double
    var weight: Double

    /** Valhalla kennt Länge und Gewicht nur beim Lkw; bis 3,5 t gelten Pkw-Regeln (Höhe/Breite). */
    var costing: String { weight > 3.5 ? "truck" : "auto" }
    var costingOptions: [String: Any] {
        weight > 3.5 ? ["height": height, "width": width, "length": length, "weight": weight] : ["height": height, "width": width]
    }
}

/**
 * OSRM kennt keine Fahrzeugmaße und fährt zwischen zwei Zwischenpunkten den kürzesten Weg — auch
 * unter einer zu niedrigen Brücke durch. Deshalb wird die OSRM-Route mit dem Valhalla-Verlauf
 * verglichen und an Abweichungen mit weiteren Zwischenpunkten nachgebessert.
 */
enum VehicleRouteCheck {
    private static let tolerance = 40.0
    private static let cell = 0.001

    /** Punkte je Etappe als Indizes in den Valhalla-Verlauf, etwa alle [spacing] Meter. */
    static func viaIndices(_ path: [LatLon], spacing: Double) -> [Int] {
        guard path.count > 2 else { return [] }
        let total = length(path)
        var result: [Int] = [], since = 0.0, traveled = 0.0
        for i in 1..<path.count {
            let d = GeoUtils.distanceMeters(path[i - 1], path[i])
            since += d
            traveled += d
            if since >= spacing, total - traveled > spacing * 0.5 {
                result.append(i)
                since = 0
            }
        }
        return result
    }

    static func length(_ path: [LatLon]) -> Double {
        zip(path, path.dropFirst()).reduce(0) { $0 + GeoUtils.distanceMeters($1.0, $1.1) }
    }

    /** Neue Zwischenpunkte dort, wo die Route [geometry] den Verlauf [path] verlässt (Mitte + Viertel). */
    static func missingIndices(_ path: [LatLon], geometry: Grid) -> [Int] {
        var result: [Int] = [], start: Int?
        for i in 0...path.count {
            let off = i < path.count && !geometry.isNear(path[i], tolerance)
            if off, start == nil { start = i }
            if !off, let from = start {
                let to = i - 1
                result.append((from + to) / 2)
                if length(Array(path[from...to])) > 800 { result.append(contentsOf: [from + (to - from) / 4, from + (to - from) * 3 / 4]) }
                start = nil
            }
        }
        return result
    }

    /** Folgt die Route überall dem geprüften Verlauf? (Start und Ziel: 150 m Spielraum für die Zufahrt.) */
    static func follows(_ route: [LatLon], path: Grid, ends: [LatLon]) -> Bool {
        densify(route).allSatisfy { point in
            path.isNear(point, tolerance) || ends.contains { GeoUtils.distanceMeters($0, point) < 150 }
        }
    }

    static func densify(_ line: [LatLon], step: Double = 25) -> [LatLon] {
        guard var last = line.first else { return [] }
        var result = [last]
        for point in line.dropFirst() {
            let n = max(1, Int((GeoUtils.distanceMeters(last, point) / step).rounded(.up)))
            for k in 1...n {
                let t = Double(k) / Double(n)
                result.append(LatLon(last.latitude + (point.latitude - last.latitude) * t, last.longitude + (point.longitude - last.longitude) * t))
            }
            last = point
        }
        return result
    }

    /** Raster für „liegt in der Nähe der Linie?“ — auf langen Routen sonst viel zu viele Vergleiche. */
    struct Grid {
        private struct Key: Hashable { let x: Int, y: Int }
        private var cells: [Key: [LatLon]] = [:]

        init(_ line: [LatLon]) {
            for point in VehicleRouteCheck.densify(line) { cells[Self.key(point), default: []].append(point) }
        }

        private static func key(_ p: LatLon) -> Key {
            Key(x: Int((p.longitude / cell).rounded(.down)), y: Int((p.latitude / cell).rounded(.down)))
        }

        func isNear(_ p: LatLon, _ meters: Double) -> Bool {
            let k = Self.key(p)
            for x in (k.x - 1)...(k.x + 1) {
                for y in (k.y - 1)...(k.y + 1) {
                    if let points = cells[Key(x: x, y: y)], points.contains(where: { GeoUtils.distanceMeters($0, p) <= meters }) { return true }
                }
            }
            return false
        }
    }
}
