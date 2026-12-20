import Foundation

/**
 * Entscheidet, wann welche Sprachansage kommt — wie bei Google Maps mit Vorankündigungen:
 *  - Stadt/Landstraße: "In 1 Kilometer …", "In 500 Metern …", "In 200 Metern …"
 *  - ab ~80 km/h (Autobahn): "In 2 Kilometern …", "In 1 Kilometer …", "In 500 Metern …"
 *  - am Manöver selbst (wenn [RouteProgressTracker.advanceIfNeeded] vorrückt): "Jetzt …"
 *  - folgt das übernächste Manöver dicht danach: "… Danach links halten."
 * Pro Manöver kommt jede Stufe höchstens einmal; Stufen, an denen der Fahrer beim Start des
 * Schritts schon vorbei ist, werden übersprungen (kein "In 1 Kilometer" bei 600 m Abstand).
 */
final class AnnouncementPlanner {

    private static let cityStages: [Double] = [1000, 500, 200]
    private static let highwayStages: [Double] = [2000, 1000, 500]
    private static let highwaySpeedMps = 80 / 3.6
    /** Bis zu diesem Abstand wird das übernächste Manöver mit "Danach …" angehängt. */
    private static let chainDistanceMeters = 150.0

    /** „Danach …“ anhängen (Einstellung). */
    var chainEnabled = true
    /** Kurze Ansagen („Jetzt links abbiegen“) ohne Straßennamen. */
    var shortMode = false

    /** Bausteine der zuletzt erzeugten Ansage für die eigene (aufgenommene) Stimme; nil = nicht aus Bausteinen bildbar. */
    private(set) var clips: [String]?

    private func clipKey(_ step: NavStep) -> String? {
        CustomVoiceStore.actionKey(type: step.maneuverType, modifier: step.maneuverModifier, exit: step.exit)
    }

    /** Ansagetext eines Schritts: kurz oder mit Straßenname; [withDestinations] = „(Richtung …)“ dazu. */
    private func action(_ step: NavStep, withDestinations: Bool) -> String {
        if shortMode { return InstructionFormatter.tinyAction(type: step.maneuverType, modifier: step.maneuverModifier, exit: step.exit) }
        return withDestinations ? step.spokenAction : step.spokenActionShort
    }

    private var stepIndex = -1
    private var spokenStages = Set<Double>()

    func reset() {
        stepIndex = -1
        spokenStages = []
    }

    /** Ansage beim Erreichen eines Manövers ("Jetzt …"), nil = nichts zu sagen. */
    func maneuverReached(_ tracker: RouteProgressTracker) -> String? {
        clips = nil
        let step = tracker.currentStep()
        // Die Ankunft sagt die Navigation selbst an (erst bei < 15 m) — hier nicht doppelt.
        if step.maneuverType == "arrive" { return nil }
        let text = action(step, withDestinations: false)
        let main = AppLanguage.isEnglish ? EnglishInstructions.now(text) : "Jetzt \(text)"
        return sentence(main, mainClips: clipKey(step).map { ["now", $0] }, tracker: tracker, chainFrom: 1)
    }

    /** Vorankündigung fürs nächste Manöver, falls gerade eine Stufe erreicht wurde. */
    func preAnnouncement(_ tracker: RouteProgressTracker, distanceToNext: Double, speedMps: Double) -> String? {
        clips = nil
        guard let next = tracker.maneuver(after: 1) else { return nil }
        let stages = speedMps > Self.highwaySpeedMps ? Self.highwayStages : Self.cityStages

        if tracker.currentStepIndex != stepIndex {
            stepIndex = tracker.currentStepIndex
            // Stufen, die beim Start dieses Schritts schon unterschritten sind, überspringen —
            // die nächstkleinere kommt dann zur richtigen Zeit.
            spokenStages = Set(stages.filter { $0 > distanceToNext + 50 })
            spokenStages.formUnion((Self.cityStages + Self.highwayStages).filter { $0 > distanceToNext + 50 })
        }

        // Kleinste erreichte, noch nicht gesagte Stufe (bei einem GPS-Sprung über mehrere Stufen
        // nur die aktuellste ansagen).
        guard let stage = stages.filter({ distanceToNext <= $0 && !spokenStages.contains($0) }).min() else { return nil }
        stages.filter { $0 >= stage }.forEach { spokenStages.insert($0) }
        // Auch Stufen knapp unter der echten Distanz gelten als erledigt — sonst käme nach
        // "In einem Kilometer" (bei 1,1 km) gleich nochmal "In einem Kilometer" (bei 1,0 km).
        stages.filter { $0 >= distanceToNext * 0.85 }.forEach { spokenStages.insert($0) }
        // Zu nah am Manöver: übernimmt gleich die "Jetzt"-Ansage.
        if distanceToNext < 60 { return nil }

        // Normalfall: Stufe gerade erreicht → Stufenwert ("In 500 Metern"). Liegt die echte Distanz
        // deutlich darunter (Tempowechsel Stadt→Autobahn mitten im Abschnitt, GPS-Sprung), die
        // gerundete echte Distanz sagen statt z.B. "In 2 Kilometern" bei 1,2 km.
        let spoken = distanceToNext >= stage * 0.85 ? stage : Self.roundForSpeech(distanceToNext)
        let lead = AppLanguage.isEnglish ? EnglishInstructions.lead(spoken) : "In \(Self.spokenDistance(spoken))"
        let leadClips: [String]? = CustomVoiceStore.distanceKey(spoken).flatMap { distance in clipKey(next).map { [distance, $0] } }
        if next.maneuverType == "arrive" {
            clips = leadClips
            return shortMode ? "\(lead) \(action(next, withDestinations: true))." : "\(lead) \(next.spokenAction)."
        }
        return sentence("\(lead) \(action(next, withDestinations: true))", mainClips: leadClips, tracker: tracker, chainFrom: stage <= 500 ? 2 : nil)
    }

    /** Hängt "Danach …" an, wenn das Manöver nach [chainFrom] dicht folgt. */
    private func sentence(_ main: String, mainClips: [String]?, tracker: RouteProgressTracker, chainFrom offset: Int?) -> String {
        clips = mainClips
        guard chainEnabled, let offset,
              let first = tracker.maneuver(after: offset - 1),
              let following = tracker.maneuver(after: offset),
              first.distance <= Self.chainDistanceMeters else { return main + "." }
        // „Danach …“ auch bei den Bausteinen; fehlt dafür einer, wird die Ansage nicht aus Bausteinen gebildet.
        if let current = clips {
            clips = clipKey(following).map { current + ["then", $0] }
        }
        if AppLanguage.isEnglish {
            return following.maneuverType == "arrive"
                ? "\(main). \(EnglishInstructions.thenArrive)"
                : "\(main). \(EnglishInstructions.then(action(following, withDestinations: false)))"
        }
        if following.maneuverType == "arrive" {
            return shortMode ? "\(main). Danach Ziel." : "\(main). Danach erreichen Sie Ihr Ziel."
        }
        return "\(main). Danach \(action(following, withDestinations: false))."
    }

    /** Unter 1 km auf 100 m, darüber auf 0,5 km gerundet. */
    static func roundForSpeech(_ meters: Double) -> Double {
        meters < 1000 ? max(100, (meters / 100).rounded() * 100) : (meters / 500).rounded() * 500
    }

    /** "einem Kilometer", "2 Kilometern", "1,5 Kilometern", "500 Metern" (Dativ nach "In"). */
    static func spokenDistance(_ meters: Double) -> String {
        if meters < 1000 { return "\(Int(meters)) Metern" }
        let km = meters / 1000
        if km == 1 { return "einem Kilometer" }
        if km == km.rounded() { return "\(Int(km)) Kilometern" }
        return String(format: "%.1f", km).replacingOccurrences(of: ".", with: ",") + " Kilometern"
    }
}
