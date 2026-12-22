import UIKit

/**
 * Jahreszeiten-Deko über der Karte (Einstellung „Jahreszeiten-Deko“): leise fallende bzw. aufsteigende
 * Symbole je nach Datum — Schnee im Winter und im Advent, Feuerwerk an Silvester/Neujahr, Ostereier
 * rund um Ostern, Blüten im Frühling, Schmetterlinge im Sommer, Laub im Herbst, Kürbisse zu Halloween.
 * Nur ohne Navigation, nie bei „Bewegung reduzieren“, Antippen geht durch (keine Trefferfläche).
 */
enum Season: String, Equatable {
    case newYear, christmas, winter, easter, spring, summer, autumn, halloween

    static func current(_ date: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) -> Season {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let month = parts.month ?? 1, day = parts.day ?? 1, year = parts.year ?? 2026
        if (month == 12 && day == 31) || (month == 1 && day == 1) { return .newYear }
        if month == 12 { return .christmas }
        if month == 10 && day >= 24 { return .halloween }
        if let offset = daysFromEaster(date, year: year, calendar: calendar), (-3...1).contains(offset) { return .easter }
        switch month {
        case 1, 2: return .winter
        case 3: return day < 20 ? .winter : .spring
        case 4, 5: return .spring
        case 6: return day < 21 ? .spring : .summer
        case 7, 8: return .summer
        case 9: return day < 23 ? .summer : .autumn
        default: return .autumn
        }
    }

    /** Ostersonntag (gregorianisch, Algorithmus nach Meeus/Jones/Butcher). */
    static func easterSunday(_ year: Int, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        let a = year % 19, b = year / 100, c = year % 100
        let d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    private static func daysFromEaster(_ date: Date, year: Int, calendar: Calendar) -> Int? {
        guard let easter = easterSunday(year, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: easter), to: calendar.startOfDay(for: date)).day
    }

    /** Gruß als Hinweis beim ersten Öffnen am jeweiligen Tag. */
    static func greeting(_ date: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) -> String? {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let month = parts.month ?? 1, day = parts.day ?? 1
        if month == 12 && (24...26).contains(day) { return L("Frohe Weihnachten! 🎄") }
        if month == 12 && day == 31 { return L("Guten Rutsch! 🎆") }
        if month == 1 && day == 1 { return L("Frohes neues Jahr! 🎉") }
        if month == 10 && day == 31 { return L("Happy Halloween! 🎃") }
        if let offset = daysFromEaster(date, year: parts.year ?? 2026, calendar: calendar), offset == 0 || offset == 1 {
            return L("Frohe Ostern! 🐣")
        }
        return nil
    }

    /** Gruß nur einmal pro Tag (und nur mit eingeschalteter Deko). */
    static func pendingGreeting(_ date: Date = Date()) -> String? {
        guard let text = greeting(date) else { return nil }
        let key = "season_greeting_day"
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: date)
        guard UserDefaults.standard.string(forKey: key) != today else { return nil }
        UserDefaults.standard.set(today, forKey: key)
        return text
    }

    var symbols: [String] {
        switch self {
        case .newYear: return ["🎆", "✨", "🎉"]
        case .christmas: return ["❄️", "❄️", "❄️", "⭐️"]
        case .winter: return ["❄️"]
        case .easter: return ["🥚", "🐣", "🌷"]
        case .spring: return ["🌸", "🌼"]
        case .summer: return ["🦋", "☀️"]
        case .autumn: return ["🍂", "🍁"]
        case .halloween: return ["🎃", "🦇", "👻"]
        }
    }

    /** Steigt von unten auf (Feuerwerk, Schmetterlinge) statt von oben zu fallen. */
    var rises: Bool { self == .newYear || self == .summer }

    /** Symbole pro Sekunde (Schnee etwas dichter). */
    var birthRate: Float {
        switch self {
        case .christmas, .winter: return 1.1
        case .newYear: return 0.8
        default: return 0.45
        }
    }
}

/** Partikel über der Karte (CAEmitterLayer — läuft auf der GPU, kostet kaum Akku). */
final class SeasonalEffectView: UIView {
    private let emitter = CAEmitterLayer()
    private(set) var season: Season?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true
        emitter.emitterShape = .line
        emitter.renderMode = .unordered
        emitter.birthRate = 0
        layer.addSublayer(emitter)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        emitter.frame = bounds
        emitter.emitterSize = CGSize(width: bounds.width * 1.1, height: 1)
        let rises = season?.rises ?? false
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: rises ? bounds.maxY + 24 : -24)
    }

    /** nil = aus. */
    func set(_ newSeason: Season?) {
        let effective = UIAccessibility.isReduceMotionEnabled ? nil : newSeason
        guard effective != season else { return }
        season = effective
        guard let effective else {
            emitter.birthRate = 0
            emitter.emitterCells = nil
            return
        }
        let symbols = effective.symbols
        emitter.emitterCells = symbols.map { Self.cell($0, season: effective, share: 1 / Float(symbols.count)) }
        emitter.beginTime = CACurrentMediaTime()
        emitter.birthRate = 1
        setNeedsLayout()
    }

    private static func cell(_ symbol: String, season: Season, share: Float) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = image(symbol).cgImage
        cell.birthRate = season.birthRate * share
        cell.lifetime = 24
        cell.velocity = season.rises ? 38 : 42
        cell.velocityRange = 14
        // y wächst nach unten: π/2 = fallen, −π/2 = steigen.
        cell.emissionLongitude = season.rises ? -.pi / 2 : .pi / 2
        cell.emissionRange = .pi / 9
        cell.xAcceleration = 3
        cell.yAcceleration = season.rises ? -2 : 4
        cell.spin = 0.3
        cell.spinRange = 0.9
        cell.scale = 0.42
        cell.scaleRange = 0.18
        cell.alphaRange = 0.25
        cell.alphaSpeed = -0.025
        return cell
    }

    /** Emoji als Bild (einmal je Symbol). */
    private static var cache: [String: UIImage] = [:]
    private static func image(_ symbol: String) -> UIImage {
        if let cached = cache[symbol] { return cached }
        let size = CGSize(width: 56, height: 56)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let font = UIFont.systemFont(ofSize: 44)
            let text = symbol as NSString
            let textSize = text.size(withAttributes: [.font: font])
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2), withAttributes: [.font: font])
        }
        cache[symbol] = image
        return image
    }
}
