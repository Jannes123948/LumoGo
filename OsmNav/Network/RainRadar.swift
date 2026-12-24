import UIKit

/**
 * Regenradar des Deutschen Wetterdienstes (Geodaten, CC BY 4.0, ohne Schlüssel; Quellenangabe
 * „Deutscher Wetterdienst“ Pflicht). Der WMS-Server ist langsam (10–25 s) → EIN Bild (Umkreis
 * oder ganz Deutschland) statt vieler Kacheln, neu bei jedem 5-Minuten-Schritt.
 */
enum RainRadarClient {
    private static let session = HTTP.session(requestTimeout: 60)
    private static let earth = 6_378_137.0

    /** Kartenausschnitt in Web-Mercator-Metern: ganz Deutschland oder ein Kreis um den Standort. */
    struct Area {
        let west: Double, south: Double, east: Double, north: Double
        /** Mitte und Radius beim Umkreis, nil = ganz Deutschland. */
        let circle: (center: LatLon, radiusKm: Double)?

        static let germany = Area(west: 556_597, south: 5_942_074, east: 1_781_112, north: 7_574_761, circle: nil)

        /** Mitte auf 0,01° (≈ 1 km, Raster des Radars) gerundet — genauer muss der Dienst den Standort nicht kennen. */
        static func around(_ point: LatLon, radiusKm: Double) -> Area {
            let center = LatLon((point.latitude * 100).rounded() / 100, (point.longitude * 100).rounded() / 100)
            let lat = center.latitude * .pi / 180
            let x = center.longitude * .pi / 180 * earth, y = log(tan(.pi / 4 + lat / 2)) * earth
            let r = radiusKm * 1000 / cos(lat)
            return Area(west: x - r, south: y - r, east: x + r, north: y + r, circle: (center, radiusKm))
        }

        /** Ecken in Grad (Lage des Bildes auf der Karte). */
        var bounds: BoundingBox {
            func lon(_ x: Double) -> Double { x / earth * 180 / .pi }
            func lat(_ y: Double) -> Double { (2 * atan(exp(y / earth)) - .pi / 2) * 180 / .pi }
            return BoundingBox(south: lat(south), north: lat(north), west: lon(west), east: lon(east))
        }

        /** Anderer Ausschnitt gewählt oder spürbar weitergefahren → neues Bild nötig. */
        func needsReload(from old: Area) -> Bool {
            switch (circle, old.circle) {
            case (nil, nil): return false
            case let (new?, old?):
                return new.radiusKm != old.radiusKm
                    || GeoUtils.distanceMeters(new.center, old.center) > max(3000, new.radiusKm * 100)
            default: return true
            }
        }
    }

    static func covers(_ point: LatLon) -> Bool {
        let b = Area.germany.bounds
        return point.latitude > b.south && point.latitude < b.north && point.longitude > b.west && point.longitude < b.east
    }

    /** Letzter voller 5-Minuten-Schritt (der Dienst rechnet in diesem Takt). */
    static func frameTime(_ now: Date = Date()) -> Date {
        Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 300).rounded(.down) * 300)
    }

    static func image(at time: Date, area: Area) async throws -> UIImage {
        let formatter = ISO8601DateFormatter()
        let url = HTTP.url("https://maps.dwd.de/geoserver/dwd/wms", [
            ("service", "WMS"), ("version", "1.3.0"), ("request", "GetMap"), ("layers", "dwd:Niederschlagsradar"),
            ("styles", ""), ("crs", "EPSG:3857"), ("bbox", "\(Int(area.west)),\(Int(area.south)),\(Int(area.east)),\(Int(area.north))"),
            ("width", area.circle == nil ? "900" : "700"), ("height", area.circle == nil ? "1200" : "700"), ("format", "image/png8"), ("transparent", "true"),
            ("time", formatter.string(from: time)),
        ])
        // Der Server bricht gelegentlich mitten im Bild ab oder meldet Fehler als XML, beides mit
        // HTTP 200 → nur ein vollständiges PNG (Ende „IEND“) zählt, sonst noch ein Versuch.
        for attempt in 0..<2 {
            if attempt > 0 { try await Task.sleep(nanoseconds: 5_000_000_000) }
            guard let data = try? await HTTP.data(session, for: URLRequest(url: url)) else {
                try Task.checkCancellation()
                continue
            }
            if data.suffix(8).prefix(4) == Data("IEND".utf8), let image = UIImage(data: data) {
                return area.circle == nil ? image : cutCircle(image)
            }
        }
        throw AppError.parse
    }

    /** Rund ausschneiden, mit feinem Rand: So sieht man, wo „kein Regen“ endet und „nicht geladen“ beginnt. */
    private static func cutCircle(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rect = CGRect(origin: .zero, size: image.size)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            let circle = UIBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            circle.addClip()
            image.draw(in: rect)
            UIColor(red: 0.2, green: 0.35, blue: 0.6, alpha: 0.9).setStroke()
            circle.lineWidth = 3
            circle.stroke()
        }
    }
}
