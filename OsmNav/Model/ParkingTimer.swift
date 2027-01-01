import Foundation

/** Parkuhr: rechnet Parkscheibe, Losgehzeit und Restzeit (gleich in beiden Fassungen). */
enum ParkingTimer {
    /** Übliche Höchstparkdauern in Minuten. */
    static let durations = [30, 60, 90, 120, 180, 240, 300]
    private static let bufferSeconds = 5.0 * 60
    private static let withoutWalkSeconds = 10.0 * 60

    /** Einstellung der Parkscheibe: der Strich der halben Stunde, die auf die Ankunft folgt. */
    static func discTime(parkedAt: Date) -> Date {
        let calendar = Calendar.current
        guard let hour = calendar.dateInterval(of: .hour, for: parkedAt)?.start else { return parkedAt }
        return hour.addingTimeInterval(calendar.component(.minute, from: parkedAt) < 30 ? 1800 : 3600)
    }

    /** Nächstes Mal, dass die Uhr [time] zeigt (nur Stunde und Minute zählen) — „bis 0:30“ meint abends den nächsten Tag. */
    static func next(_ time: Date, after now: Date = Date()) -> Date {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Calendar.current.nextDate(after: now, matching: parts, matchingPolicy: .nextTime) ?? time
    }

    /** Vorgabe für „Bezahlt bis“: in einer Stunde, auf 5 Minuten aufgerundet. */
    static func suggestion(now: Date = Date()) -> Date {
        Date(timeIntervalSinceReferenceDate: ((now.timeIntervalSinceReferenceDate + 3600) / 300).rounded(.up) * 300)
    }

    /** Fußweg bei ≈ 4,5 km/h, Umwege grob mit 1,3 eingerechnet; nil = am Auto oder zu weit weg zum Laufen. */
    static func walkMinutes(meters: Double?) -> Int? {
        guard let meters = meters, meters >= 25 else { return nil }
        let minutes = Int((meters * 1.3 / 1.25 / 60).rounded(.up))
        return minutes <= 60 ? minutes : nil
    }

    /** Losgehen: Fußweg + 5 Minuten Puffer vor dem Ablauf, ohne Fußweg 10 Minuten vorher. */
    static func leaveTime(expires: Date, walkMinutes: Int?) -> Date {
        expires.addingTimeInterval(-(walkMinutes.map { Double($0) * 60 + bufferSeconds } ?? withoutWalkSeconds))
    }

    /** Seit Stunden abgelaufen: auf der Karte nicht mehr zeigen. */
    static func isLongOver(_ expires: Date) -> Bool { Date().timeIntervalSince(expires) > 3 * 3600 }

    /** „noch 1 h 12 min“, „noch 8 min“, „seit 5 min abgelaufen“. */
    static func remaining(until expires: Date, now: Date) -> String {
        let seconds = expires.timeIntervalSince(now)
        if seconds <= 0 {
            let over = Int(-seconds / 60)
            return over < 60 ? L("seit %lld min abgelaufen", over) : L("seit %lld h %lld min abgelaufen", over / 60, over % 60)
        }
        let minutes = Int((seconds / 60).rounded(.up))
        return minutes < 60 ? L("noch %lld min", minutes) : L("noch %lld h %lld min", minutes / 60, minutes % 60)
    }
}
