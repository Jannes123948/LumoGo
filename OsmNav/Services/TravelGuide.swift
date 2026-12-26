import Foundation

enum GuideFrequency: String, CaseIterable, Identifiable {
    case rare, normal, often
    var id: String { rawValue }
    var label: String {
        switch self {
        case .rare: return L("Selten")
        case .normal: return L("Normal")
        case .often: return L("Oft")
        }
    }
    /** Ruhe zwischen zwei Geschichten in Sekunden. */
    var gap: TimeInterval {
        switch self {
        case .rare: return 12 * 60
        case .normal: return 4 * 60
        case .often: return 45
        }
    }
}

/**
 * Reiseführer: erzählt unterwegs Geschichten zu Dörfern, Flüssen, Burgen … (Texte aus Wikipedia, Lage aus
 * OpenStreetMap). Jeder Ort kommt nur einmal ([GuideHistory]); Navi-Ansagen haben immer Vorrang, kurz vor
 * einem Manöver beginnt keine Geschichte. Funktioniert mit und ohne Navigation.
 */
@MainActor
final class TravelGuide: ObservableObject {

    /** Fahrsituation bei einem GPS-Fix. */
    struct Situation {
        let position: LatLon
        let heading: Double
        let speedMps: Double
        let navigating: Bool
        /** Zeit bis zum nächsten Manöver (ohne Navigation unendlich). */
        let secondsToManeuver: Double
        /** Strecke der nächsten ≈ 900 m. */
        let ahead: [LatLon]
    }

    /** Gezeigte Geschichte (läuft oder gerade zu Ende). */
    @Published private(set) var current: GuideStory?
    @Published private(set) var speaking = false
    @Published private(set) var places: [GuidePlace] = []
    @Published private(set) var loading = false
    @Published private(set) var loadFailed = false
    @Published private(set) var pausedUntil: Date?
    /** Geschichten seit dem Start der Navigation (Fahrtenbuch, Poster). */
    private(set) var storiesThisTrip = 0

    private let settings: AppSettings
    private let speak: ([String], @escaping (Bool) -> Void) -> Void
    private let silence: () -> Void
    private var last: Situation?
    private var loadedCenter: LatLon?
    private var loadedRadius = 0.0
    private var loadAttemptAt = Date.distantPast
    private var loadTask: Task<Void, Never>?
    private var storyTask: Task<Void, Never>?
    private var endedAt = Date.distantPast
    private var retryAt = Date.distantPast
    /** Ohne Artikel oder ohne erzählbaren Text — in dieser Sitzung nicht noch einmal versuchen. */
    private var silent = Set<String>()
    private var counter = 0

    init(settings: AppSettings, speak: @escaping ([String], @escaping (Bool) -> Void) -> Void, silence: @escaping () -> Void) {
        self.settings = settings
        self.speak = speak
        self.silence = silence
    }

    var isPaused: Bool { pausedUntil.map { $0 > Date() } ?? false }

    func tripStarted() { storiesThisTrip = 0 }

    /** Nach jedem GPS-Fix. */
    func update(_ situation: Situation) {
        last = situation
        guard settings.travelGuide, situation.navigating || settings.guideFreeDrive else { return }
        loadIfNeeded(situation)
        guard settings.voiceEnabled, !speaking, storyTask == nil, !isPaused, situation.speedMps > 2, situation.secondsToManeuver > 30,
              Date().timeIntervalSince(endedAt) >= settings.guideFrequency.gap, Date() >= retryAt,
              let (place, side) = best(situation) else { return }
        prepare(place, side: side, manual: false)
    }

    /** Schalter geändert: laufende Geschichte beenden, wenn sie nicht mehr erwünscht ist. */
    func settingsChanged() {
        if !settings.travelGuide || !settings.voiceEnabled { stop() }
    }

    func stop() {
        storyTask?.cancel()
        storyTask = nil
        silence()
        if speaking { finish() }
        current = nil
    }

    /** 30 Minuten Ruhe bzw. wieder an. */
    func togglePause() {
        if isPaused {
            pausedUntil = nil
        } else {
            stop()
            pausedUntil = Date().addingTimeInterval(30 * 60)
        }
    }

    /** „Erzähl mir was“: ohne Wartezeit den besten Ort der Umgebung; false = nichts Neues da. */
    func tellSomething() -> Bool {
        guard let situation = last else { return false }
        if let (place, side) = best(situation) ?? nearest(situation) {
            tell(place, side: side)
            return true
        }
        load(around: situation.position, radius: 8000)
        return false
    }

    /** Bestimmte Geschichte abspielen (Liste), auch wenn sie schon erzählt wurde. */
    func tell(_ place: GuidePlace, side: GuideText.Side? = nil) {
        stop()
        pausedUntil = nil
        prepare(place, side: side ?? last.map { self.side(of: place, $0) } ?? .here, manual: true)
    }

    func refresh() {
        guard let situation = last, !loading else { return }
        if loadedCenter.map({ GeoUtils.distanceMeters($0, situation.position) > 3000 }) ?? true || loadFailed || places.isEmpty {
            load(around: situation.position, radius: 8000)
        }
    }

    /** Orte der Umgebung nach Entfernung (Liste). */
    func nearby(limit: Int = 60) -> [(place: GuidePlace, distance: Double)] {
        guard let position = last?.position else { return [] }
        return places.filter { settings.guideEnabled($0.category) && !silent.contains($0.id) }
            .map { (place: $0, distance: $0.distance(from: position)) }
            .sorted { $0.distance < $1.distance }.prefix(limit).map { $0 }
    }

    // MARK: - Auswahl

    private func allowed(_ place: GuidePlace) -> Bool {
        settings.guideEnabled(place.category) && !silent.contains(place.id) && !(settings.guideSkipHeard && GuideHistory.contains(place.id))
    }

    private func best(_ s: Situation) -> (GuidePlace, GuideText.Side)? {
        var winner: (place: GuidePlace, side: GuideText.Side, score: Double)?
        for place in places where allowed(place) {
            let score: Double, side: GuideText.Side
            if place.category.isWater {
                if place.crosses(s.ahead) {
                    (score, side) = (100, .crossing)
                } else {
                    let d = place.distance(from: s.position)
                    guard d <= place.radius else { continue }
                    (score, side) = (45 - 20 * d / place.radius, self.side(of: place, s))
                }
            } else {
                let d = GeoUtils.distanceMeters(s.position, place.point)
                guard d <= place.radius else { continue }
                side = self.side(of: place, s)
                // Liegt schon hinter uns: nicht mehr davon anfangen.
                if d > 250, Self.angle(GeoUtils.bearing(s.position, place.point), s.heading) > 110 { continue }
                score = Self.priority(place.category) - 30 * d / place.radius
            }
            if score > winner?.score ?? -.infinity { winner = (place, side, score) }
        }
        return winner.map { ($0.place, $0.side) }
    }

    private func nearest(_ s: Situation) -> (GuidePlace, GuideText.Side)? {
        places.filter(allowed).min { $0.distance(from: s.position) < $1.distance(from: s.position) }.map { ($0, side(of: $0, s)) }
    }

    private static func priority(_ category: GuideCategory) -> Double {
        switch category {
        case .castle: return 70
        case .city: return 62
        case .village: return 58
        case .lake, .sight: return 50
        case .mountain, .bridge: return 45
        case .church, .museum: return 38
        case .river, .canal: return 45
        }
    }

    private func side(of place: GuidePlace, _ s: Situation) -> GuideText.Side {
        let target = place.category.isWater ? place.nearest(to: s.position).point : place.point
        let distance = GeoUtils.distanceMeters(s.position, target)
        if distance < (place.category == .village || place.category == .city ? 400 : 80) { return .here }
        let bearing = GeoUtils.bearing(s.position, target)
        if Self.angle(bearing, s.heading) < 30 { return .ahead }
        // Im Stand oder hinter uns sagt „links/rechts“ nichts Verlässliches.
        if s.speedMps < 2 || Self.angle(bearing, s.heading) > 140 { return .here }
        return (bearing - s.heading + 360).truncatingRemainder(dividingBy: 360) < 180 ? .right : .left
    }

    private static func angle(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    // MARK: - Erzählen

    private func prepare(_ place: GuidePlace, side: GuideText.Side, manual: Bool) {
        counter += 1
        let number = counter
        storyTask = Task { [weak self] in
            guard let self else { return }
            do {
                let story = try await GuideClient.story(for: place, side: side, length: self.settings.guideLength, number: number)
                guard !Task.isCancelled, number == self.counter else { return }
                self.storyTask = nil
                // Während des Ladens kam ein Manöver näher → später.
                if !manual, (self.last?.secondsToManeuver ?? .infinity) < 20 { return }
                self.begin(story)
            } catch {
                guard !Task.isCancelled, number == self.counter else { return }
                self.storyTask = nil
                if case AppError.noResults = error { self.silent.insert(place.id) } else { self.retryAt = Date().addingTimeInterval(60) }
                if manual { self.loadFailed = true }
            }
        }
    }

    private func begin(_ story: GuideStory) {
        current = story
        speaking = true
        storiesThisTrip += 1
        GuideHistory.add(HeardStory(id: story.place.id, name: story.place.name, category: story.place.category.rawValue, date: Date(),
                                    lat: story.place.point.latitude, lon: story.place.point.longitude, url: story.articleURL?.absoluteString))
        speak(story.sentences) { [weak self] _ in
            guard let self, self.current == story, self.speaking else { return }
            self.finish()
        }
    }

    private func finish() {
        speaking = false
        endedAt = Date()
        let shown = current?.id
        // Karte noch kurz stehen lassen (Quelle, Nachlesen).
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, !self.speaking, self.current?.id == shown else { return }
            self.current = nil
        }
    }

    // MARK: - Laden

    private func loadIfNeeded(_ s: Situation) {
        guard !loading, Date().timeIntervalSince(loadAttemptAt) > 45 else { return }
        if let center = loadedCenter, GeoUtils.distanceMeters(center, s.position) < loadedRadius * 0.55 { return }
        let radius = s.speedMps > 14 ? 8000.0 : 4000.0
        // Bei Fahrt den Ausschnitt nach vorn legen.
        load(around: s.speedMps > 8 ? Self.move(s.position, bearing: s.heading, meters: radius * 0.4) : s.position, radius: radius)
    }

    private func load(around center: LatLon, radius: Double) {
        guard !loading else { return }
        loading = true
        loadAttemptAt = Date()
        loadTask = Task { [weak self] in
            let found = try? await GuideClient.places(around: center, radius: Int(radius))
            guard let self else { return }
            self.loading = false
            self.loadFailed = found == nil
            guard let found else { return }
            self.places = found
            self.loadedCenter = center
            self.loadedRadius = radius
        }
    }

    static func move(_ p: LatLon, bearing: Double, meters: Double) -> LatLon {
        let rad = bearing * .pi / 180
        return LatLon(p.latitude + meters * cos(rad) / 111_320, p.longitude + meters * sin(rad) / (111_320 * cos(p.latitude * .pi / 180)))
    }
}
