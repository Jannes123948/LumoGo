import UIKit
import CoreMotion

/**
 * Jahreszeiten-Deko über der Karte (Einstellung „Jahreszeiten-Deko“): leise fallende bzw. aufsteigende
 * Symbole je nach Datum — Schnee im Winter und im Advent, Feuerwerk an Silvester/Neujahr, Ostereier
 * rund um Ostern, Blüten im Frühling, Schmetterlinge im Sommer, Laub im Herbst, Kürbisse zu Halloween.
 * Flocken & Co. nur ohne Navigation (Schalter „Schnee & Co.“), Antippen geht durch (keine Trefferfläche).
 * Dazu eine Figur je Jahreszeit (Schneemann, Strandkorb …) im Einstellungs-Banner und — wenn eingeschaltet —
 * klein auf der Navi-Leiste, wo sie mit den Bewegungen des iPhones wackelt (`SeasonalMascotView`).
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

    /** Figur der Jahreszeit (Banner, Navi-Leiste, „Über LumoGo“). */
    var mascot: String {
        switch self {
        case .newYear: return "🥳"
        case .christmas: return "☃️"
        case .winter: return "⛄️"
        case .easter: return "🐰"
        case .spring: return "🌷"
        case .summer: return "🏖️"
        case .autumn: return "🦔"
        case .halloween: return "🎃"
        }
    }

    /** Liegt Schnee (verschneites Logo)? */
    var snowy: Bool { self == .christmas || self == .winter || self == .newYear }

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
    /** Kleine Fläche (Banner): kleinere, langsamere Flocken. */
    private let compact: Bool

    init(frame: CGRect = .zero, compact: Bool = false) {
        self.compact = compact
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
        // Früher aus bei „Bewegung reduzieren“ — dann sah man nie etwas (Nutzermeldung „geht nicht“).
        // Ein- und ausschalten geht über die eigenen Schalter.
        let effective = newSeason
        guard effective != season else { return }
        season = effective
        guard let effective else {
            emitter.birthRate = 0
            emitter.emitterCells = nil
            return
        }
        let symbols = effective.symbols
        emitter.emitterCells = symbols.map { Self.cell($0, season: effective, share: 1 / Float(symbols.count), compact: compact) }
        emitter.beginTime = CACurrentMediaTime()
        emitter.birthRate = 1
        setNeedsLayout()
    }

    private static func cell(_ symbol: String, season: Season, share: Float, compact: Bool) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = image(symbol).cgImage
        cell.contentsScale = UIScreen.main.scale
        cell.birthRate = season.birthRate * share * (compact ? 2.5 : 1.6)
        cell.lifetime = compact ? 9 : 24
        cell.velocity = compact ? 16 : (season.rises ? 38 : 42)
        cell.velocityRange = 14
        // Bei CAEmitterCell zeigt der Winkel 0 nach oben und π nach unten (π/2 flog seitwärts —
        // Nutzermeldung). Die Schwerkraft (yAcceleration, y wächst nach unten) hält die Richtung zusätzlich.
        cell.emissionLongitude = season.rises ? 0 : .pi
        cell.emissionRange = .pi / 14
        cell.xAcceleration = 0
        cell.yAcceleration = (season.rises ? -1 : 1) * (compact ? 4 : 10)
        cell.spin = 0.3
        cell.spinRange = 0.9
        // Klein halten (Bild 56 pt): auf der Karte ≈ 15–25 pt, im Banner ≈ 10–16 pt.
        cell.scale = compact ? 0.24 : 0.36
        cell.scaleRange = compact ? 0.06 : 0.09
        cell.alphaRange = 0.15
        cell.alphaSpeed = -0.02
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

/**
 * Kleine Figur der Jahreszeit, die mit den Bewegungen des iPhones wackelt (Bewegungssensor):
 * Kurven kippen sie zur Seite, Bodenwellen lassen sie hüpfen — gedämpft wie ein Wackeldackel.
 * Steht unten auf ihrer Fußlinie; keine Trefferfläche. Sensor läuft nur, solange sie sichtbar ist.
 */
final class SeasonalMascotView: UIView {
    private let label = UILabel()
    private static let motion = CMMotionManager()
    /** Wie viele Figuren gerade sichtbar sind — der Sensor läuft, solange es mindestens eine gibt. */
    private static var users = 0
    private var angle = 0.0, velocity = 0.0
    private var bounce = 0.0, bounceVelocity = 0.0
    private var phase = 0.0
    private var link: CADisplayLink?
    /** Mit Sensor wackeln (sonst nur leises Schaukeln). */
    var usesMotion = true

    init(fontSize: CGFloat = 30) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        label.font = .systemFont(ofSize: fontSize)
        label.textAlignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    var mascot: String? {
        get { label.text }
        set { label.text = newValue }
    }

    override var intrinsicContentSize: CGSize {
        let size = label.intrinsicContentSize
        return CGSize(width: size.width + 6, height: size.height + 4)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Drehpunkt unten in der Mitte: die Figur kippt um ihre Füße.
        label.layer.anchorPoint = CGPoint(x: 0.5, y: 1)
        label.bounds = CGRect(origin: .zero, size: label.intrinsicContentSize)
        label.center = CGPoint(x: bounds.midX, y: bounds.maxY)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { start() } else { stop() }
    }

    private func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        } else {
            link.preferredFramesPerSecond = 30
        }
        link.add(to: .main, forMode: .common)
        self.link = link
        Self.users += 1
        let motion = Self.motion
        if usesMotion, motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive {
            motion.deviceMotionUpdateInterval = 1.0 / 30
            motion.startDeviceMotionUpdates()
        }
    }

    private func stop() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        Self.users = max(Self.users - 1, 0)
        if Self.users == 0 { Self.motion.stopDeviceMotionUpdates() }
    }

    @objc private func step(_ link: CADisplayLink) {
        let dt = min(max(link.targetTimestamp - link.timestamp, 1.0 / 60), 1.0 / 15)
        phase += dt
        var side = 0.0, lift = 0.0
        if usesMotion, let data = Self.motion.deviceMotion {
            // Querbeschleunigung (Kurve) und Stöße nach oben/unten, in g.
            side = max(min(data.userAcceleration.x, 0.6), -0.6)
            lift = max(min(data.userAcceleration.y + data.userAcceleration.z, 0.8), -0.8)
        }
        // Gedämpftes Pendel: Kurven geben einen Schubs, Federkraft holt zurück.
        let idle = sin(phase * 1.6) * 0.04
        let accel = -38 * (angle - idle) - 3.2 * velocity - side * 26
        velocity += accel * dt
        angle = max(min(angle + velocity * dt, 0.6), -0.6)
        let bounceAccel = -90 * bounce - 7 * bounceVelocity + lift * 140
        bounceVelocity += bounceAccel * dt
        bounce = max(min(bounce + bounceVelocity * dt, 10), -10)
        label.transform = CGAffineTransform(translationX: 0, y: -abs(CGFloat(bounce))).rotated(by: CGFloat(angle))
    }
}

// MARK: - Homescreen-Symbol der Jahreszeit

/**
 * Alternative App-Symbole (`AppIcon-Winter` …, Build-Einstellung `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`).
 * Gewechselt wird nur, wenn sich die Jahreszeit ändert (iOS zeigt dabei jedes Mal kurz einen Hinweis) —
 * und nur im Vordergrund. Schalter aus = wieder das normale Symbol.
 */
enum SeasonalAppIcon {
    static func iconName(for season: Season?) -> String? {
        guard let season = season else { return nil }
        switch season {
        case .newYear, .winter: return "AppIcon-Winter"
        case .christmas: return "AppIcon-Christmas"
        case .easter: return "AppIcon-Easter"
        case .spring: return "AppIcon-Spring"
        case .summer: return "AppIcon-Summer"
        case .autumn: return "AppIcon-Autumn"
        case .halloween: return "AppIcon-Halloween"
        }
    }

    /** Setzt das passende Symbol (kurz verzögert: direkt beim Start lehnt iOS den Wechsel manchmal ab). */
    static func update(enabled: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let app = UIApplication.shared
            guard app.supportsAlternateIcons, app.applicationState == .active else { return }
            let wanted = enabled ? iconName(for: Season.current()) : nil
            guard app.alternateIconName != wanted else { return }
            app.setAlternateIconName(wanted) { _ in }
        }
    }
}
