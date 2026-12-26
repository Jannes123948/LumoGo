import Foundation

/** Meilensteine einer langen Fahrt („Halbzeit!“, „Noch 100 Kilometer“); jeder höchstens einmal. */
struct JourneyMilestones {
    enum Milestone: Hashable {
        case half
        case remaining(Int)
    }

    static let minimumMeters = 100_000.0
    private var done = Set<Milestone>()
    private var lastAtRemaining = Double.infinity

    /** Beim Start: was schon hinter einem liegt, kommt nicht mehr. */
    init(totalMeters: Double) {
        for km in [100, 50, 10] where totalMeters < Double(km) * 1000 * 1.2 { done.insert(.remaining(km)) }
    }

    mutating func update(driven: Double, remaining: Double) -> Milestone? {
        guard driven + remaining >= Self.minimumMeters, driven > 0 else { return nil }
        var hit: Milestone?
        if !done.contains(.half), driven >= remaining {
            done.insert(.half)
            hit = .half
        }
        for km in [100, 50, 10] where !done.contains(.remaining(km)) && remaining <= Double(km) * 1000 {
            done.insert(.remaining(km))
            // Knapp nach einem anderen Meilenstein (Halbzeit bei 200 km) oder nach einem Sprung (neue Route) still abhaken.
            if hit == nil, remaining > Double(km) * 1000 - 3000, lastAtRemaining - remaining > 8000 { hit = .remaining(km) }
        }
        if hit != nil { lastAtRemaining = remaining }
        return hit
    }
}

/** Pausen einer Fahrt: Stillstand ab 5 Minuten (iOS meldet im Stand keine neuen Positionen). */
struct BreakCounter {
    private(set) var count = 0
    private(set) var seconds = 0.0
    private var lastMoving: Date

    init(start: Date = Date()) { lastMoving = start }

    mutating func moving(at now: Date) {
        let gap = now.timeIntervalSince(lastMoving)
        if gap >= 5 * 60 {
            count += 1
            seconds += gap
        }
        lastMoving = now
    }
}
