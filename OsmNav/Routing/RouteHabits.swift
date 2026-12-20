import Foundation

/**
 * Gelernte Strecken: Wer von (ungefähr) demselben Start zum selben Ziel mehrfach dieselbe Strecke fährt,
 * bekommt sie beim nächsten Mal als erste Route — auch wenn OSRM eine andere für „die beste“ hält.
 *
 * Gelernt wird aus der gefahrenen Spur (nur bei Ankunft, nur Auto, nur ein Ziel ohne Zwischenstopp).
 * Jede Variante zählt für sich; „gewohnt“ ist eine Variante erst, wenn sie mindestens 2-mal gefahren wurde
 * und häufiger als jede andere. Alles bleibt auf dem Gerät.
 */
struct RouteHabit: Codable {
    var id: String
    var startLat: Double
    var startLon: Double
    var endLat: Double
    var endLon: Double
    /** Spur als abwechselnd Breite/Länge, etwa alle 150 m ein Punkt. */
    var coords: [Double]
    var count: Int
    var lastUsed: Date

    var start: LatLon { LatLon(startLat, startLon) }
    var end: LatLon { LatLon(endLat, endLon) }
    var path: [LatLon] {
        stride(from: 0, to: coords.count - 1, by: 2).map { LatLon(coords[$0], coords[$0 + 1]) }
    }
}

enum RouteHabitStore {
    /** Start höchstens so weit auseinander (Meter), damit zwei Fahrten als „derselbe Weg“ zählen. */
    private static let startRadius = 1500.0
    private static let endRadius = 400.0
    private static let maxHabits = 80
    private static let maxAgeDays = 240.0
    private static let lock = NSLock()

    private static let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("route_habits.json")
    }()

    private static func load() -> [RouteHabit] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode([RouteHabit].self, from: data)) ?? []
    }

    private static func save(_ habits: [RouteHabit]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try? encoder.encode(habits).write(to: fileURL, options: .atomic)
    }

    /** Anzahl gespeicherter Strecken (für die Einstellungen). */
    static var count: Int {
        lock.lock(); defer { lock.unlock() }
        return load().count
    }

    static func clear() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: Lernen

    /** Gefahrene Spur einer abgeschlossenen Fahrt verbuchen. */
    static func record(track: [LatLon], destination: LatLon) {
        guard let start = track.first, GeoUtils.distanceMeters(start, destination) >= 2000 else { return }
        let path = thinned(track, spacing: 150)
        guard path.count >= 8, pathLength(path) >= 2000 else { return }
        lock.lock(); defer { lock.unlock() }
        var habits = load()
        let now = Date()
        if let index = habits.firstIndex(where: { matches($0, start: start, end: destination) && similar(path, $0.path) }) {
            habits[index].count += 1
            habits[index].lastUsed = now
        } else {
            habits.append(RouteHabit(id: UUID().uuidString, startLat: start.latitude, startLon: start.longitude,
                                     endLat: destination.latitude, endLon: destination.longitude,
                                     coords: path.flatMap { [$0.latitude, $0.longitude] }, count: 1, lastUsed: now))
        }
        // Veraltetes weg, dann die seltensten/ältesten, wenn zu viel.
        habits.removeAll { now.timeIntervalSince($0.lastUsed) > maxAgeDays * 86400 }
        if habits.count > maxHabits {
            habits.sort { ($0.count, $0.lastUsed) > ($1.count, $1.lastUsed) }
            habits = Array(habits.prefix(maxHabits))
        }
        save(habits)
    }

    // MARK: Anwenden

    /** Gewohnte Strecke für diese Fahrt, nil = keine eindeutige. */
    static func best(start: LatLon, destination: LatLon) -> RouteHabit? {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        let candidates = load().filter {
            matches($0, start: start, end: destination) && now.timeIntervalSince($0.lastUsed) <= maxAgeDays * 86400
        }.sorted { $0.count > $1.count }
        guard let top = candidates.first, top.count >= 2 else { return nil }
        if candidates.count > 1, candidates[1].count >= top.count { return nil }
        return top
    }

    /**
     * Setzt die gewohnte Strecke an die erste Stelle: Entspricht sie schon einer der Routen, wird diese
     * vorgezogen, sonst rechnet OSRM sie über Zwischenpunkte der gelernten Spur (nur wenn sie nicht
     * absurd länger dauert). Fehler/Abbruch → Ergebnis unverändert.
     */
    static func apply(_ habit: RouteHabit, to result: RouteFetchResult, start: LatLon, destination: LatLon,
                      startBearing: Double?) async -> RouteFetchResult {
        guard !result.usedOfflineRouting, !result.routes.isEmpty else { return result }
        var routes = result.routes
        if let index = routes.firstIndex(where: { similar($0.geometry, habit.path) && similar(habit.path, $0.geometry) }) {
            if index != 0 { routes.swapAt(0, index) }
            return result.with(routes: routes, habitCount: habit.count)
        }
        let path = habit.path
        let total = pathLength(path)
        let vias = ValhallaClient.viaPoints(path, spacing: max(1500, total / 20))
        guard !vias.isEmpty,
              let learned = try? await OsrmClient.getRoutes([start] + vias + [destination], alternatives: false, profile: .car,
                                                      startBearing: startBearing, keepStraightAtVias: true).first
        else { return result }
        let fastest = routes.map(\.duration).min() ?? learned.duration
        // Nicht um jeden Preis: Dauert die gelernte Strecke > 40 % (und > 5 min) länger, bleibt es bei OSRM.
        guard learned.duration <= fastest * 1.4 + 300 else { return result }
        let merged = learned.mergingLegs(groups: [vias.count + 1])
        routes.insert(merged, at: 0)
        return result.with(routes: Array(routes.prefix(3)), habitCount: habit.count)
    }

    // MARK: Geometrie

    private static func matches(_ habit: RouteHabit, start: LatLon, end: LatLon) -> Bool {
        GeoUtils.distanceMeters(habit.start, start) <= startRadius && GeoUtils.distanceMeters(habit.end, end) <= endRadius
    }

    /** Mindestens 85 % der (gröber abgetasteten) Punkte von [a] liegen innerhalb von 200 m an [b]. */
    static func similar(_ a: [LatLon], _ b: [LatLon]) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let samples = thinned(a, spacing: 400)
        var near = 0
        for point in samples where b.contains(where: { GeoUtils.distanceMeters($0, point) <= 200 }) { near += 1 }
        return Double(near) >= Double(samples.count) * 0.85
    }

    /** Punkte mit mindestens [spacing] Meter Abstand (erster und letzter bleiben). */
    private static func thinned(_ points: [LatLon], spacing: Double) -> [LatLon] {
        guard var last = points.first else { return [] }
        var result = [last]
        for point in points.dropFirst() where GeoUtils.distanceMeters(last, point) >= spacing {
            result.append(point)
            last = point
        }
        if let end = points.last, result.last != end { result.append(end) }
        return result
    }

    private static func pathLength(_ path: [LatLon]) -> Double {
        zip(path, path.dropFirst()).reduce(0) { $0 + GeoUtils.distanceMeters($1.0, $1.1) }
    }
}

extension RouteFetchResult {
    func with(routes: [OsrmRoute], habitCount: Int) -> RouteFetchResult {
        var copy = RouteFetchResult(routes: routes, usedOfflineRouting: usedOfflineRouting, avoidNote: avoidNote, attribution: attribution)
        copy.habitCount = habitCount
        return copy
    }
}
