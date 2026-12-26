import Foundation

/** Begleitet die Fahrt: Fortschritt, Meilensteine, Grenzen, Pausen — Grundlage für Kinder-Ansicht, Abzeichen und Poster. */
@MainActor
final class JourneyTracker: ObservableObject {

    /** Angezeigtes Grenzschild. */
    struct BorderSign: Equatable {
        let region: Region
        /** Neues Land (dann mit Verkehrsregeln), sonst nur Bundesland. */
        let newCountry: Bool
    }

    /** Ankunft: Fahrt fürs Poster und neue Abzeichen. */
    struct Arrival: Identifiable {
        let trip: Trip
        let badges: [Badge]
        var id: String { trip.id }
    }

    @Published private(set) var border: BorderSign?
    @Published private(set) var progress = 0.0
    @Published private(set) var remainingMeters = 0.0
    @Published private(set) var remainingSeconds = 0.0
    @Published var arrival: Arrival?

    private let settings: AppSettings
    private let say: (String) -> Void
    private var detector = BorderDetector()
    private var milestones: JourneyMilestones?
    private var breaks = BreakCounter()
    private var regions: [String] = []
    private var driven = 0.0
    private var lastPosition: LatLon?
    private var signNumber = 0

    init(settings: AppSettings, say: @escaping (String) -> Void) {
        self.settings = settings
        self.say = say
        RegionLookup.warmUp()
    }

    func start(totalMeters: Double, seconds: Double) {
        milestones = JourneyMilestones(totalMeters: totalMeters)
        breaks = BreakCounter()
        regions = detector.current.map { [$0] } ?? []
        driven = 0
        lastPosition = nil
        progress = 0
        remainingMeters = totalMeters
        remainingSeconds = seconds
        arrival = nil
    }

    /** Region der aktuellen Position („DE-BY“, „AT“). */
    var regionId: String? { detector.current }

    /** Probefahrt: danach geht es mit der echten Region weiter, ohne neue Begrüßung. */
    private var realDetector: BorderDetector?

    func beginDemo() { realDetector = detector }

    func endDemo() {
        guard let real = realDetector else { return }
        detector = real
        realDetector = nil
        border = nil
        lastPosition = nil
    }

    /** Fahrt mit den gesammelten Werten ergänzen. */
    func complete(_ trip: inout Trip, stories: Int) {
        trip.regions = regions.isEmpty ? nil : regions
        trip.breaks = breaks.count
        trip.breakSeconds = breaks.seconds
        trip.stories = stories
    }

    /** Nach jedem GPS-Fix; [remaining] = Reststrecke und -zeit, nil ohne Navigation. */
    func update(_ position: LatLon, speedMps: Double, remaining: (meters: Double, seconds: Double)?) {
        updateBorder(position, speedMps: speedMps, navigating: remaining != nil)
        guard let remaining else { return }
        if speedMps > 2.5 { breaks.moving(at: Date()) }
        if let last = lastPosition {
            let step = GeoUtils.distanceMeters(last, position)
            if step < 2000 { driven += step }
        }
        lastPosition = position
        let total = driven + remaining.meters
        let value = total > 0 ? driven / total : 0
        // Nur sichtbare Änderungen veröffentlichen.
        if abs(value - progress) > 0.002 || abs(remaining.seconds - remainingSeconds) > 20 {
            progress = value
            remainingMeters = remaining.meters
            remainingSeconds = remaining.seconds
        }
        guard let milestone = milestones?.update(driven: driven, remaining: remaining.meters), settings.journeyMilestones else { return }
        switch milestone {
        case .half: say(L("Halbzeit! Die Hälfte ist geschafft, noch %@.", FormatUtils.formatDistance(remaining.meters)))
        case .remaining(let km): say(L("Noch %lld Kilometer bis zum Ziel.", km))
        }
    }

    private func updateBorder(_ position: LatLon, speedMps: Double, navigating: Bool) {
        let crossing = detector.update(position)
        if navigating, let id = detector.current, regions.last != id, !regions.contains(id) { regions.append(id) }
        guard let crossing, !crossing.recentlySeen else { return }
        let region = Region(id: crossing.to), newCountry = region.country != Region(id: crossing.from).country
        guard newCountry ? settings.borderCountries : settings.borderStates else { return }
        let rules = newCountry && settings.borderRules ? CountryRules.rules(region.country) : nil
        border = BorderSign(region: region, newCountry: newCountry)
        signNumber += 1
        let number = signNumber
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: rules == nil ? 12_000_000_000 : 30_000_000_000)
            guard let self, self.signNumber == number else { return }
            self.border = nil
        }
        guard settings.borderVoice else { return }
        var parts = [newCountry ? Region.welcome(country: region.country) : Region.welcome(region.id)]
        if let rules { parts.append(rules.spoken) }
        say(parts.joined(separator: " "))
    }

    func dismissBorder() { border = nil }

    /** „Wann sind wir da?“ — kindgerecht: Zeit in Trickfilm-Folgen zu 20 Minuten. */
    static func kidsAnswer(seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 5 { return L("Wir sind gleich da!") }
        let episodes = Int((Double(minutes) / 20).rounded())
        let time = FormatUtils.formatDuration(Double(minutes) * 60)
        if episodes < 1 { return L("Noch %@. Das schaffen wir ganz schnell!", time) }
        return episodes == 1 ? L("Noch %@. Das ist so lang wie eine Trickfilm-Folge.", time)
                             : L("Noch %@. Das ist so lang wie %lld Trickfilm-Folgen.", time, episodes)
    }
}
