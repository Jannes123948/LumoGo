import Foundation

/**
 * Wann an die Rettungsgasse erinnert wird: kurz vor einem gemeldeten Stau (Autobahn GmbH) und,
 * wo nichts gemeldet ist, bei zähem Verkehr auf der Autobahn. Reine Logik, per Test prüfbar.
 */
struct RescueLaneDetector {
    /** Länder, in denen die Rettungsgasse Pflicht ist. */
    static let countries: Set<String> = ["DE", "AT", "CH", "CZ", "HU", "LU", "PL", "SI", "BE"]

    enum Reason: Equatable { case reportedJam, slowTraffic }

    private static let jamMeters = 800.0
    private static let slowKmh = 20.0
    private static let slowSeconds: TimeInterval = 20
    private static let freeKmh = 60.0
    /** Frühestens so viel später wieder. */
    private static let pause: TimeInterval = 20 * 60

    private var remindedJams: Set<String> = []
    private var slowSince: Date?
    /** Nach einer Erinnerung erst wieder scharf, wenn es zwischendurch lief. */
    private var armed = true
    private var last: Date?

    /**
     * - jams: gemeldete Staus voraus mit Abstand in Metern (negativ = mittendrin).
     * - motorway: gerade auf der Autobahn; nil = unbekannt.
     */
    mutating func update(kmh: Double, motorway: Bool?, jams: [(id: String, distance: Double)], country: String?,
                         slowTraffic: Bool, now: Date = Date()) -> Reason? {
        if let country = country, !Self.countries.contains(country) {
            slowSince = nil
            return nil
        }
        if kmh >= Self.freeKmh { armed = true }
        for jam in jams where jam.distance <= Self.jamMeters && !remindedJams.contains(jam.id) {
            remindedJams.insert(jam.id)
            if let last = last, now.timeIntervalSince(last) < 180 { continue }
            remember(now)
            return .reportedJam
        }
        guard slowTraffic, motorway == true, kmh < Self.slowKmh else {
            slowSince = nil
            return nil
        }
        let since = slowSince ?? now
        slowSince = since
        guard armed, now.timeIntervalSince(since) >= Self.slowSeconds else { return nil }
        if let last = last, now.timeIntervalSince(last) < Self.pause { return nil }
        remember(now)
        return .slowTraffic
    }

    private mutating func remember(_ now: Date) {
        last = now
        armed = false
        slowSince = nil
    }
}
