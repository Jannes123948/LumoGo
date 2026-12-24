import Foundation

/** Kennzahlen eines Jahres aus dem Fahrtenbuch. */
struct YearReview {
    let year: Int
    let trips: Int
    let meters: Double
    let seconds: Double
    let longest: Trip
    let favorite: (name: String, count: Int)?
    let busiestMonth: String
    let maxKmh: Double?

    static func years(_ trips: [Trip]) -> [Int] {
        Array(Set(trips.map { Calendar.current.component(.year, from: $0.timestamp) })).sorted(by: >)
    }

    init?(_ all: [Trip], year: Int) {
        let calendar = Calendar.current
        let list = all.filter { calendar.component(.year, from: $0.timestamp) == year }
        guard let longest = list.max(by: { Self.length($0) < Self.length($1) }) else { return nil }
        self.year = year
        self.longest = longest
        trips = list.count
        meters = list.reduce(0) { $0 + Self.length($1) }
        seconds = list.reduce(0) { $0 + $1.durationSeconds }
        let names = Dictionary(grouping: list) { Self.short($0.destinationName) }.mapValues(\.count)
        favorite = names.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { (name: $0.key, count: $0.value) }
        let months = Dictionary(grouping: list) { calendar.component(.month, from: $0.timestamp) }
            .mapValues { $0.reduce(0) { $0 + Self.length($1) } }
        let month = months.max { $0.value < $1.value }?.key ?? 1
        busiestMonth = calendar.standaloneMonthSymbols[month - 1]
        maxKmh = list.compactMap(\.maxKmh).max()
    }

    static func length(_ trip: Trip) -> Double { trip.drivenMeters ?? trip.distanceMeters }
    /** „Hauptstraße 1, Berlin, …“ → „Hauptstraße 1“ (das Bild wird geteilt, volle Adressen gehören nicht hinein). */
    static func short(_ name: String) -> String { name.components(separatedBy: ",").first ?? name }
}

/** Abschnitt des Tempo-Verlaufs: zusammenhängend zu schnell oder nicht. */
struct SpeedProfile {
    struct Sample: Identifiable {
        let id: Int
        let km: Double
        let kmh: Double
        let limit: Int?
        /** Fortlaufende Nummer des Abschnitts gleicher Farbe. */
        let run: Int
        let speeding: Bool
    }

    let samples: [Sample]
    let hasLimits: Bool
    let speedingMeters: Double

    /** Höchstens ≈ 400 Werte; aus jedem Stück zählt der schnellste, damit Spitzen sichtbar bleiben. */
    init(_ points: [TrackPoint], tolerance: Int = 3) {
        var meters = 0.0, raw: [(km: Double, kmh: Double, limit: Int?)] = [], over = 0.0
        for (index, point) in points.enumerated() {
            let step = index > 0 ? GeoUtils.distanceMeters(points[index - 1].point, point.point) : 0
            meters += step
            guard let kmh = point.kmh else { continue }
            if let limit = point.limit, kmh > Double(limit + tolerance) { over += step }
            raw.append((meters / 1000, kmh, point.limit))
        }
        let size = max(1, Int((Double(raw.count) / 400).rounded(.up)))
        var result: [Sample] = [], run = 0
        for start in stride(from: 0, to: raw.count, by: size) {
            guard let top = raw[start..<min(start + size, raw.count)].max(by: { $0.kmh < $1.kmh }) else { continue }
            let speeding = top.limit.map { top.kmh > Double($0 + tolerance) } ?? false
            if let last = result.last, last.speeding != speeding {
                // Übergangspunkt in beiden Abschnitten, sonst klafft in der Linie eine Lücke.
                run += 1
                result.append(Sample(id: result.count, km: last.km, kmh: last.kmh, limit: last.limit, run: run, speeding: speeding))
            }
            result.append(Sample(id: result.count, km: top.km, kmh: top.kmh, limit: top.limit, run: run, speeding: speeding))
        }
        samples = result
        hasLimits = raw.contains { $0.limit != nil }
        speedingMeters = over
    }
}
