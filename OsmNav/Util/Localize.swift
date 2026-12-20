import Foundation

// Kurzformen aus der iOS-12-Ausgabe (gleicher Code in beiden Apps). Schlüssel wie bei `String(localized:)`.

/** Übersetzung aus dem String-Katalog. */
func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

/** Übersetzung mit Platzhaltern (`%@`, `%lld`) — wie `String(localized: "… \(wert) …")`. */
func L(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), locale: Locale.current, arguments: arguments)
}

/** Zahlen- und Datumsformate (wie in der iOS-12-Ausgabe). */
enum Fmt {
    /** Mit Tausenderpunkten. */
    static func number(_ value: Int) -> String { value.formatted() }
    /** Nur Uhrzeit. */
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    /** Heute nur Uhrzeit, sonst Datum + Uhrzeit. */
    static func smart(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? time(date) : date.formatted(date: .abbreviated, time: .shortened)
    }
}
