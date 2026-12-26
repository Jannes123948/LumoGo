import Foundation

/**
 * Fahrer der Probefahrt: fährt eine Route ohne GPS ab. Tempo je Abschnitt aus den Fahrzeiten der
 * Route, vor Abbiegungen wird gebremst, danach beschleunigt — wie echtes Fahren, damit Ansagen,
 * Spuren und Kamera zur richtigen Zeit kommen. Reine Rechnung (ohne Karte, per Test prüfbar).
 */
final class DemoDriver {
    static let comfort = 1.5            // m/s², Bremsen und Beschleunigen
    private static let minimum = 2.5    // m/s, damit es immer vorangeht
    private static let maximum = 36.0   // ≈ 130 km/h

    struct Position {
        let point: LatLon
        let bearing: Double
        /** m/s */
        let speed: Double
        let along: Double
    }

    private let tracker: RouteProgressTracker
    /** Ende des Abschnitts auf der Linie + übliches Tempo dort. */
    private let cruise: [(end: Double, speed: Double)]
    /** Stellen, an denen langsamer gefahren wird. */
    private let slowdowns: [(along: Double, speed: Double)]
    private(set) var along: Double
    private(set) var speed: Double

    init(tracker: RouteProgressTracker, startAlong: Double = 0, startSpeed: Double = 0) {
        self.tracker = tracker
        along = min(max(0, startAlong), tracker.totalLength)
        speed = startSpeed
        var parts: [(end: Double, speed: Double)] = []
        var slow: [(along: Double, speed: Double)] = []
        for index in 0..<tracker.stepCount {
            let step = tracker.step(index)
            let end = index + 1 < tracker.stepCount ? tracker.maneuverAlong(index + 1) : tracker.totalLength
            let average = step.duration > 0 ? step.distance / step.duration : 10
            // Der Schnitt enthält Anfahren und Bremsen, auf freier Strecke geht es etwas schneller.
            parts.append((end: end, speed: min(max(average * 1.1, 4), Self.maximum)))
            if index > 0, let turn = Self.turnSpeed(step.maneuverType, step.maneuverModifier) {
                slow.append((along: tracker.maneuverAlong(index), speed: turn))
            }
        }
        cruise = parts
        slowdowns = slow
    }

    var total: Double { tracker.totalLength }
    var isFinished: Bool { along >= total - 1 }

    /** Tempo in der Abbiegung (m/s), nil = ohne Bremsen durchfahren. */
    static func turnSpeed(_ type: String, _ modifier: String?) -> Double? {
        switch type {
        case "arrive": return 3
        case "roundabout", "rotary", "roundabout turn": return 7
        case "depart", "new name", "merge", "on ramp", "off ramp", "fork", "notification": return nil
        default: break
        }
        switch modifier {
        case "uturn": return 3.5
        case "sharp left", "sharp right": return 5
        case "left", "right": return 7
        case "slight left", "slight right": return 13
        default: return nil
        }
    }

    /** Fährt [seconds] weiter. [limit] = Tempolimit hier in m/s (nil = keins bekannt). */
    func advance(seconds: Double, limit: Double? = nil) -> Position? {
        var left = seconds
        while left > 0.0001, !isFinished {
            let dt = min(0.2, left)
            left -= dt
            var target = cruise.first { $0.end > along }?.speed ?? 10
            if let limit = limit { target = min(target, max(limit, 2)) }
            for slow in slowdowns where slow.along >= along - 12 {
                let distance = max(0, slow.along - along)
                if distance > 1200 { break }
                target = min(target, (slow.speed * slow.speed + 2 * Self.comfort * distance).squareRoot())
            }
            target = max(target, Self.minimum)
            speed = target > speed ? min(target, speed + Self.comfort * dt) : max(target, speed - 3 * dt)
            along = min(total, along + speed * dt)
        }
        return position
    }

    var position: Position? {
        guard let place = tracker.position(along: along) else { return nil }
        return Position(point: place.point, bearing: place.bearing, speed: isFinished ? 0 : speed, along: along)
    }

    /** Springt kurz vor die nächste Abbiegung (so weit davor, dass die Ansagen noch kommen); false = keine mehr. */
    @discardableResult
    func skipToNextManeuver(lead: Double = 350) -> Bool {
        for index in 1..<max(tracker.stepCount, 1) where tracker.maneuverAlong(index) - lead > along + 50 {
            along = tracker.maneuverAlong(index) - lead
            speed = min(cruise.first { $0.end > along }?.speed ?? 10, 25)
            return true
        }
        return false
    }
}
