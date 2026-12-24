import UIKit

/**
 * Regenradar des Deutschen Wetterdienstes (Geodaten, CC BY 4.0, ohne Schlüssel; Quellenangabe
 * „Deutscher Wetterdienst“ Pflicht). Der WMS-Server ist langsam (10–25 s) → EIN Bild für ganz
 * Deutschland statt vieler Kacheln, höchstens alle 5 Minuten neu.
 */
enum RainRadarClient {
    /** Ausschnitt in Web-Mercator-Metern (Deutschland mit Rand). */
    private static let west = 556_597.0, south = 5_942_074.0, east = 1_781_112.0, north = 7_574_761.0
    private static let session = HTTP.session(requestTimeout: 60)

    /** Derselbe Ausschnitt in Grad — Ecken des Bildes auf der Karte. */
    static let bounds: BoundingBox = {
        func lon(_ x: Double) -> Double { x / 6_378_137 * 180 / .pi }
        func lat(_ y: Double) -> Double { (2 * atan(exp(y / 6_378_137)) - .pi / 2) * 180 / .pi }
        return BoundingBox(south: lat(south), north: lat(north), west: lon(west), east: lon(east))
    }()

    static func covers(_ point: LatLon) -> Bool {
        point.latitude > bounds.south && point.latitude < bounds.north && point.longitude > bounds.west && point.longitude < bounds.east
    }

    /** Letzter voller 5-Minuten-Schritt (der Dienst rechnet in diesem Takt). */
    static func frameTime(_ now: Date = Date()) -> Date {
        Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 300).rounded(.down) * 300)
    }

    static func image(at time: Date) async throws -> UIImage {
        let formatter = ISO8601DateFormatter()
        let url = HTTP.url("https://maps.dwd.de/geoserver/dwd/wms", [
            ("service", "WMS"), ("version", "1.3.0"), ("request", "GetMap"), ("layers", "dwd:Niederschlagsradar"),
            ("styles", ""), ("crs", "EPSG:3857"), ("bbox", "\(Int(west)),\(Int(south)),\(Int(east)),\(Int(north))"),
            ("width", "900"), ("height", "1200"), ("format", "image/png8"), ("transparent", "true"),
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
            if data.suffix(8).prefix(4) == Data("IEND".utf8), let image = UIImage(data: data) { return image }
        }
        throw AppError.parse
    }
}
