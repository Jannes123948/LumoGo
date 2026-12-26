import Foundation

// Platzhalter für Netz und Offline-Straßennetz: die Logik-Tests rufen beides nicht auf.
enum OsrmClient {
    static func getNearestRoad(_ point: LatLon) async throws -> (point: LatLon, name: String) { throw CancellationError() }
}

actor OfflineRouter {
    static let shared = OfflineRouter()
    func nearestRoad(_ point: LatLon) -> (point: LatLon, name: String)? { nil }
}
