import SwiftUI
import CoreLocation
import MapLibre

/** Zustand der Navigations-HUD-Anzeige (oben + unten). */
struct NavHudState {
    var distanceText = ""
    var instruction = ""
    var icon = ManeuverIconResolver.Icon(symbolName: "arrow.up", rotationDegrees: 0, mirrored: false)
    var etaText = ""
    var summaryText = ""
    var lanes: [OsrmLane] = []
    /** Aktuelle Straße für die Namensleiste unten; nil = ausblenden. */
    var roadName: String?
    /** Entfernung zum nächsten Manöver in Metern (Ruhe-Bildschirm wird davor hell). */
    var distanceMeters: Double = .infinity
}

/**
 * Zentrale App-Logik — Pendant zu `MainActivity.kt` ohne die Android-UI: Suche, Ziele,
 * Routenberechnung, Navigation (Fortschritt, Ansagen, Re-Routing), Favoriten, Fahrtenbuch.
 */
@MainActor
final class AppModel: ObservableObject {

    static let rerouteThresholdMeters = 50.0
    static let navTilt = 60.0
    static let idle3DTilt = 45.0

    /** Die laufende Instanz — für Siri-Kurzbefehle (App Intents laufen im App-Prozess). */
    static weak var current: AppModel?

    let settings: AppSettings
    let map = MapController()
    private let liveActivity = LiveActivityController()
    private let navWidget = NavWidgetPublisher()
    let location = LocationService()
    private let speech = SpeechService()
    /** Reiseführer (Geschichten unterwegs) und Begleiter der Fahrt (Grenzen, Fortschritt, Abzeichen). */
    private(set) lazy var guide = TravelGuide(settings: settings, speak: { [weak self] sentences, done in
        guard let self else { return done(false) }
        self.tellStory(sentences, completion: done)
    }, silence: { [weak self] in self?.speech.stopStory() })
    private(set) lazy var journey = JourneyTracker(settings: settings) { [weak self] text in self?.say(text) }
    private let roadSnapper = RoadSnapper()
    private let announcer = AnnouncementPlanner()
    private let speedLimits = SpeedLimitMap()
    private var speedLimitTask: Task<Void, Never>?
    private var speedingSince: Date?
    /** Vorheriger GPS-Fix — Geschwindigkeit selbst berechnen, wenn das iPhone keine liefert. */
    private var previousFix: CLLocation?
    private var lastSpeedAt = Date.distantPast
    /** Zeitpunkt des letzten GPS-Fixes — bleibt er aus, steht man (Standort-Updates kommen erst
     *  ab 3 m Bewegung, `distanceFilter`). */
    private var lastFixAt = Date.distantPast
    private var speedWatchdog: Timer?
    private var lastSpeedWarning: (limit: Int, at: Date)?

    // Suche
    @Published var searchText = "" { didSet { onSearchTextChanged() } }
    @Published var searchResults: [SearchResult] = []
    @Published var showSearchResults = false
    /** Kontakte mit Adresse zum Suchtext (nur wenn eingeschaltet und erlaubt). */
    @Published private(set) var contactResults: [ContactHit] = []
    @Published var searchFocused = false { didSet { if searchFocused { showRecentSearchesIfEmpty() } } }
    private var searchTask: Task<Void, Never>?
    private var suppressSearch = false
    /** Läuft gerade eine Suche (Ladekreis in der Suchleiste). */
    @Published private(set) var searching = false
    /** Zuletzt gefundene Ergebnisse je Suchtext + grober Position — Rücktaste/erneutes Tippen zeigt
     *  sie sofort, an einem anderen Ort wird neu gesucht (Treffer sind nach Nähe sortiert). */
    private var searchCache: [String: (results: [SearchResult], at: Date)] = [:]

    // Ziele & Route
    @Published private(set) var waypoints: [Waypoint] = []
    @Published private(set) var routeOptions: [OsrmRoute] = []
    /** Quellenhinweis der aktuellen Route (OpenRouteService/Valhalla beim Meiden), sonst nil. */
    @Published private(set) var routeAttribution: String?
    @Published private(set) var selectedRouteIndex = 0
    @Published private(set) var lastRoute: OsrmRoute?
    @Published private(set) var instructions: [PreviewInstruction] = []
    @Published var showInstructions = false
    @Published private(set) var elevationProfile: ElevationProfile?
    @Published private(set) var routeLoading = false
    /** Wetter entlang der Route (Open-Meteo), nil = keins/lädt. */
    @Published private(set) var routeWeather: RouteWeather?
    /** Laufende GPX-Tour (nil = normale Ziele). */
    @Published private(set) var activeTour: Tour?
    /** Index des nächsten noch nicht erreichten Durchgangspunkts der Tour. */
    private var tourProgress = 0
    /** Unterwegs eingefügter Halt während einer Tour (danach geht die Tour weiter). */
    private var tourStop: Waypoint?
    /**
     * Wie viele [waypoints] vor dem Start der aktuellen Route schon erreicht waren. Die Etappen der
     * Route zählen ab dort — ohne diesen Versatz schickte eine zweite Neuberechnung nach einem
     * erreichten Zwischenziel wieder zu diesem zurück.
     */
    private var waypointOffset = 0

    // Navigation
    @Published private(set) var navigationActive = false
    @Published private(set) var hud = NavHudState()
    @Published private(set) var followEnabled = true
    /** Straße an der eigenen Position ohne Navigation (Namensleiste unter dem Pfeil). */
    @Published private(set) var freeRoadName: String?
    /** Tempolimit an der aktuellen Position (nil = unbekannt) und GPS-Geschwindigkeit. */
    @Published private(set) var speedLimit: SpeedLimit?
    @Published private(set) var speedKmh: Int?
    @Published private(set) var isSpeeding = false
    @Published private(set) var is3DEnabled = true
    /** Aktuelle Kartenrichtung in Grad (0 = Norden oben), für den Kompass-Knopf. */
    @Published private(set) var mapDirection = 0.0
    /** Navigation mit genordeter Karte statt in Fahrtrichtung (Antippen des Kompasses). */
    @Published private(set) var northUpNavigation = false
    @Published var pickingFavoriteLocation = false
    /** Blatt, das ein Deep Link/Kurzbefehl öffnen will; `.some(nil)` = alle Blätter schließen.
     *  ContentView setzt es nach dem Anwenden wieder auf nil. */
    @Published var requestedSheet: ActiveSheet??
    /** Route zum gesetzten Ziel berechnen + Navigation starten, sobald der erste Standort da ist. */
    private var pendingAutoNavigation = false
    /** Geteilte Ankunftszeit hat sich um > 5 min verschoben → Knopf „Neue Ankunftszeit teilen“. */
    @Published private(set) var etaShiftedTo: String?

    /** Literpreis von Tankerkönig für die Spritkosten (nächste offene Tankstelle oder Durchschnitt). */
    @Published private(set) var fuelPrice: FuelPriceInfo? = FuelPriceInfo.load()
    private var fuelPriceTriedAt = Date.distantPast
    private var fuelPriceTask: Task<Void, Never>?

    // Probefahrt
    struct DemoDrive: Equatable {
        var factor = 1
        var paused = false
    }
    /** Läuft gerade eine Probefahrt (Route ohne Fahren abspielen)? */
    @Published private(set) var demoDrive: DemoDrive?
    private var demoDriver: DemoDriver?
    private var demoTimer: Timer?
    /** Echte Position, solange die Probefahrt eine andere vorgibt. */
    private var demoRealLocation: CLLocation?
    private var demoSaved: (tourProgress: Int, tourStop: Waypoint?, waypointOffset: Int, routeId: UUID)?

    // Rettungsgasse
    @Published private(set) var rescueLane = false
    private var rescueDetector = RescueLaneDetector()
    private var rescueLaneNumber = 0

    // Unwetterwarnungen (DWD)
    struct RouteWeatherWarnings {
        let routeId: UUID
        let items: [WeatherWarningOnRoute]
    }
    struct WeatherAhead: Equatable {
        let id: String
        let kind: WeatherWarningKind
        let level: Int
        let title: String
        /** nil = mittendrin */
        let distanceText: String?
    }
    /** Warnungen auf der aktuellen Route; nil = noch nicht geladen oder aus. */
    @Published private(set) var weatherOnRoute: RouteWeatherWarnings?
    @Published private(set) var weatherAhead: WeatherAhead?
    private var dwdWarnings: (list: [WeatherWarning], loadedAt: Date)?
    private var weatherWarningTask: Task<Void, Never>?
    private var weatherCheckedAt = Date.distantPast
    private var announcedWeather: [WeatherWarningKind: (level: Int, date: Date)] = [:]

    /** Fahrstil der laufenden Fahrt. */
    private var styleMonitor = DrivingStyleMonitor()

    // Kreuzungsansicht + Abbiegepfeil
    @Published private(set) var junction: JunctionState?
    /** Laufende Kreuzungsansicht: Manöver + Startentfernung (bleibt beim Abbremsen bestehen). */
    private var junctionSticky: (index: Int, trigger: Double)?
    private var arrowManeuverIndex: Int?

    // Gefahrenstellen
    @Published private(set) var hazardAhead: HazardAhead?
    private var routeHazards: [HazardOnRoute] = []
    private var markerHazards: [HazardOnRoute] = []
    private var announcedExitHints = Set<String>()
    /** Reine Fahrzeit seit Navigationsstart (für die Pausen-Erinnerung). */
    private var movingSeconds = 0.0
    private var breaksAnnounced = 0
    private var lastMoveAt = Date()
    private var lastBreakTick: Date?
    /** Tipp auf eine eigene Markierung (Aktionen: navigieren, löschen). */
    @Published var selectedMarker: MapMarker?
    private var curveHazards: [HazardOnRoute] = []
    private var announcedHazards = Set<String>()

    // Verkehrslage (Autobahn GmbH)
    /** Geladene Meldungen für die aktuelle Route (nil = keine/lädt/abgeschaltet). */
    @Published private(set) var routeTraffic: RouteTraffic?
    private var trafficTask: Task<Void, Never>?
    private var trafficLoadStartedAt = Date.distantPast
    /** Meldungen auf der Route als Warnungen (Navi-Leiste + Ansage). */
    private var trafficHazards: [HazardOnRoute] = []
    /** Gesperrte Stellen, um die herum geroutet wird (bleibt bis zum nächsten Ziel). */
    private var detourPolygons: [[LatLon]] = []

    // Stau-Umfahrung während der Fahrt
    struct JamDetourOffer: Equatable {
        let route: OsrmRoute
        /** Etappe der alten Route beim Berechnen (Ziele davor gelten als erreicht). */
        let legIndex: Int
        let savedMinutes: Int
        let jamLabel: String
        let polygons: [[LatLon]]
        let createdAt: Date
    }
    /** Vorschlag „Umfahrung spart … min“ (Leiste mit Übernehmen/Nein). */
    @Published private(set) var jamDetourOffer: JamDetourOffer?
    private var jamDetourTask: Task<Void, Never>?
    /** Schon geprüfte Staus (ID → Zeitpunkt) — nicht bei jeder Aktualisierung neu rechnen. */
    private var evaluatedJams: [String: Date] = [:]

    // Ziele
    /** Läuft „Reihenfolge optimieren“ gerade. */
    @Published private(set) var optimizingStops = false
    /** Start der laufenden/letzten Fahrt (für „Zurück zum Start“). */
    @Published private(set) var returnTripStart: ReturnTripStart? = ReturnTripStore.load()
    /** Die laufende Navigation führt zurück zum Start → danach vergessen. */
    private var navigatingBackToStart = false

    // Autobahn-Leiste
    @Published private(set) var motorwayAhead: [MotorwayAheadItem] = []
    private var motorwayPois: [MotorwayPoi] = []
    private var restAreaPlaces: [MotorwayInfo.RestAreaPlace] = []
    private var restAreaTask: Task<Void, Never>?
    /** Schilder links über dem Tempo: Rastanlagen (Autobahn) oder die nächste Tankstelle (übrige Straßen). */
    @Published private(set) var restStopsAhead: [RestStopAhead] = []
    /** Tankstellen an der Route, stückweise geladen bis [fuelLoadedUntil] (Meter ab Routenstart). */
    private var fuelStops: [FuelStop] = []
    private var fuelLoadedUntil = 0.0
    private var fuelRetryAt = Date.distantPast
    private var fuelTask: Task<Void, Never>?

    // Blendwarnung (tief stehende Sonne von vorn)
    @Published private(set) var sunGlare = false
    private var sunGlareCheckedAt = Date.distantPast
    private var sunGlareAnnouncedAt = Date.distantPast
    private var routeCumulative: (routeId: UUID, distances: [Double])?

    // Falschfahrer-Warnung
    @Published private(set) var wrongWay = false
    private var wrongWayDetector = WrongWayDetector()
    private var oneWays: [OneWaySegment] = []
    private var twoWays: [(LatLon, LatLon)] = []
    private var wayCenter: LatLon?
    private var wayQueriedAt = Date.distantPast
    private var wayTask: Task<Void, Never>?
    private var wrongWayAnnouncedAt = Date.distantPast
    private var wrongWayLastHit = Date.distantPast

    // Parken am Ziel
    struct ParkingOffer: Equatable {
        let spots: [ParkingSpot]
        let destination: Waypoint
    }
    @Published private(set) var parkingOffer: ParkingOffer?
    private var parkingAsked = false
    /** Eigentliches Ziel, während ein Parkplatz angesteuert wird (danach zu Fuß weiter). */
    private var walkTarget: Waypoint?
    /** Läuft „zu Fuß vom Parkplatz zum Ziel“ (nicht zum Auto). */
    private var walkingToDestination = false

    // Regenradar
    /** Zeitpunkt des gezeigten Radarbilds, nil = keins. */
    @Published private(set) var rainRadarTime: Date?
    @Published private(set) var rainRadarLoading = false
    private var rainTask: Task<Void, Never>?
    private var rainTimer: Timer?
    private var rainRadarArea: RainRadarClient.Area?
    private var rainAttemptAt = Date.distantPast
    private var rainFailureShown = false
    private var rainOutsideShown = false
    private var rainAreaTask: Task<Void, Never>?

    // Tunnel-Modus
    struct DeadReckoning: Equatable {
        /** Laut OSM-Daten liegt ein Tunnel auf der Route (sonst: GPS einfach weg). */
        let inTunnel: Bool
    }
    @Published private(set) var deadReckoning: DeadReckoning?
    /** Letzter genauer Fix auf der Route: Zeit, Strecke ab Routenstart, Tempo. */
    private var lastGoodFix: (time: Date, along: Double, speed: Double)?
    private var lastRawFixAt = Date.distantPast
    private var lastRawAccuracy = 0.0
    private var tunnelTimer: Timer?

    // Parken
    @Published private(set) var parkedCar: ParkedCar?
    private var parkingTimerUpdatedAt = Date.distantPast
    /** Läuft gerade „Zu Fuß zum Auto“: Profil vorher (wird danach zurückgesetzt). */
    private var profileBeforeWalk: RoutingProfile?
    /** Während der Navigation geteilter Ort — wird danach übernommen. */
    private var pendingSharedPlace: SharedPlace?

    // Meldungen
    @Published var toast: String?
    @Published var alertMessage: String?

    // MARK: OpenStreetMap-Zustand
    /** Offene OSM-Hinweise im Kartenausschnitt. */
    @Published private(set) var osmNotes: [OsmNote] = []
    @Published var selectedNote: OsmNote?
    /** „Kartenfehler melden“ läuft: Pin in der Bildmitte, Meldeleiste unten. */
    @Published var notePicking = false
    @Published var speedFixEditor: SpeedFixCandidate?
    /** Abschnitt unter dem aktuellen Tempolimit-Schild (Weg-ID für die Korrektur). */
    private var currentSpeedSegment: SpeedLimitMap.Segment?
    private var lastNotesBounds: (s: Double, w: Double, n: Double, e: Double)?
    private var notesTask: DispatchWorkItem?
    private var toastTask: Task<Void, Never>?

    private(set) var lastLocation: CLLocation?
    private var hasCenteredOnFirstFix = false
    /** Richtung des Standort-Pfeils (und der Kamera in der Vektorkarte während der Navigation). */
    private var navBearing = 0.0
    private var lastReliableCourseAt = Date.distantPast
    private var lastDisplayPosition: LatLon?
    private var tracker: RouteProgressTracker?
    private var reroutingInProgress = false
    /** Zählt jede Routenanfrage: Eine verspätete Antwort (Ziel inzwischen geändert, Navigation beendet) wird verworfen. */
    private var routeRequestNumber = 0
    /** Letzte Neuberechnung gescheitert (kein Netz) → erst nach einer Pause wieder, ohne erneute Ansage. */
    private var rerouteFailed = false
    private var rerouteRetryAt = Date.distantPast
    private var navigationStart = Date()
    /** Gefahrene Strecke der laufenden Navigation (Fahrtenbuch, GPX). */
    private var trackPoints: [TrackPoint] = []
    private var trackMaxKmh = 0.0
    /** Voraussichtliche Ankunft (aus dem HUD) und die zuletzt geteilte. */
    private var arrivalDate: Date?
    private var sharedArrival: Date?

    init(settings: AppSettings) {
        self.settings = settings
        Self.current = self
        is3DEnabled = settings.start3D
        map.onLongPress = { [weak self] point in self?.onMapLongPress(point) }
        map.onTap = { [weak self] tap in self?.onMapTap(tap) }
        map.onDirectionChange = { [weak self] direction in
            guard let self else { return }
            // Nur spürbare Änderungen veröffentlichen — sonst zeichnet SwiftUI bei jedem Frame neu.
            let delta = abs(direction - self.mapDirection).truncatingRemainder(dividingBy: 360)
            if min(delta, 360 - delta) >= 1 || (direction == 0) != (self.mapDirection == 0) {
                self.mapDirection = direction
            }
        }
        map.onUserGesture = { [weak self] in
            guard let self else { return }
            // Karte verschieben schließt Suchliste + Tastatur (wie bei Google/Apple Maps).
            if self.showSearchResults || self.searchFocused { self.dismissSearch() }
            if self.followEnabled { self.followEnabled = false }
            self.recenterZoom = nil
            // Selbst verschoben: nicht mehr automatisch nachführen.
            self.routeFit = nil
        }
        roadSnapper.onUpdate = { [weak self] in self?.roadSnapperUpdated() }
        LockScreenNav.shared.onNotice = { [weak self] text in self?.showToast(text) }
        location.onLocation = { [weak self] loc in
            Task { @MainActor in self?.onLocationUpdate(loc) }
        }
        location.onHeading = { [weak self] heading in
            Task { @MainActor in self?.onCompassHeading(heading) }
        }
        map.onFavoriteTap = { [weak self] id in self?.onFavoriteTap(id) }
        map.onTrafficTap = { [weak self] id in self?.onTrafficTap(id) }
        map.onRegionIdle = { [weak self] s, w, n, e, zoom in self?.regionIdle(s, w, n, e, zoom: zoom) }
        NotificationCenter.default.addObserver(forName: FavoritesStore.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshFavoriteMarkers() }
        }
        // Nach „Sicherung wiederherstellen“: Markierungen und Parkplatz sofort zeigen, nicht erst nach Neustart.
        NotificationCenter.default.addObserver(forName: CloudSync.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.refreshFavoriteMarkers()
            self.parkedCar = ParkingStore.load()
            self.refreshParkedCarMarker()
        }
        refreshFavoriteMarkers()
        parkedCar = ParkingStore.load()
        refreshParkedCarMarker()
        // Widget „Mein Auto“ mit dem gespeicherten Stand versorgen (auch nach einem Update).
        ParkingStore.publish(parkedCar)
    }

    func start() {
        location.start()
        if settings.rainRadar { rainRadarSettingChanged() }
        // Ohne neue Fixes (Stillstand, z.B. an der Ampel) bliebe sonst die letzte Geschwindigkeit
        // stehen — nach 4 s ohne Fix gilt 0 km/h.
        speedWatchdog?.invalidate()
        speedWatchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.lastLocation != nil, Date().timeIntervalSince(self.lastFixAt) > 4 else { return }
                if self.speedKmh != 0 { self.speedKmh = 0 }
                if self.isSpeeding { self.isSpeeding = false }
                self.speedingSince = nil
            }
        }
    }

    var currentPosition: LatLon? { lastLocation.map { LatLon($0.coordinate) } }

    // MARK: - Meldungen

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }

    // MARK: - Suche

    private func onSearchTextChanged() {
        if suppressSearch { return }
        searchTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespaces)
        updateContactResults(query)
        if query.count < 2 {
            searching = false
            showRecentSearchesIfEmpty()
            return
        }
        if let cached = searchCache[searchCacheKey(query)], Date().timeIntervalSince(cached.at) < 600 {
            searching = false
            searchResults = cached.results
            showSearchResults = !cached.results.isEmpty || !contactResults.isEmpty
            return
        }
        searching = true
        // Live-Vorschläge, gedrosselt und nur über Photon (Nominatim verbietet Suche beim Tippen).
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return }
            await performSearch(showErrors: false)
        }
    }

    /** Suchtext + Standort-Zelle von 0,05° (≈ 5 km). */
    private func searchCacheKey(_ query: String) -> String {
        let cell = currentPosition.map { "\(Int(($0.latitude / 0.05).rounded(.down))),\(Int(($0.longitude / 0.05).rounded(.down)))" } ?? "-"
        return "\(query.lowercased())|\(cell)"
    }

    func submitSearch() {
        searchTask?.cancel()
        searchTask = Task { await performSearch(showErrors: true) }
    }

    private func showRecentSearchesIfEmpty() {
        guard searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let recent = settings.recentSearchesEnabled ? RecentSearchesStore.list() : []
        searchResults = recent
        showSearchResults = !recent.isEmpty
    }

    private func performSearch(showErrors: Bool) async {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        let cacheKey = searchCacheKey(query)
        searching = true
        defer { if !Task.isCancelled { searching = false } }
        do {
            // Ohne GPS-Position die Kartenmitte — sonst fehlt der Suche jede Nähe.
            let result = try await SearchFetcher.search(query, near: currentPosition ?? map.centerPoint, typing: !showErrors) { [weak self] partial in
                // Nominatim-Treffer sofort zeigen, die Marken-/POI-Suche kommt danach dazu.
                guard let self, !partial.isEmpty, self.isStillSearching(query, explicit: showErrors) else { return }
                self.searchResults = partial
                self.showSearchResults = true
                // Ergebnisse sind da — die Marken-Ergänzung läuft still im Hintergrund weiter.
                self.searching = false
            }
            if Task.isCancelled { return }
            if !result.usedOfflineSearch {
                if searchCache.count > 50 { searchCache.removeAll() }
                searchCache[cacheKey] = (result.results, Date())
            }
            // Die POI-Ergänzung kann Sekunden später kommen — eine inzwischen geschlossene Liste
            // (Karte angetippt, Ziel gewählt) darf sie nicht wieder aufmachen.
            guard isStillSearching(query, explicit: showErrors) else { return }
            searchResults = result.results
            showSearchResults = !result.results.isEmpty || !contactResults.isEmpty
            if result.results.isEmpty && contactResults.isEmpty && showErrors { showToast(String(localized: "Keine Ergebnisse gefunden.")) }
            if result.usedOfflineSearch { showToast(String(localized: "Treffer aus den Offline-Daten (heruntergeladene Kartenpakete).")) }
        } catch {
            if Task.isCancelled { return }
            if showErrors { showToast(String(localized: "Suche fehlgeschlagen. Internetverbindung prüfen.")) }
        }
    }

    private func updateContactResults(_ query: String) {
        guard settings.contactSearch, query.count >= 2 else {
            if !contactResults.isEmpty { contactResults = [] }
            return
        }
        Task { [weak self] in
            let hits = await Task.detached(priority: .userInitiated) { ContactSearch.search(query) }.value
            guard let self, self.searchText.trimmingCharacters(in: .whitespaces) == query, !self.suppressSearch else { return }
            self.contactResults = hits
            if !hits.isEmpty { self.showSearchResults = true }
        }
    }

    /** Kontakt gewählt: erst jetzt geht dessen Adresse (ohne Namen) an die Ortssuche. */
    func selectContact(_ hit: ContactHit) {
        clearSearch()
        contactResults = []
        let near = currentPosition ?? map.centerPoint
        Task {
            var place = (try? await PhotonClient.search(hit.address, near: near))?.first
            if place == nil { place = (try? await NominatimClient.search(hit.address, near: near))?.first }
            if place == nil { place = OfflinePlacesStore.shared.search(hit.address, near: near).first }
            guard let place else {
                alertMessage = String(localized: "Die Adresse von \(hit.name) wurde nicht gefunden: \(hit.address)")
                return
            }
            addDestination(place.point, label: "\(hit.name), \(hit.address)")
            map.ease(center: place.point, zoom: 15)
        }
    }

    func selectSearchResult(_ result: SearchResult) {
        contactResults = []
        // Preise veralten — im Verlauf nur den Ort merken.
        RecentSearchesStore.add(SearchResult(displayName: result.displayName, lat: result.lat, lon: result.lon,
                                             boundingBox: result.boundingBox))
        addDestination(result.point, label: result.displayName)
        map.ease(center: result.point, zoom: 15)
        suppressSearch = true
        searchText = result.displayName
        suppressSearch = false
        dismissSearch()
    }

    /** Schließt Ergebnisliste UND Tastatur und bricht eine laufende Suche ab, damit späte
     *  Ergebnisse die Liste nicht wieder öffnen. */
    func dismissSearch() {
        searchTask?.cancel()
        searching = false
        showSearchResults = false
        searchFocused = false
        // Direkt über UIKit — der Umweg über @FocusState griff nicht immer.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /** Gehört eine (späte) Antwort noch zur aktuellen Suche und ist die Liste noch erwünscht? */
    private func isStillSearching(_ query: String, explicit: Bool) -> Bool {
        searchText.trimmingCharacters(in: .whitespaces) == query && (explicit || searchFocused || showSearchResults)
    }

    func clearSearch() {
        searchTask?.cancel()
        searching = false
        suppressSearch = true
        searchText = ""
        suppressSearch = false
        showSearchResults = false
        contactResults = []
    }

    func searchNearby(_ category: NearbyCategory) {
        guard let center = currentPosition else {
            showToast(String(localized: "Standort noch nicht verfügbar."))
            return
        }
        contactResults = []
        showToast(String(localized: "Suche in der Nähe …"))
        Task {
            if category == .fuel, !settings.tankerkoenigKey.trimmingCharacters(in: .whitespaces).isEmpty,
               await showFuelPrices(center: center) {
                return
            }
            do {
                let places = try await OverpassClient.fetchNearby(center: center, radiusMeters: 15_000, tags: category.tags, fallbackName: category.label)
                let sorted = places.sorted {
                    GeoUtils.distanceMeters(center, LatLon($0.lat, $0.lon)) < GeoUtils.distanceMeters(center, LatLon($1.lat, $1.lon))
                }.prefix(30)
                if sorted.isEmpty {
                    showToast(String(localized: "Nichts in der Nähe gefunden."))
                    return
                }
                searchResults = sorted.map { place in
                    let distance = FormatUtils.formatDistance(GeoUtils.distanceMeters(center, LatLon(place.lat, place.lon)))
                    let name = place.locality.map { "\(place.name) (\($0))" } ?? place.name
                    let parts = [name, distance, place.openStatusText].compactMap { $0 }
                    return SearchResult(displayName: parts.joined(separator: " · "), lat: place.lat, lon: place.lon, boundingBox: nil)
                }
                showSearchResults = true
                toast = nil
            } catch AppError.offlineMode {
                showToast(String(localized: "„In der Nähe“ braucht Internet (Offline-Modus ist an)."))
            } catch {
                showToast(String(localized: "Umkreissuche fehlgeschlagen."))
            }
        }
    }

    /**
     * Tankstellen mit aktuellem Preis (Tankerkönig, 10 km). false = ging nicht (Schlüssel falsch,
     * kein Netz) — dann sucht [searchNearby] wie ohne Schlüssel in OpenStreetMap.
     */
    private func showFuelPrices(center: LatLon) async -> Bool {
        do {
            let stations = try await TankerkoenigClient.stations(near: center, radiusKm: 10, fuel: settings.fuelType,
                                                                 sortByPrice: settings.fuelSortByPrice, apiKey: settings.tankerkoenigKey)
            guard !stations.isEmpty else { return false }
            // Bei „nach Preis“ liefert die API nur offene Tankstellen mit Preis; geschlossene ans Ende.
            let sorted = stations.filter { $0.price != nil } + stations.filter { $0.price == nil }
            searchResults = sorted.prefix(30).map { station in
                let name = station.place.map { "\(station.name) (\($0))" } ?? station.name
                let distance = FormatUtils.formatDistance(station.distanceKm * 1000)
                // Preis steht als Tafel rechts in der Zeile (FuelPriceView), nicht im Text.
                return SearchResult(displayName: "\(name) · \(distance)", lat: station.lat, lon: station.lon, boundingBox: nil,
                                    fuelType: settings.fuelType, fuelPrice: station.price)
            }
            showSearchResults = true
            showToast(TankerkoenigClient.isDemo(settings.tankerkoenigKey)
                      ? String(localized: "Demo-Schlüssel: Tankstellen echt, Preise nicht.") : String(localized: "Preise: Tankerkönig (MTS-K)"))
            return true
        } catch AppError.server(let message) {
            showToast(String(localized: "Tankerkönig: \(message) — zeige Tankstellen ohne Preise."))
        } catch {
            showToast(String(localized: "Spritpreise nicht erreichbar — zeige Tankstellen ohne Preise."))
        }
        // Meldung kurz stehen lassen, bevor die OSM-Suche ihren eigenen Hinweis zeigt.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        return false
    }

    // MARK: - Ort-Infos (Tipp auf die Karte)

    /** Angetippter Ort fürs Detail-Blatt; [details] kommt asynchron per Overpass nach. */
    struct PoiSelection: Identifiable {
        let id = UUID()
        let name: String
        let point: LatLon
        var details: PoiDetails?
        var loading = true
        var failed = false
    }

    @Published var poiSelection: PoiSelection? {
        didSet { if poiSelection == nil { poiTask?.cancel(); map.setSelectedPoi(nil) } }
    }
    private var poiTask: Task<Void, Never>?

    private func onMapTap(_ tap: MapTap) {
        guard !navigationActive, !pickingFavoriteLocation else { return }
        // Erster Tipp schließt nur Suchliste/Tastatur.
        if showSearchResults || searchFocused {
            dismissSearch()
            return
        }
        guard settings.poiTapEnabled else { return }
        if let name = tap.poiName, let point = tap.poiPoint {
            poiSelection = PoiSelection(name: name, point: point)
            loadPoiDetails()
        } else if !tap.hasPoiSymbols {
            // Karte ohne POI-Symbole: nächsten benannten Ort suchen, Blatt erst bei Treffer öffnen.
            poiTask?.cancel()
            poiTask = Task {
                do {
                    guard let details = try await PoiDetailsClient.fetchNearest(tap.point, radiusMeters: tap.radiusMeters) else {
                        if !Task.isCancelled { showToast(String(localized: "Hier ist kein Ort mit Namen eingetragen.")) }
                        return
                    }
                    if Task.isCancelled { return }
                    var selection = PoiSelection(name: details.name, point: details.point)
                    selection.details = details
                    selection.loading = false
                    poiSelection = selection
                    map.setSelectedPoi(details.point)
                } catch {
                    if !Task.isCancelled {
                        showToast(NetworkPolicy.fullyOffline ? String(localized: "Ort-Infos brauchen Internet (Offline-Modus ist an).") : String(localized: "Ort-Infos konnten nicht geladen werden."))
                    }
                }
            }
        }
    }

    /** Lädt die Details zum aktuell gewählten Ort (auch für „Erneut versuchen“). */
    func loadPoiDetails() {
        guard var selection = poiSelection else { return }
        map.setSelectedPoi(selection.point)
        selection.loading = true
        selection.failed = false
        poiSelection = selection
        let id = selection.id
        poiTask?.cancel()
        poiTask = Task {
            let details: PoiDetails?
            let failed: Bool
            do {
                details = try await PoiDetailsClient.fetch(name: selection.name, near: selection.point)
                failed = false
            } catch {
                details = nil
                failed = true
            }
            guard !Task.isCancelled, poiSelection?.id == id else { return }
            poiSelection?.details = details
            poiSelection?.loading = false
            poiSelection?.failed = failed
        }
    }

    func routeToPoi(_ selection: PoiSelection) {
        let label = selection.details?.address.map { "\(selection.name), \($0)" } ?? selection.name
        let point = selection.details?.point ?? selection.point
        poiSelection = nil
        addDestination(point, label: label)
        calculateRoute()
    }

    func savePoiAsFavorite(_ selection: PoiSelection) {
        let point = selection.details?.point ?? selection.point
        poiSelection = nil
        // Zweites Blatt erst öffnen, wenn das Detail-Blatt zu ist (sonst zeigt SwiftUI es nicht).
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            pendingFavorite = PendingFavorite(name: selection.name, point: point)
        }
    }

    // MARK: - Ziele

    private func onMapLongPress(_ point: LatLon) {
        if pickingFavoriteLocation {
            pickingFavoriteLocation = false
            pendingFavorite = PendingFavorite(name: Self.defaultLabel(point), point: point)
        } else {
            addDestination(point)
        }
    }

    static func defaultLabel(_ point: LatLon) -> String {
        String(format: String(localized: "Kartenpunkt (%.4f, %.4f)"), point.latitude, point.longitude)
    }

    func addDestination(_ point: LatLon, label: String? = nil) {
        waypoints.append(Waypoint(point: point, label: label ?? Self.defaultLabel(point)))
        // Ziel wurde bewusst gewählt — Nachführen soll nicht zur eigenen Position zurückspringen.
        followEnabled = false
        waypointsChanged()
    }

    func removeWaypoints(at offsets: IndexSet) {
        waypoints.remove(atOffsets: offsets)
        waypointsChanged()
    }

    func moveWaypoints(from source: IndexSet, to destination: Int) {
        let hadRoute = lastRoute != nil
        let before = waypoints.map(\.id)
        waypoints.move(fromOffsets: source, toOffset: destination)
        guard waypoints.map(\.id) != before else { return }
        waypointsChanged()
        if hadRoute, settings.recalcAfterReorder { calculateRoute() }
    }

    /** Zwischenstopps in die kürzeste Reihenfolge bringen (Endziel bleibt), danach neu berechnen. */
    func optimizeWaypointOrder() {
        guard waypoints.count >= 3, !optimizingStops, activeTour == nil, !navigationActive else { return }
        guard let start = currentPosition ?? map.centerPoint else {
            showToast(String(localized: "Standort noch nicht verfügbar."))
            return
        }
        optimizingStops = true
        let original = waypoints
        let profile = settings.routingProfile
        Task {
            defer { optimizingStops = false }
            let order = await StopOptimizer.order([start] + original.map(\.point), profile: profile)
            // In der Zwischenzeit selbst geändert → nichts überschreiben.
            guard waypoints.map(\.id) == original.map(\.id), order.count == original.count,
                  Set(order) == Set(original.indices) else { return }
            let reordered = order.map { original[$0] }
            guard reordered.map(\.id) != original.map(\.id) else {
                showToast(String(localized: "Die Reihenfolge ist schon die kürzeste."))
                return
            }
            waypoints = reordered
            waypointsChanged()
            calculateRoute(afterSuccess: { [weak self] in
                self?.showToast(String(localized: "Reihenfolge optimiert."))
            })
        }
    }

    // MARK: - Zurück zum Start

    /** „Zurück zum Start“ anbieten: nach einer Fahrt (bis 24 h), ohne gesetztes Ziel, weiter als 1 km vom Start. */
    var returnTripOffer: ReturnTripStart? {
        guard settings.returnTripChip, !navigationActive, waypoints.isEmpty, let start = returnTripStart,
              Date().timeIntervalSince(start.startedAt) < 24 * 3600 else { return nil }
        if let position = currentPosition, GeoUtils.distanceMeters(position, start.point) < 1000 { return nil }
        return start
    }

    /** Route zum Start der letzten Fahrt und gleich losfahren. */
    @discardableResult
    func startReturnTrip() -> Bool {
        guard let start = returnTripStart else {
            showToast(String(localized: "Noch keine Fahrt, zu der es zurückgehen könnte."))
            return false
        }
        if navigationActive { stopNavigation() }
        if activeTour != nil { endTour() }
        requestedSheet = .some(nil)
        clearSearch()
        waypoints = []
        addDestination(start.point, label: start.name)
        if currentPosition == nil {
            pendingAutoNavigation = true
            showToast(String(localized: "Warte auf den Standort …"))
        } else {
            calculateRoute(startNavigationAfter: true)
        }
        return true
    }

    /** Beim Navigationsstart den Startpunkt merken — außer die Fahrt führt gerade dorthin zurück. */
    private func rememberTripStart() {
        guard profileBeforeWalk == nil, let position = currentPosition, let destination = waypoints.last?.point else { return }
        if let start = returnTripStart, GeoUtils.distanceMeters(start.point, destination) < 300 {
            navigatingBackToStart = true
            return
        }
        navigatingBackToStart = false
        let favorite = FavoritesStore.list().first { GeoUtils.distanceMeters($0.point, position) < 150 }
        let start = ReturnTripStart(lat: position.latitude, lon: position.longitude,
                                    name: favorite?.name ?? String(localized: "Startpunkt"), startedAt: Date())
        returnTripStart = start
        ReturnTripStore.save(start)
        guard favorite == nil else { return }
        // Name nachladen („Bautzner Straße 12, Dresden“) — nur, wenn der Start inzwischen nicht ersetzt wurde.
        Task {
            guard let name = try? await NominatimClient.reverse(position), var current = returnTripStart,
                  current.startedAt == start.startedAt else { return }
            current.name = name
            returnTripStart = current
            ReturnTripStore.save(current)
        }
    }


    func clearDestinations() {
        waypoints.removeAll()
        waypointsChanged()
        restoreWalkProfile()
    }

    private func waypointsChanged() {
        // Selbst geänderte Ziele beenden eine GPX-Tour.
        if activeTour != nil { endTour() }
        map.setDestinations(waypoints.map(\.point))
        if navigationActive { stopNavigation() }
        resetRoute()
    }

    /** Ziele, die die Karte markiert (bei einer Tour: Halt + Tourende). */
    private func refreshDestinationMarkers() {
        map.setDestinations((tourStop.map { [$0.point] } ?? []) + waypoints.map(\.point))
    }

    private func resetRoute() {
        routeRequestNumber += 1
        routeLoading = false
        clearTraffic()
        detourPolygons = []
        lastRoute = nil
        elevationProfile = nil
        routeWeather = nil
        waypointOffset = 0
        routeOptions = []
        routeAttribution = nil
        selectedRouteIndex = 0
        instructions = []
        showInstructions = false
        map.setRoutes([], selected: 0)
    }

    // MARK: - Route

    /** [startNavigationAfter] = gleich losnavigieren (Widget/Siri „Nach Hause“); [afterSuccess] = danach ausführen. */
    func calculateRoute(startNavigationAfter: Bool = false, afterSuccess: (() -> Void)? = nil) {
        guard !waypoints.isEmpty else {
            showToast(String(localized: "Bitte zuerst ein Ziel wählen."))
            return
        }
        // Aus der Probefahrt heraus: erst zurück an den echten Standort.
        if demoDrive != nil { stopNavigation() }
        guard let start = currentPosition else {
            showToast(String(localized: "Standort noch nicht verfügbar."))
            return
        }
        if navigationActive { stopNavigation() }
        waypointOffset = 0
        let request = routeRequest(from: start)
        // OSRM liefert Alternativrouten nur bei genau Start + Ziel (kein Zwischenstopp, keine Tour).
        let alternatives = request.points.count == 2 && activeTour == nil && settings.alternativeRoutes
        routeRequestNumber += 1
        let number = routeRequestNumber
        routeLoading = true
        let profile = settings.routingProfile
        var avoid = activeTour == nil ? settings.avoidOptions : .none
        if activeTour == nil { avoid.excludePolygons = detourPolygons }
        // Gewohnte Strecke (gelernt): nur Auto, ein Ziel ohne Zwischenstopp, ohne „Meiden“.
        let habit: RouteHabit? = settings.learnRoutes && profile == .car && request.points.count == 2 && activeTour == nil && !avoid.isActive
            ? RouteHabitStore.best(start: request.points[0], destination: request.points[1]) : nil
        Task {
            let outcome: Result<RouteFetchResult, Error>
            do {
                var result = try await RouteFetcher.getRoutes(request.points, alternatives: alternatives, profile: profile, avoid: avoid)
                if let habit {
                    result = await RouteHabitStore.apply(habit, to: result, start: request.points[0], destination: request.points[1], startBearing: nil)
                }
                outcome = .success(result)
            } catch {
                outcome = .failure(error)
            }
            guard number == routeRequestNumber else { return }
            applyRouteResult(outcome, request: request, startNavigationAfter: startNavigationAfter, afterSuccess: afterSuccess)
        }
    }

    private func applyRouteResult(_ outcome: Result<RouteFetchResult, Error>, request: (points: [LatLon], finish: (OsrmRoute) -> OsrmRoute),
                                  startNavigationAfter: Bool, afterSuccess: (() -> Void)?) {
        do {
            defer { routeLoading = false }
            do {
                let result = try outcome.get()
                routeAttribution = result.attribution
                routeOptions = result.routes.map(request.finish)
                // Gelernte Strecke steht vorn; sonst auf Wunsch die kürzere, wenn sie kaum länger dauert.
                let chosen = result.habitCount != nil ? 0 : shorterRouteIndex(routeOptions)
                selectRoute(chosen)
                fitRouteInView(routeOptions[chosen])
                if let times = result.habitCount, chosen == 0 {
                    showToast(L("Deine übliche Strecke (%lld-mal gefahren) – andere Routen darunter.", times))
                }
                if result.usedOfflineRouting { showToast(String(localized: "Offline-Route berechnet.")) }
                if let note = result.avoidNote { showToast(note) }
                if let warning = result.vehicleWarning { alertMessage = warning }
                if startNavigationAfter { startNavigation() }
                afterSuccess?()
            } catch let error as OfflineRoutingError {
                restoreWalkProfile()
                alertMessage = String(localized: "Keine Internetverbindung – und offline ging es auch nicht:\n\(error.localizedDescription)")
            } catch {
                restoreWalkProfile()
                alertMessage = RouteFetcher.isConnectivityError(error)
                    ? String(localized: "Route konnte nicht berechnet werden. Internetverbindung prüfen oder unter „Offline-Karten“ ein Paket für dieses Gebiet herunterladen.")
                    : String(localized: "Keine Route gefunden. Ist das Ziel mit „\(settings.routingProfile.label)“ erreichbar?")
            }
        }
    }

    /** Index der kürzesten Route, die höchstens 12 % (und 2 min) länger dauert als die schnellste; sonst 0. */
    private func shorterRouteIndex(_ routes: [OsrmRoute]) -> Int {
        guard settings.preferShorterRoute, routes.count > 1, let fastest = routes.map(\.duration).min() else { return 0 }
        let allowed = routes.indices.filter { routes[$0].duration <= fastest * 1.12 + 120 }
        return allowed.min(by: { routes[$0].distance < routes[$1].distance }) ?? 0
    }

    func selectRoute(_ index: Int) {
        guard routeOptions.indices.contains(index) else { return }
        selectedRouteIndex = index
        let route = routeOptions[index]
        lastRoute = route
        map.setRoutes(routeOptions.map(\.geometry), selected: index)
        instructions = RouteProgressTracker.previewInstructions(route)
        updateElevationProfile(route)
        updateRouteWeather(route)
        updateFuelPrice()
        loadTraffic(route)
        loadWeatherWarnings(route)
    }

    // MARK: - Route offline sichern

    /**
     * Karte, Suchdaten und Straßennetz in einem 4 km breiten Korridor entlang der Route laden — damit
     * Navigation, Neuberechnung und Suche auch in Funklöchern gehen. Ein Paket in „Offline-Karten“.
     */
    func saveRouteOffline() {
        guard let route = lastRoute else { return }
        let corridor = RouteCorridor.chunks(route.geometry)
        guard !corridor.isEmpty else { return }
        let destination = waypoints.last.map { $0.label.components(separatedBy: ",").first ?? $0.label } ?? String(localized: "Ziel")
        let date = Date().formatted(date: .abbreviated, time: .omitted)
        let dark = UITraitCollection.current.userInterfaceStyle == .dark
        OfflineMapsManager.shared.downloadCorridor(name: String(localized: "Route nach \(destination) (\(date))"), corridor: corridor,
                                                   styleURL: dark ? MapController.darkStyleURL : MapController.lightStyleURL)
        let tiles = RouteCorridor.tileCount(corridor, minZoom: 6, maxZoom: 14)
        showToast(String(localized: "Route wird offline gesichert (≈ \(tiles.formatted()) Kacheln) — App dabei geöffnet lassen."))
    }

    // MARK: - Ankommen um …

    /** Vorgabe für das Blatt „Ankommen um …“ (z.B. Terminbeginn); nil = jetzt + Fahrzeit. */
    @Published var plannedArrival: Date?

    func openArrivalPlanner() {
        guard lastRoute != nil else { return }
        requestedSheet = .some(.arrivalPlanner)
    }

    /** Termin aus dem Kalender: Ort als Ziel, Route berechnen, dann „Ankommen um“ mit Terminbeginn öffnen. */
    func planTrip(_ trip: CalendarTrip) {
        requestedSheet = .some(nil)
        Task {
            var point = trip.point
            if point == nil {
                point = try? await NominatimClient.search(trip.location, near: currentPosition).first?.point
            }
            guard let point else {
                showToast(String(localized: "Ort des Termins nicht gefunden: \(trip.location)"))
                return
            }
            if navigationActive { stopNavigation() }
            clearSearch()
            waypoints = []
            addDestination(point, label: "\(trip.title), \(trip.location)")
            map.ease(center: point, zoom: 14)
            plannedArrival = trip.start
            calculateRoute(afterSuccess: { [weak self] in
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    self?.openArrivalPlanner()
                }
            })
        }
    }

    /** Losfahr-Erinnerung für die aktuelle Route. */
    func scheduleDeparture(arrival: Date) {
        guard let route = lastRoute, let destination = waypoints.last else { return }
        let departure = DeparturePlanner.departure(arrival: arrival, durationSeconds: route.duration, bufferMinutes: settings.departureBuffer)
        let name = destination.label.components(separatedBy: ",").first ?? destination.label
        Task {
            if await DeparturePlanner.scheduleReminder(departure: departure, arrival: arrival, destination: name, point: destination.point) {
                showToast(String(localized: "Erinnerung um \(departure.formatted(date: .omitted, time: .shortened)) gestellt."))
            } else {
                showToast(String(localized: "Mitteilungen sind für LumoGo aus — in den iPhone-Einstellungen erlauben."))
            }
        }
    }

    // MARK: - Spritkosten

    /** Eigener Tankerkönig-Schlüssel hinterlegt? Dann kommt der Literpreis nur von dort. */
    var usesTankerkoenig: Bool {
        let key = settings.tankerkoenigKey.trimmingCharacters(in: .whitespaces)
        return !key.isEmpty && !TankerkoenigClient.isDemo(key)
    }

    /** Literpreis für die Rechnung: Tankerkönig; der eigene Preis gilt nur ohne Schlüssel. */
    private var literPrice: Double? {
        guard usesTankerkoenig else { return settings.fuelPriceManual }
        guard let price = fuelPrice, price.fuel == settings.fuelType else { return nil }
        return price.price
    }

    /** Geschätzte Kosten für [meters] Fahrstrecke; nil = aus, kein Auto-Profil oder (noch) kein Preis. */
    func fuelCost(meters: Double) -> Double? {
        guard settings.fuelCostEnabled, settings.routingProfile == .car, let price = literPrice else { return nil }
        return meters / 1000 * settings.fuelConsumption / 100 * price
    }

    /**
     * Preis der nächsten offenen Tankstelle (Tankerkönig, gewählte Sorte), auf Wunsch der Durchschnitt im
     * Umkreis von 5 km. Neu nach 30 Minuten, nach 2 km Weg oder bei anderer Sorte; ohne Netz gilt der letzte Preis.
     */
    func updateFuelPrice() {
        guard settings.fuelCostEnabled, usesTankerkoenig, let center = demoRealLocation.map({ LatLon($0.coordinate) }) ?? currentPosition else { return }
        let fuel = settings.fuelType, nearest = settings.fuelPriceNearest
        if let price = fuelPrice, price.fuel == fuel, price.nearest == nearest, Date().timeIntervalSince(price.date) < 30 * 60,
           GeoUtils.distanceMeters(price.requestedAt, center) < 2000 { return }
        // Auch bei Fehlern den Dienst nicht im Sekundentakt fragen.
        guard Date().timeIntervalSince(fuelPriceTriedAt) > 20 else { return }
        fuelPriceTriedAt = Date()
        let key = settings.tankerkoenigKey.trimmingCharacters(in: .whitespaces)
        fuelPriceTask?.cancel()
        fuelPriceTask = Task {
            for radius in nearest ? [8.0, 25.0] : [5.0, 15.0] {
                guard let stations = try? await TankerkoenigClient.stations(near: center, radiusKm: radius, fuel: fuel,
                                                                            sortByPrice: false, apiKey: key), !Task.isCancelled else { return }
                if let info = FuelPriceInfo(stations: stations, near: center, fuel: fuel, nearest: nearest) {
                    fuelPrice = info
                    info.save()
                    return
                }
            }
        }
    }

    /**
     * Routenpunkte für den aktuellen Zustand + Nachbearbeitung der Antwort:
     *  - normal: Start + noch offene Ziele (ab [waypointOffset]);
     *  - GPX-Tour: Start + ggf. eingefügter Halt + restliche Durchgangspunkte; die Etappen zwischen
     *    Durchgangspunkten werden zusammengefasst (keine Ankunft an jedem Punkt), der Halt behält seine.
     */
    private func routeRequest(from start: LatLon) -> (points: [LatLon], finish: (OsrmRoute) -> OsrmRoute) {
        guard let tour = activeTour else {
            return ([start] + waypoints.map(\.point).dropFirst(waypointOffset), { $0 })
        }
        let vias = Array(tour.vias.dropFirst(min(tourProgress, tour.vias.count - 1)))
        let stop = tourStop.map { [$0.point] } ?? []
        let keep: Set<Int> = tourStop == nil ? [] : [0]
        return ([start] + stop + vias, { Tour.mergeViaLegs($0, keepArrivalAfter: keep) })
    }

    /** Wetter zur voraussichtlichen Durchfahrtszeit — eine späte Antwort für eine verworfene Route zählt nicht. */
    private func updateRouteWeather(_ route: OsrmRoute) {
        routeWeather = nil
        guard settings.routeWeather else { return }
        Task {
            guard let weather = try? await WeatherClient.forecast(along: route.geometry, durationSeconds: route.duration),
                  lastRoute == route else { return }
            routeWeather = weather
        }
    }

    /** Unterkante der oberen Karten / Höhe des Routen-Panels (gemessen in ContentView). */
    private var overlayTop: CGFloat = 160
    private var overlayBottom: CGFloat = 320
    /** Zuletzt eingepasste Route + Zeitpunkt: wächst das Panel kurz danach (Wetter, Höhenprofil), neu einpassen. */
    private var routeFit: (routeId: UUID, at: Date)?

    private func fitRouteInView(_ route: OsrmRoute) {
        // Freier Bereich zwischen oberen Karten, Routen-Panel und den Knopfspalten links/rechts (12 + 48 + Luft).
        map.fit(route.geometry, top: overlayTop + 16, bottom: overlayBottom + 16, side: 76)
        routeFit = (route.id, Date())
    }

    /** Neue Maße der Karten über der Karte; kurz nach dem Berechnen die Route nachführen. */
    func setRouteOverlay(top: CGFloat? = nil, bottom: CGFloat? = nil) {
        var changed = false
        if let top, top.isFinite, top > 0, abs(top - overlayTop) > 1 { overlayTop = top; changed = true }
        if let bottom, bottom.isFinite, bottom > 0, abs(bottom - overlayBottom) > 1 { overlayBottom = bottom; changed = true }
        guard changed, !navigationActive, let route = lastRoute, let fit = routeFit, fit.routeId == route.id,
              Date().timeIntervalSince(fit.at) < 4 else { return }
        map.fit(route.geometry, top: overlayTop + 16, bottom: overlayBottom + 16, side: 76)
    }

    /** Grobes Höhenprofil (Open-Elevation) — eine verspätete Antwort für eine bereits
     *  verworfene Route wird ignoriert. */
    private func updateElevationProfile(_ route: OsrmRoute) {
        elevationProfile = nil
        guard settings.routePreviewEnabled else { return }
        let samples = ElevationProfileBuilder.samplePoints(route.geometry)
        Task {
            guard let elevations = try? await ElevationClient.fetchElevations(samples.map(\.0)),
                  elevations.count == samples.count,
                  lastRoute == route else { return }
            elevationProfile = ElevationProfileBuilder.build(samples, elevations)
        }
    }

    // MARK: - Navigation

    func startNavigation() {
        guard let route = lastRoute else {
            showToast(String(localized: "Bitte zuerst eine Route berechnen."))
            return
        }
        let newTracker = RouteProgressTracker(route: route)
        routeRequestNumber += 1
        routeLoading = false
        rerouteFailed = false
        rerouteRetryAt = .distantPast
        tracker = newTracker
        navigationActive = true
        navigationStart = Date()
        movingSeconds = 0
        breaksAnnounced = 0
        lastMoveAt = Date()
        lastBreakTick = nil
        trackPoints = []
        trackMaxKmh = 0
        followEnabled = true
        showSearchResults = false
        // Display während der Navigation anlassen + Standort im Hintergrund weiterlaufen lassen.
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn
        if demoDrive == nil { location.setNavigating(true) }
        map.setPuckLow(settings.navPuckLow)
        resetGuidanceExtras()
        startTunnelWatch()
        // Losfahren am geparkten Auto: der gemerkte Parkplatz ist erledigt.
        if demoDrive == nil, profileBeforeWalk == nil, settings.routingProfile == .car, let car = parkedCar, let pos = currentPosition,
           GeoUtils.distanceMeters(pos, car.point) < 150 {
            forgetParking()
        }

        if demoDrive == nil { rememberTripStart() } else { journey.beginDemo() }
        if profileBeforeWalk == nil {
            journey.start(totalMeters: route.distance, seconds: route.duration)
            if demoDrive == nil { guide.tripStarted() }
        }
        styleMonitor = DrivingStyleMonitor()
        rescueDetector = RescueLaneDetector()
        announcedWeather = [:]
        jamDetourOffer = nil
        evaluatedJams = [:]
        announcer.reset()
        say(settings.shortAnnouncements ? L("Los geht's.") : newTracker.currentInstruction(), interrupt: true, clips: ["msg.start"])
        loadSpeedLimits(route)
        if let loc = lastLocation {
            var current = LatLon(loc.coordinate)
            // Richtung sofort aus der Route nehmen — im Stand gibt es keinen GPS-Kurs, die Kamera
            // stand sonst beim Start nach Norden statt in Fahrtrichtung.
            if let snap = newTracker.snapWithBearing(current) {
                current = snap.point
                navBearing = snap.bearing
                map.updatePuck(current, heading: navBearing)
            }
            updateHud(current, newTracker)
            map.ease(center: current, zoom: navZoom(loc.speed), pitch: currentTilt(), heading: cameraHeading())
        }
        if settings.liveActivityEnabled, demoDrive == nil {
            liveActivity.start(destination: waypoints.last.map { $0.label.components(separatedBy: ",").first ?? $0.label } ?? String(localized: "Ziel"),
                               backgroundHex: settings.resolvedHudBackgroundHex,
                               textHex: settings.hudTextHex ?? HexColor.contrastText(on: settings.resolvedHudBackgroundHex),
                               state: liveActivityState())
        }
    }

    /** Zustand fürs Navigations-Widget: HUD-Texte + schematische Route um die Position (Fahrtrichtung oben). */
    private func navWidgetState(_ current: LatLon, _ tracker: RouteProgressTracker, displayed: NavStep) -> NavWidgetState {
        // „Danach“: das Manöver nach dem gerade angezeigten.
        let shownIsNext = displayed.maneuverPoint == tracker.nextManeuver().maneuverPoint
        let then = tracker.maneuver(after: shownIsNext ? 2 : 1)
        let route = NavWidgetPublisher.localMeters(tracker.geometryAround(current), origin: current, heading: navBearing)
        let maneuver = NavWidgetPublisher.localMeters([displayed.maneuverPoint], origin: current, heading: navBearing).first
        let background = settings.resolvedHudBackgroundHex
        return NavWidgetState(
            active: true,
            distanceText: hud.distanceText,
            instruction: hud.instruction,
            symbolName: hud.icon.symbolName,
            symbolRotation: hud.icon.rotationDegrees,
            thenInstruction: then.flatMap { $0.maneuverType == "arrive" ? String(localized: "Ziel erreichen") : $0.instruction },
            etaText: hud.etaText,
            remainingText: hud.summaryText,
            destination: waypoints.last.map { $0.label.components(separatedBy: ",").first ?? $0.label } ?? String(localized: "Ziel"),
            updatedAt: Date(),
            backgroundHex: Int(background),
            textHex: Int(settings.hudTextHex ?? HexColor.contrastText(on: background)),
            routeHex: Int(settings.routeHex),
            route: route,
            maneuver: maneuver
        )
    }

    /** Anzeige für Sperrbildschirm/Dynamic Island — dieselben Texte wie das HUD. */
    private func liveActivityState() -> NavActivityAttributes.ContentState {
        let instruction = hud.instruction.isEmpty ? (tracker?.currentInstruction() ?? "") : hud.instruction
        return NavActivityAttributes.ContentState(
            distanceText: hud.distanceText,
            instruction: instruction,
            symbolName: hud.icon.symbolName,
            symbolRotation: hud.icon.rotationDegrees,
            etaText: hud.etaText,
            remainingText: hud.summaryText,
            arrived: false,
            progress: settings.islandProgress ? liveActivityProgress() : nil,
            speedLimit: settings.islandSpeedLimit ? speedLimit?.kmhValue : nil,
            roundaboutExit: settings.islandRoundaboutExit ? hud.icon.roundaboutExit : nil
        )
    }

    /** Zurückgelegter Anteil der Strecke (Fortschrittsbalken in der Dynamic Island). */
    private func liveActivityProgress() -> Double? {
        guard let tracker, let total = lastRoute?.distance, total > 0, let position = currentPosition else { return nil }
        let remaining = tracker.remainingDistance(tracker.snapToRoute(position))
        return min(max(1 - remaining / total, 0), 1)
    }

    /** „Beenden“-Knopf: wie [stopNavigation], merkt aber den Parkplatz, wenn man schon am Ziel ist. */
    func endNavigationByUser() {
        stopNavigation(userEnded: true)
    }

    /** [arrived] = am Ziel angekommen (Sperrbildschirm zeigt dann noch kurz „Angekommen“). */
    func stopNavigation(arrived: Bool = false, userEnded: Bool = false) {
        let wasNavigating = navigationActive
        if wasNavigating {
            routeRequestNumber += 1
            reroutingInProgress = false
        }
        freeRoadName = nil
        if wasNavigating, demoDrive == nil {
            if profileBeforeWalk != nil {
                if arrived, !walkingToDestination {
                    forgetParking()
                    showToast(String(localized: "Am Auto angekommen."))
                }
                restoreWalkProfile()
            } else if settings.parkingMemory, settings.routingProfile == .car, let pos = currentPosition,
                      arrived || (userEnded && waypoints.last.map { GeoUtils.distanceMeters(pos, $0.point) < 300 } ?? false) {
                // Angekommen oder kurz vor dem Ziel beendet → hier steht das Auto.
                rememberParking(at: pos, announce: true)
            }
        }
        if wasNavigating { LockScreenNav.shared.stop(arrived: arrived) }
        if wasNavigating, arrived, navigatingBackToStart {
            returnTripStart = nil
            ReturnTripStore.clear()
        }
        navigatingBackToStart = false
        if wasNavigating { guide.stop() }
        parkingOffer = nil
        parkingAsked = false
        walkTarget = nil
        jamDetourTask?.cancel()
        jamDetourTask = nil
        jamDetourOffer = nil
        tunnelTimer?.invalidate()
        tunnelTimer = nil
        deadReckoning = nil
        lastGoodFix = nil
        resetGuidanceExtras()
        restAreaTask?.cancel()
        restAreaTask = nil
        resetFuelStops()
        liveActivity.end(arrived: arrived)
        navWidget.clear()
        navigationActive = false
        arrivalDate = nil
        sharedArrival = nil
        etaShiftedTo = nil
        tracker = nil
        northUpNavigation = false
        speedLimitTask?.cancel()
        speedLimits.replace([])
        speedLimit = nil
        isSpeeding = false
        weatherAhead = nil
        UIApplication.shared.isIdleTimerDisabled = false
        location.setNavigating(false)
        finishDemoDrive(recalculate: arrived || userEnded)
        map.setPuckLow(false)
        map.ease(center: idleFollowCenter, pitch: currentTilt(), heading: 0)
        if wasNavigating, let shared = pendingSharedPlace {
            pendingSharedPlace = nil
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                applySharedPlace(shared)
            }
        }
    }

    private func logCompletedTrip() {
        guard let route = lastRoute, let destination = (walkTarget ?? waypoints.last)?.label else { return }
        let duration = Date().timeIntervalSince(navigationStart)
        var trip = Trip(
            id: UUID().uuidString,
            destinationName: destination,
            distanceMeters: route.distance,
            durationSeconds: duration,
            timestamp: Date()
        )
        if settings.recordTracks, trackPoints.count >= 2 {
            let driven = zip(trackPoints, trackPoints.dropFirst()).reduce(0) { $0 + GeoUtils.distanceMeters($1.0.point, $1.1.point) }
            trip.drivenMeters = driven
            trip.averageKmh = duration > 0 ? driven / duration * 3.6 : nil
            trip.maxKmh = trackMaxKmh
            trip.hasTrack = true
            TripTrackStore.save(tripId: trip.id, points: trackPoints)
        }
        trip.fuelCost = fuelCost(meters: trip.drivenMeters ?? route.distance)
        journey.complete(&trip, stories: guide.storiesThisTrip)
        if settings.drivingStyle, settings.routingProfile == .car { trip.style = styleMonitor.result }
        TripHistoryStore.add(trip)
        let badges = settings.badges ? BadgeStore.evaluate() : []
        if !badges.isEmpty {
            say(badges.count == 1 ? L("Neues Abzeichen: %@!", badges[0].title) : L("%lld neue Abzeichen!", badges.count))
        }
        // Poster nur für echte Fahrten anbieten, nicht für den Weg zum Bäcker.
        if !badges.isEmpty || (settings.tripPoster && (trip.drivenMeters ?? trip.distanceMeters) >= 20_000) {
            journey.arrival = JourneyTracker.Arrival(trip: trip, badges: badges)
        }
        // Strecke merken (nur ein Ziel, Auto, keine Tour): beim nächsten Mal gleich als erste Route.
        if settings.learnRoutes, settings.routingProfile == .car, activeTour == nil, waypoints.count == 1,
           let destination = waypoints.last?.point, trackPoints.count >= 8 {
            let track = trackPoints.map(\.point)
            Task.detached(priority: .utility) { RouteHabitStore.record(track: track, destination: destination) }
        }
    }

    /** Tour: erreichte Durchgangspunkte abhaken; Halt erreicht (zweite Etappe begonnen) → vergessen. */
    private func updateTourProgress(_ position: LatLon, _ tracker: RouteProgressTracker) {
        guard let tour = activeTour else { return }
        while tourProgress < tour.vias.count - 1, GeoUtils.distanceMeters(position, tour.vias[tourProgress]) < 80 {
            tourProgress += 1
        }
        if tourStop != nil, tracker.currentLegIndex() > 0 {
            tourStop = nil
            refreshDestinationMarkers()
        }
    }

    /** Streckenpunkt für das Fahrtenbuch: nur genaue Fixes, frühestens alle 10 m. */
    private func recordTrackPoint(_ loc: CLLocation) {
        guard settings.recordTracks || settings.learnRoutes, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 50 else { return }
        let kmh = loc.speed >= 0 ? loc.speed * 3.6 : nil
        // Höchstgeschwindigkeit nur aus gemessener Geschwindigkeit (GPS-Sprünge würden sonst Spitzen erzeugen).
        if let kmh, loc.speedAccuracy >= 0, loc.speedAccuracy < 3 { trackMaxKmh = max(trackMaxKmh, kmh) }
        let point = TrackPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
                               time: loc.timestamp.timeIntervalSince1970, kmh: kmh, limit: speedLimit?.kmhValue)
        if let last = trackPoints.last, GeoUtils.distanceMeters(last.point, point.point) < 10 { return }
        trackPoints.append(point)
    }

    /** [synthetic] = vom Tunnel-Modus geschätzte Position (kein echter GPS-Fix). */
    private func onLocationUpdate(_ loc: CLLocation, synthetic: Bool = false) {
        if demoDrive != nil, !synthetic {
            demoRealFix(loc)
            return
        }
        if !synthetic {
            lastRawFixAt = Date()
            lastRawAccuracy = loc.horizontalAccuracy
            if deadReckoning != nil {
                // Im Tunnel kommen oft wild springende, ungenaue Positionen — die geschätzte bleibt,
                // bis wieder ein genauer Fix da ist.
                guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 35 else { return }
                deadReckoning = nil
            }
        }
        lastLocation = loc
        let raw = LatLon(loc.coordinate)
        if !synthetic { updateWrongWay(loc, raw) }
        if !synthetic, loc.horizontalAccuracy <= 100 { updateParkingTimer() }

        // "Auf die Straße setzen": während der Navigation auf die Route projizieren, sonst über
        // OSRMs nearest-Dienst. Für Re-Routing bleibt die rohe Position maßgeblich.
        let display: LatLon
        if navigationActive, let snap = tracker?.snapWithBearing(raw) {
            // Auf der Route: Position aus der Route, Richtung aus der Route (Straßenrichtung voraus,
            // weich in Kurven, stimmt auch im Stand) — AUSSER man fährt erkennbar anders als die Route
            // (Wenden, Gegenrichtung beim Start, andere Fahrbahn): dann hat die echte Fahrtrichtung
            // Vorrang, sonst zeigte die Ansicht entgegen der Fahrtrichtung (Nutzermeldung).
            display = snap.point
            if BearingFilter.isReliable(loc), Self.angleDifference(loc.course, snap.bearing) > 60 {
                navBearing = loc.course
            } else {
                navBearing = snap.bearing
            }
            if BearingFilter.isReliable(loc) { lastReliableCourseAt = Date() }
        } else {
            display = navigationActive || !settings.snapToRoad ? raw : roadSnapper.snap(raw)
            if BearingFilter.isReliable(loc) {
                navBearing = loc.course
                lastReliableCourseAt = Date()
            } else if !navigationActive, settings.compassWhenIdle, Date().timeIntervalSince(lastReliableCourseAt) > 3,
                      let compass = location.compassHeading {
                // Freier Modus im Stand: Telefonausrichtung (während der Navigation nie, siehe CLAUDE.md).
                navBearing = compass
            }
        }
        lastDisplayPosition = display
        // Der Pfeil zeigt in BEIDEN Karten die echte Richtung — nur die Kamera bleibt in der
        // OSM-Karte genordet (cameraHeading()).
        map.smoothPuck = settings.smoothPuck
        map.updatePuck(display, heading: navBearing)

        if !hasCenteredOnFirstFix {
            hasCenteredOnFirstFix = true
            loadRainRadar()
            map.ease(center: display, zoom: 16, pitch: currentTilt(), duration: 0)
        }
        if pendingAutoNavigation {
            pendingAutoNavigation = false
            calculateRoute(startNavigationAfter: true)
        }

        guard navigationActive, let tracker else {
            // Freier Modus: nur die eigene Geschwindigkeit (ohne Route gibt es keine Tempolimits).
            updateCurrentSpeed(loc)
            updateFreeRoadName(raw)
            updateCompanions(display, speedMps: Double(speedKmh ?? 0) / 3.6, tracker: nil)
            if followEnabled { map.followPuck(zoom: idleFollowZoom, pitch: currentTilt()) }
            return
        }

        if !synthetic {
            recordTrackPoint(loc)
            if settings.drivingStyle, settings.routingProfile == .car {
                styleMonitor.add(speed: loc.speed, course: loc.course, accuracy: loc.horizontalAccuracy, time: loc.timestamp.timeIntervalSince1970)
            }
        }
        updateTourProgress(display, tracker)
        announcer.chainEnabled = settings.chainAnnouncements
        announcer.shortMode = settings.shortAnnouncements
        if tracker.advanceIfNeeded(display) {
            if let text = announcer.maneuverReached(tracker) { say(text, clips: announcer.clips) }
        }
        updateHud(display, tracker)
        updateSpeed(display, loc)
        updateGuidanceExtras(display, tracker, speedMps: max(loc.speed, 0))
        if demoDrive == nil { updateDestinationParking(display, tracker) }
        updateCompanions(display, speedMps: Double(speedKmh ?? 0) / 3.6, tracker: tracker)
        if !synthetic, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 35 {
            // Grundlage für den Tunnel-Modus: nur genaue Fixes auf der Route.
            lastGoodFix = tracker.distanceFromRoute(raw) <= 30
                ? (Date(), tracker.traveled(display), loc.speed >= 0 ? loc.speed : Double(speedKmh ?? 0) / 3.6)
                : nil
        }
        if !reroutingInProgress, settings.preAnnouncements,
           let text = announcer.preAnnouncement(tracker, distanceToNext: tracker.distanceToNextManeuver(display), speedMps: max(loc.speed, 0)) {
            say(text, clips: announcer.clips)
        }

        if tracker.isFinished && tracker.distanceToNextManeuver(display) < 15 {
            let atCar = profileBeforeWalk != nil && !walkingToDestination
            let target = walkTarget
            if target != nil {
                say(String(localized: "Parkplatz erreicht. Weiter geht es zu Fuß zum Ziel."))
            } else {
                say(atCar ? String(localized: "Sie sind an Ihrem Auto.") : String(localized: "Sie haben Ihr Ziel erreicht."),
                    clips: atCar ? nil : ["msg.arrived"])
            }
            if profileBeforeWalk == nil, demoDrive == nil { logCompletedTrip() }
            stopNavigation(arrived: true)
            if let target { walkToDestination(target) }
            return
        }

        if !synthetic {
            if tracker.distanceFromRoute(raw) <= Self.rerouteThresholdMeters {
                rerouteFailed = false
            } else if settings.autoReroute, !reroutingInProgress, Date() >= rerouteRetryAt {
                reroute(from: raw, legIndex: tracker.currentLegIndex())
            }
        }

        updateNavFlat(display, tracker, speedMps: max(loc.speed, 0))
        if followEnabled {
            map.followPuck(zoom: navZoom(loc.speed), pitch: currentTilt(), heading: cameraHeading())
        }
    }

    /** Reiseführer, Grenzen, Meilensteine. [tracker] = laufende Navigation. */
    private func updateCompanions(_ position: LatLon, speedMps: Double, tracker: RouteProgressTracker?) {
        // Zu Fuß zum Auto/vom Parkplatz ist keine Reise.
        guard profileBeforeWalk == nil else { return }
        journey.update(position, speedMps: speedMps,
                       remaining: tracker.map { ($0.remainingDistance(position), arrivalDate?.timeIntervalSinceNow ?? $0.remainingDuration(position)) })
        // In der Probefahrt keine Geschichten: sie gälten danach als erzählt.
        guard settings.travelGuide, demoDrive == nil else { return }
        let toManeuver = tracker.map { $0.isFinished ? 0 : $0.distanceToNextManeuver(position) / max(speedMps, 3) } ?? .infinity
        let ahead = tracker?.geometryAround(position, behindMeters: 0, aheadMeters: 900)
            ?? [position, TravelGuide.move(position, bearing: navBearing, meters: 500)]
        guide.update(TravelGuide.Situation(position: position, heading: navBearing, speedMps: speedMps, navigating: tracker != nil,
                                           secondsToManeuver: toManeuver, ahead: ahead))
    }

    // MARK: - Reiseführer & Planer

    /** „Erzähl mir was“ aus Navi-Leiste oder Menü. */
    func tellSomething() {
        if !settings.travelGuide { settings.travelGuide = true }
        if !settings.voiceEnabled { settings.voiceEnabled = true }
        if let position = lastDisplayPosition ?? currentPosition { updateCompanions(position, speedMps: Double(speedKmh ?? 0) / 3.6, tracker: tracker) }
        showToast(guide.tellSomething() ? L("Geschichte wird geladen …") : L("Hier gibt es gerade keine neue Geschichte."))
    }

    /** Reiseführer-Blatt geöffnet: Umgebung auch im Stand laden. */
    func prepareGuide() {
        guard settings.travelGuide, let position = lastDisplayPosition ?? currentPosition else { return }
        updateCompanions(position, speedMps: Double(speedKmh ?? 0) / 3.6, tracker: tracker)
        guide.refresh()
    }

    func answerKids() { say(JourneyTracker.kidsAnswer(seconds: journey.remainingSeconds), interrupt: false, force: true) }

    /** Mehrere Halte auf einmal einfügen (Pausenplaner): `alongMeters` ab aktueller Position bzw. Routenstart. */
    func addStopsOnRoute(_ places: [AlongRoutePlace]) {
        guard !places.isEmpty, activeTour == nil, let route = lastRoute else { return }
        let navigating = navigationActive
        let measure = navigating ? tracker : RouteProgressTracker(route: route)
        guard let measure, let position = navigating ? lastDisplayPosition : route.geometry.first else { return }
        var updated = waypoints
        // Von hinten nach vorn, dann verschieben sich die Plätze davor nicht.
        for place in places.sorted(by: { $0.alongMeters > $1.alongMeters }) {
            let index = (navigating ? waypointOffset : 0) + measure.legIndex(aheadMeters: place.alongMeters, from: position)
            updated.insert(Waypoint(point: place.point, label: place.name), at: min(index, max(waypoints.count - 1, 0)))
        }
        waypoints = updated
        if navigating, let raw = lastLocation.map({ LatLon($0.coordinate) }) {
            refreshDestinationMarkers()
            reroute(from: raw, legIndex: measure.currentLegIndex(), announce: false)
        } else {
            waypointsChanged()
            calculateRoute()
        }
        showToast(places.count == 1 ? L("1 Pause eingeplant.") : L("%lld Pausen eingeplant.", places.count))
    }

    /** Antwort des Einrastens da: Straßenname und eingerasteten Pfeil sofort zeigen (auch im Stand). */
    private func roadSnapperUpdated() {
        guard !navigationActive, let loc = lastLocation else { return }
        let raw = LatLon(loc.coordinate)
        let name = settings.roadNameFreeMode ? roadSnapper.roadName(near: raw) : nil
        if name != freeRoadName { freeRoadName = name }
        if settings.snapToRoad {
            let display = roadSnapper.snapped(raw)
            lastDisplayPosition = display
            map.updatePuck(display, heading: navBearing)
            // Im Stand kommt kein Fix mehr — sonst rückte nur der Pfeil auf die Straße und stand neben der Mitte.
            if followEnabled { map.followPuck(zoom: idleFollowZoom, pitch: currentTilt()) }
        }
    }

    /** Straßenname ohne Navigation: kommt mit dem Einrasten (OSRM `nearest` bzw. Offline-Straßennetz). */
    private func updateFreeRoadName(_ raw: LatLon) {
        var name: String?
        if settings.roadNameFreeMode {
            if !settings.snapToRoad { roadSnapper.observe(raw) }
            name = roadSnapper.roadName(near: raw)
        }
        if name != freeRoadName { freeRoadName = name }
    }

    // MARK: - Tempolimit

    /** Tempolimits + Straßenart (Autobahn, Tunnel) + Ausfahrten entlang der Route (nur online, Auto). */
    private func loadSpeedLimits(_ route: OsrmRoute) {
        speedLimitTask?.cancel()
        restAreaTask?.cancel()
        restAreaTask = nil
        resetFuelStops()
        speedLimits.replace([])
        speedLimit = nil
        motorwayPois = []
        restAreaPlaces = []
        routeHazards = []
        updateMarkerHazards(route)
        updateCurveHazards(route)
        loadTraffic(route)
        loadWeatherWarnings(route)
        guard !route.nodeLegs.isEmpty else { return }
        let routeId = route.id
        let includeHazards = settings.hazardWarnings || settings.speedCameraWarnings
        speedLimitTask = Task {
            await SpeedLimitMap.load(nodeLegs: route.nodeLegs, geometry: route.geometry, includeHazards: includeHazards) { [weak self] segments, junctions, hazards in
                guard let self, self.navigationActive, self.lastRoute?.id == routeId else { return }
                self.speedLimits.replace(segments, junctions: junctions, hazards: hazards)
                self.updateMotorwayPois(route)
                self.routeHazards = HazardDetector.project(hazards, line: route.geometry, cumulative: self.cumulativeDistances(route))
            }
        }
    }

    // MARK: - Autobahn-Leiste, Kreuzungsansicht, Tunnel-Modus

    private func cumulativeDistances(_ route: OsrmRoute) -> [Double] {
        if let cached = routeCumulative, cached.routeId == route.id { return cached.distances }
        let distances = AlongRouteSearch.cumulativeDistances(route.geometry)
        routeCumulative = (route.id, distances)
        return distances
    }

    /** Ausfahrten (aus den Routenknoten) + Rastanlagen (eigene Abfrage, sobald die Route Autobahn hat). */
    private func updateMotorwayPois(_ route: OsrmRoute) {
        guard let tracker, lastRoute?.id == route.id else { return }
        let cumulative = cumulativeDistances(route)
        let junctions = MotorwayInfo.junctionPois(speedLimits.junctions, tracker: tracker, line: route.geometry, cumulative: cumulative)
        motorwayPois = MotorwayInfo.mergeRestAreas(restAreaPlaces, into: junctions, line: route.geometry, cumulative: cumulative) { [speedLimits] point in
            speedLimits.peekSegment(at: point, maxDistanceMeters: 40)?.motorway ?? false
        }
        if restAreaTask == nil, settings.motorwayBar || settings.restAreaPanel, speedLimits.segments.contains(where: \.motorway) {
            restAreaTask = Task {
                guard let places = try? await MotorwayInfo.fetchRestAreas(line: route.geometry, cumulative: cumulative),
                      !Task.isCancelled, navigationActive, lastRoute?.id == route.id else { return }
                restAreaPlaces = places
                updateMotorwayPois(route)
            }
        }
    }

    /** Nächste Tankstelle an der Route (nicht auf der Autobahn — dort stehen die Rastanlagen). */
    private func nextFuelStop(_ traveled: Double) -> RestStopAhead? {
        guard let route = lastRoute, settings.routingProfile == .car else { return nil }
        loadFuelStops(route, traveled: traveled)
        let next = fuelStops.first {
            $0.along > traveled + 10 && speedLimits.peekSegment(at: $0.foot, maxDistanceMeters: 40)?.motorway != true
        }
        return next.map {
            RestStopAhead(id: $0.id, kind: .fuel, title: $0.name, distanceText: FormatUtils.formatDistance($0.along - traveled))
        }
    }

    /** Immer 30 km auf einmal, das nächste Stück 10 km vor dem Ende; nach einem Fehler 2 min Pause. */
    private func loadFuelStops(_ route: OsrmRoute, traveled: Double) {
        let cumulative = cumulativeDistances(route)
        let total = cumulative.last ?? 0
        let from = max(traveled, fuelLoadedUntil)
        guard fuelTask == nil, from < total - 50, traveled >= fuelLoadedUntil - 10_000, Date() >= fuelRetryAt else { return }
        let to = min(from + 30_000, total)
        fuelTask = Task {
            let found = try? await MotorwayInfo.fetchFuelStops(line: route.geometry, cumulative: cumulative, from: from, to: to)
            guard !Task.isCancelled, navigationActive, lastRoute?.id == route.id else { return }
            fuelTask = nil
            if let found {
                fuelStops += found
                fuelLoadedUntil = to
            } else {
                fuelRetryAt = Date().addingTimeInterval(120)
            }
        }
    }

    private func resetFuelStops() {
        fuelTask?.cancel()
        fuelTask = nil
        fuelStops = []
        fuelLoadedUntil = 0
        fuelRetryAt = .distantPast
    }

    /** Eigene Markierungen (Blitzer, Baustelle, Gefahr) auf der Route — geht auch offline. */
    private func updateMarkerHazards(_ route: OsrmRoute) {
        let hazards = MarkerStore.list().compactMap { marker in
            marker.kind.hazardKind.map { Hazard(id: "marker-\(marker.id)", kind: $0, point: marker.point) }
        }
        markerHazards = hazards.isEmpty ? [] : HazardDetector.project(hazards, line: route.geometry, cumulative: cumulativeDistances(route), maxOffset: 40)
    }

    /** Scharfe Kurven aus der Routenlinie (geht auch offline). */
    private func updateCurveHazards(_ route: OsrmRoute) {
        guard settings.curveWarnings, let tracker else {
            curveHazards = []
            return
        }
        let maneuvers = (1..<max(tracker.stepCount, 1)).map { tracker.maneuverAlong($0) }
        curveHazards = HazardDetector.curves(line: route.geometry, cumulative: cumulativeDistances(route), maneuverAlongs: maneuvers)
    }

    /**
     * Nächste Gefahrenstelle voraus: Anzeige ab 400 m, Ansage einmal je Stelle ≈ 8 s vorher (mind. 150 m).
     * Kurven nur ab 50 km/h (in der Stadt sind enge Kurven normal), Schulen nur werktags tagsüber.
     */
    private func updateHazards(_ current: LatLon, _ tracker: RouteProgressTracker, speedMps: Double) {
        refreshTrafficIfDue()
        // Vorschlag nach 90 s ohne Antwort verwerfen (die Ausfahrt ist dann meist vorbei).
        if let offer = jamDetourOffer, Date().timeIntervalSince(offer.createdAt) > 90 { jamDetourOffer = nil }
        guard settings.hazardWarnings || settings.curveWarnings || settings.speedCameraWarnings || !trafficHazards.isEmpty else {
            if hazardAhead != nil { hazardAhead = nil }
            return
        }
        let traveled = tracker.traveled(current)
        let cameras = settings.speedCameraWarnings, others = settings.hazardWarnings
        let candidates = (routeHazards + markerHazards).filter { $0.kind == .speedCamera ? cameras : others }
            + (settings.curveWarnings && speedMps >= 13.9 ? curveHazards : [])
            + trafficHazards
        // Verkehrsmeldungen schon ab 3 km zeigen (Stau, Sperrung), Gefahrenstellen erst ab 400 m.
        let next = candidates
            .filter { $0.along - traveled > 15 && $0.along - traveled <= (Self.isTrafficHazard($0) ? 3000 : 400) && $0.kind.isRelevant() }
            .min { $0.along < $1.along }
        guard let next else {
            if hazardAhead != nil { hazardAhead = nil }
            return
        }
        let distance = next.along - traveled
        let ahead = HazardAhead(id: next.id, kind: next.kind, distanceText: FormatUtils.formatDistance(distance), detail: next.detail)
        if hazardAhead != ahead { hazardAhead = ahead }
        if Self.isTrafficHazard(next) {
            // Ansage ≈ 1 min vorher (mind. 1,5 km), damit noch Zeit für eine Ausfahrt bleibt.
            if settings.trafficVoice, distance <= max(1500, speedMps * 60), distance >= 40, announcedHazards.insert(next.id).inserted {
                say(HazardDetector.trafficSentence(next.kind, meters: distance, delayMinutes: next.delayMinutes, length: next.length))
            }
        } else if distance <= max(150, speedMps * 8), distance >= 40, announcedHazards.insert(next.id).inserted {
            say(HazardDetector.sentence(next.kind, meters: distance))
        }
    }

    private static func isTrafficHazard(_ hazard: HazardOnRoute) -> Bool { hazard.id.hasPrefix("traffic-") }

    // MARK: - Verkehrslage (Autobahn GmbH)

    /** Welche Dienste die eingeschalteten Funktionen brauchen. */
    private var trafficServices: Set<AutobahnClient.Service> {
        var services: Set<AutobahnClient.Service> = []
        let overview = settings.trafficOnMap || settings.trafficRoutePanel
        if settings.trafficJams || settings.trafficDelayEta || settings.trafficJamDetour || settings.rescueLane || overview { services.insert(.warning) }
        if settings.trafficClosures || settings.trafficDetour || overview { services.insert(.closure) }
        if settings.trafficRoadworks || overview { services.insert(.roadworks) }
        if settings.trafficChargers { services.insert(.charger) }
        if settings.trafficParking { services.insert(.parking) }
        return services
    }

    /**
     * Meldungen für die Autobahnen der Route laden und auf die Route legen (nur Auto, nur online).
     * Schon geladen für diese Route → nur die Warnungen neu aufbauen.
     */
    private func loadTraffic(_ route: OsrmRoute, force: Bool = false) {
        if !force, routeTraffic?.routeId == route.id {
            applyTrafficToGuidance(route)
            return
        }
        trafficTask?.cancel()
        let services = trafficServices
        let roads = AutobahnClient.roads(of: route)
        guard settings.routingProfile == .car, !services.isEmpty, !roads.isEmpty else {
            clearTraffic()
            return
        }
        // Andere Route: alte Meldungen sofort weg (gehören zur vorherigen Linie).
        if routeTraffic?.routeId != route.id {
            routeTraffic = nil
            trafficHazards = []
        }
        trafficLoadStartedAt = Date()
        let line = route.geometry
        let cumulative = cumulativeDistances(route)
        trafficTask = Task {
            let loaded = await AutobahnClient.shared.load(roads: roads, services: services)
            let events = loaded.events
            let onRoute = await Task.detached(priority: .utility) {
                TrafficMatcher(line: line, cumulative: cumulative).matchAll(events)
            }.value
            guard !Task.isCancelled, lastRoute?.id == route.id else { return }
            routeTraffic = RouteTraffic(routeId: route.id, events: events, onRoute: onRoute, pois: loaded.pois, loadedAt: Date())
            applyTrafficToMap()
            applyTrafficToGuidance(route)
            checkJamDetour()
        }
    }

    /** Während der Navigation alle 5 Minuten neu laden (Staus ändern sich schnell). */
    private func refreshTrafficIfDue() {
        guard navigationActive, settings.trafficAnyEnabled || settings.rescueLane, let route = lastRoute,
              Date().timeIntervalSince(trafficLoadStartedAt) > 5 * 60 else { return }
        loadTraffic(route, force: true)
    }

    private func clearTraffic() {
        trafficTask?.cancel()
        trafficTask = nil
        routeTraffic = nil
        trafficHazards = []
        map.setTraffic([])
        map.setTrafficPois([])
    }

    /** Linien/Plaketten und Ladesäulen/Parkplätze nach den Einstellungen zeigen. */
    private func applyTrafficToMap() {
        guard let traffic = routeTraffic, traffic.routeId == lastRoute?.id else {
            map.setTraffic([])
            map.setTrafficPois([])
            return
        }
        map.setTraffic(settings.trafficOnMap ? traffic.events : [])
        map.setTrafficPois(traffic.pois.filter { $0.kind == .charger ? settings.trafficChargers : settings.trafficParking })
    }

    private func trafficKindEnabled(_ kind: TrafficEventKind) -> Bool {
        if kind.isTrafficFlow { return settings.trafficJams }
        if kind.isClosure { return settings.trafficClosures }
        return settings.trafficRoadworks
    }

    /** Meldungen auf der Route → Warnungen für die Navi-Leiste. */
    private func applyTrafficToGuidance(_ route: OsrmRoute) {
        guard let traffic = routeTraffic, traffic.routeId == route.id else {
            trafficHazards = []
            return
        }
        trafficHazards = traffic.onRoute.compactMap { item -> HazardOnRoute? in
            guard trafficKindEnabled(item.event.kind) else { return nil }
            let length = max(0, item.alongEnd - item.along)
            var detail = item.event.shortDetail
            if detail == nil, length >= 1000 { detail = FormatUtils.formatDistance(length) }
            return HazardOnRoute(id: "traffic-\(item.id)", kind: item.event.kind.hazardKind, along: item.along,
                                 detail: detail, delayMinutes: item.event.delayMinutes, length: length)
        }
    }

    /** Einstellungen der Verkehrslage geändert → neu laden bzw. Anzeige anpassen. */
    func trafficSettingsChanged() {
        guard let route = lastRoute else { return }
        loadTraffic(route, force: true)
        applyTrafficToMap()
    }

    /** Gemeldete Verzögerung, die noch vor einem liegt (anteilig, wenn man schon im Stau steht). */
    private func trafficDelaySeconds(_ current: LatLon, _ tracker: RouteProgressTracker) -> Double {
        guard settings.trafficDelayEta, let traffic = routeTraffic, traffic.routeId == lastRoute?.id else { return 0 }
        let traveled = tracker.traveled(current)
        var total = 0.0
        for item in traffic.onRoute where item.event.kind.isTrafficFlow {
            guard let minutes = item.event.delayMinutes, item.alongEnd > traveled else { continue }
            let span = item.alongEnd - item.along
            let fraction = item.along >= traveled || span <= 0 ? 1 : (item.alongEnd - traveled) / span
            total += Double(minutes) * 60 * fraction
        }
        return total
    }

    /** Vollsperrungen auf der aktuellen Route (für „Sperrung umfahren“). */
    var closuresOnRoute: [TrafficOnRoute] {
        guard let traffic = routeTraffic, traffic.routeId == lastRoute?.id else { return [] }
        return traffic.onRoute.filter { $0.event.kind == .closure }
    }

    /** Route um die Vollsperrungen herum neu berechnen (Valhalla mit Sperrflächen). */
    func detourClosures() {
        let closures = closuresOnRoute.map(\.event)
        guard !closures.isEmpty else { return }
        detourPolygons += TrafficDetour.polygons(for: closures)
        if navigationActive, let tracker, let raw = lastLocation.map({ LatLon($0.coordinate) }) {
            reroute(from: raw, legIndex: tracker.currentLegIndex())
        } else {
            calculateRoute(afterSuccess: { [weak self] in
                self?.showToast(String(localized: "Route um die Sperrung berechnet."))
            })
        }
    }

    // MARK: - Stau-Umfahrung

    /**
     * Staus voraus mit gemeldetem Zeitverlust: Route ohne die Stau-Abschnitte rechnen (Valhalla mit
     * Sperrflächen, wie „Sperrung umfahren“) und mit der jetzigen Route samt Verzögerung vergleichen.
     * Spart sie genug, Vorschlag zeigen (oder gleich übernehmen). [force] = von Siri, ohne Mindestwerte.
     */
    private func checkJamDetour(force: Bool = false) {
        guard navigationActive, activeTour == nil, settings.routingProfile == .car, force || settings.trafficJamDetour,
              jamDetourTask == nil, jamDetourOffer == nil, !reroutingInProgress,
              let tracker, let traffic = routeTraffic, traffic.routeId == lastRoute?.id,
              let raw = lastLocation.map({ LatLon($0.coordinate) }), let position = lastDisplayPosition else { return }
        let traveled = tracker.traveled(position)
        let minimumDelay = force ? 1 : max(settings.trafficJamDetourMinutes, 3)
        let now = Date()
        let jams = traffic.onRoute.filter { item in
            let kind = item.event.kind
            guard kind == .jam || kind == .accident || kind == .slow,
                  item.along - traveled > 800, item.along - traveled < 80_000,
                  (item.event.delayMinutes ?? 0) >= minimumDelay else { return false }
            return force || evaluatedJams[item.id].map { now.timeIntervalSince($0) > 15 * 60 } ?? true
        }
        guard !jams.isEmpty else {
            if force { say(String(localized: "Vor dir ist kein Stau gemeldet, den man umfahren müsste."), interrupt: true) }
            return
        }
        for jam in jams { evaluatedJams[jam.id] = now }
        let delayAhead = trafficDelaySeconds(position, tracker)
        let excludedDelay = Double(jams.compactMap(\.event.delayMinutes).reduce(0, +)) * 60
        let currentRemaining = tracker.remainingDuration(position) + delayAhead
        let polygons = TrafficDetour.polygons(for: jams.map(\.event))
        let legIndex = tracker.currentLegIndex()
        let points = [raw] + waypoints.map(\.point).dropFirst(min(waypointOffset + legIndex, max(waypoints.count - 1, 0)))
        guard points.count >= 2 else { return }
        var avoid = settings.avoidOptions
        avoid.excludePolygons = detourPolygons + polygons
        let bearing = lastLocation.flatMap { BearingFilter.isReliable($0) ? $0.course : nil }
        let routeId = lastRoute?.id
        let label = jams[0].event.kind.label
        if force { say(String(localized: "Ich suche eine Umfahrung."), interrupt: true) }
        jamDetourTask = Task {
            defer { jamDetourTask = nil }
            let result = try? await RouteFetcher.getRoutes(points, alternatives: false, profile: .car, avoid: avoid, startBearing: bearing)
            guard !Task.isCancelled, navigationActive, lastRoute?.id == routeId else { return }
            // Ohne Valhalla-Verlauf (Dienst nicht erreichbar) wäre es die alte Route durch den Stau.
            guard let result, result.attribution != nil, result.vehicleWarning == nil, let candidate = result.routes.first else {
                if force { say(String(localized: "Umfahrung gerade nicht möglich."), interrupt: true) }
                return
            }
            let candidateTotal = candidate.duration + max(0, delayAhead - excludedDelay)
            let saved = Int(((currentRemaining - candidateTotal) / 60).rounded())
            guard saved >= (force ? 1 : settings.trafficJamDetourMinutes) else {
                if force { say(String(localized: "Keine schnellere Umfahrung gefunden – die Route bleibt."), interrupt: true) }
                return
            }
            let offer = JamDetourOffer(route: candidate, legIndex: legIndex, savedMinutes: saved, jamLabel: label,
                                       polygons: polygons, createdAt: Date())
            if force || settings.trafficJamDetourAuto {
                acceptJamDetour(offer)
            } else {
                jamDetourOffer = offer
                say(String(localized: "\(label) voraus. Eine Umfahrung spart etwa \(saved) Minuten."), interrupt: true)
            }
        }
    }

    /** „Übernehmen“ in der Umfahrungs-Leiste. */
    func acceptJamDetour() {
        guard let offer = jamDetourOffer else { return }
        acceptJamDetour(offer)
    }

    func declineJamDetour() {
        jamDetourOffer = nil
    }

    private func acceptJamDetour(_ offer: JamDetourOffer) {
        jamDetourOffer = nil
        guard navigationActive, activeTour == nil, let tracker, tracker.currentLegIndex() == offer.legIndex else { return }
        detourPolygons += offer.polygons
        waypointOffset = min(waypointOffset + offer.legIndex, max(waypoints.count - 1, 0))
        installRerouted(offer.route)
        say(String(localized: "Umfahrung übernommen, spart etwa \(offer.savedMinutes) Minuten."), interrupt: true)
    }

    /** Siri „Stau umfahren“: offenen Vorschlag übernehmen oder jetzt suchen. */
    func avoidJamBySiri() -> String {
        guard navigationActive else { return String(localized: "Gerade läuft keine Navigation.") }
        if jamDetourOffer != nil {
            acceptJamDetour()
            return String(localized: "Umfahrung übernommen.")
        }
        guard routeTraffic != nil else { return String(localized: "Für diese Route liegen keine Verkehrsmeldungen vor.") }
        checkJamDetour(force: true)
        return String(localized: "Ich suche eine Umfahrung.")
    }

    /** Siri „Wie ist der Verkehr?“ */
    func trafficSummarySentence() -> String {
        guard let traffic = routeTraffic, traffic.routeId == lastRoute?.id else {
            return String(localized: "Für die aktuelle Route liegen keine Verkehrsmeldungen vor.")
        }
        var traveled = 0.0
        if navigationActive, let tracker, let position = lastDisplayPosition { traveled = tracker.traveled(position) }
        let ahead = traffic.onRoute.filter { $0.alongEnd > traveled && ($0.event.kind.isTrafficFlow || $0.event.kind == .closure) }
        guard let next = ahead.first else { return String(localized: "Auf den Autobahnen deiner Route ist alles frei.") }
        let flow = ahead.filter { $0.event.kind.isTrafficFlow }
        let delay = flow.compactMap(\.event.delayMinutes).reduce(0, +)
        var parts: [String] = []
        if !flow.isEmpty {
            parts.append(flow.count == 1 ? String(localized: "Auf deiner Route gibt es eine Staumeldung.")
                                         : String(localized: "Auf deiner Route gibt es \(flow.count) Staumeldungen."))
        }
        if delay > 0 { parts.append(String(localized: "Zusammen etwa \(delay) Minuten Verzögerung.")) }
        if ahead.contains(where: { $0.event.kind == .closure }) { parts.append(String(localized: "Achtung, auf der Route ist eine Vollsperrung gemeldet.")) }
        let km = Int((max(0, next.along - traveled) / 1000).rounded())
        parts.append(km < 1 ? String(localized: "Die nächste Meldung: \(next.event.kind.label), direkt vor dir.")
                            : String(localized: "Die nächste Meldung: \(next.event.kind.label) in \(km) Kilometern."))
        return parts.joined(separator: " ")
    }

    /** Tipp auf eine Meldung/Ladesäule/Parkplatz auf der Karte: Details anzeigen. */
    private func onTrafficTap(_ id: String) {
        guard let traffic = routeTraffic else { return }
        if let event = traffic.events.first(where: { $0.id == id }) {
            alertMessage = "\(event.kind.label): \(event.title)\n\n\(event.fullText)"
        } else if let poi = traffic.pois.first(where: { $0.id == id }) {
            alertMessage = "\(poi.title)\n\n\(poi.fullText)"
        }
    }

    private func resetGuidanceExtras() {
        hazardAhead = nil
        announcedHazards = []
        announcedExitHints = []
        junction = nil
        junctionSticky = nil
        arrowManeuverIndex = nil
        map.setManeuverArrow([])
        if !motorwayAhead.isEmpty { motorwayAhead = [] }
        if !restStopsAhead.isEmpty { restStopsAhead = [] }
        if sunGlare { sunGlare = false }
        sunGlareCheckedAt = .distantPast
        if rescueLane { rescueLane = false }
    }

    /** Kreuzungsansicht, Abbiegepfeil und Autobahn-Leiste für die aktuelle Position. */
    private func updateGuidanceExtras(_ current: LatLon, _ tracker: RouteProgressTracker, speedMps: Double) {
        if settings.junctionView,
           let result = JunctionView.state(tracker, current: current, speedMps: speedMps, sticky: junctionSticky) {
            junctionSticky = (result.state.stepIndex, result.trigger)
            if junction != result.state { junction = result.state }
        } else {
            junctionSticky = nil
            if junction != nil { junction = nil }
        }

        let arrowIndex = settings.maneuverArrow ? JunctionView.arrowManeuver(tracker, current: current) : nil
        if arrowIndex != arrowManeuverIndex {
            arrowManeuverIndex = arrowIndex
            map.setManeuverArrow(arrowIndex.map { JunctionView.arrow(tracker, index: $0, speedMps: speedMps) } ?? [])
        }

        updateHazards(current, tracker, speedMps: speedMps)
        updateRescueLane(current, tracker, speedMps: speedMps)
        updateWeatherWarnings(current, tracker, speedMps: speedMps)

        var ahead: [MotorwayAheadItem] = []
        var restStops: [RestStopAhead] = []
        let segment = speedLimits.peekSegment(at: current)
        if segment?.motorway == true {
            let traveled = tracker.traveled(current)
            if settings.restAreaPanel {
                restStops = MotorwayInfo.upcomingRestStops(motorwayPois, traveled: traveled)
            }
            if settings.motorwayBar {
                // Rastanlagen stehen dann links über dem Tempo — oben nur Ausfahrten und Kreuze.
                let pois = settings.restAreaPanel ? motorwayPois.filter { $0.kind == .exit || $0.kind == .interchange } : motorwayPois
                ahead = MotorwayInfo.upcoming(pois, traveled: traveled)
            }
            updateExitHint(current, tracker)
        } else if segment != nil, settings.restAreaPanel {
            // Straßenart bekannt und keine Autobahn: nächste Tankstelle.
            restStops = nextFuelStop(tracker.traveled(current)).map { [$0] } ?? []
        }
        if ahead != motorwayAhead { motorwayAhead = ahead }
        if restStops != restStopsAhead { restStopsAhead = restStops }
        updateSunGlare(current, tracker, speedMps: speedMps)
    }

    /**
     * Blendwarnung: Steht die Sonne tief (0,5°–15° über dem Horizont) und höchstens ≈ 25° neben der
     * Fahrtrichtung, kommt ein Hinweis (und höchstens alle 20 Minuten eine Ansage). Fahrtrichtung =
     * Richtung der Route auf den nächsten 150 m. Bei bedecktem Himmel/Regen laut Routen-Wetter nicht.
     */
    private func updateSunGlare(_ current: LatLon, _ tracker: RouteProgressTracker, speedMps: Double) {
        guard settings.sunGlareWarning else {
            if sunGlare { sunGlare = false }
            return
        }
        let now = Date()
        guard now.timeIntervalSince(sunGlareCheckedAt) >= 3 else { return }
        sunGlareCheckedAt = now
        let sun = SunPosition.at(now, current)
        var glare = false
        if sun.elevation > 0.5, sun.elevation < (sunGlare ? 17 : 15),
           let route = lastRoute, route.geometry.count >= 2 {
            let cumulative = cumulativeDistances(route)
            let traveled = tracker.traveled(current)
            let ahead = AlongRouteSearch.point(at: min(traveled + 150, cumulative.last ?? 0), on: route.geometry, cumulative: cumulative)
            if GeoUtils.distanceMeters(current, ahead) > 30 {
                let heading = GeoUtils.bearing(current, ahead)
                glare = Self.angleDifference(heading, sun.azimuth) <= (sunGlare ? 32 : 25)
            }
            if glare, let weather = routeWeather,
               let nearest = weather.points.min(by: { abs($0.alongMeters - traveled) < abs($1.alongMeters - traveled) }),
               nearest.weatherCode >= 3 {
                glare = false // bedeckt, Nebel, Regen, Schnee
            }
        }
        if glare != sunGlare { sunGlare = glare }
        if glare, speedMps > 5, now.timeIntervalSince(sunGlareAnnouncedAt) > 20 * 60 {
            sunGlareAnnouncedAt = now
            say(L("Achtung, tief stehende Sonne von vorn."))
        }
    }

    /** Vor der eigenen Ausfahrt: einmal ≈ 1,5 km vorher und einmal kurz davor die Spur ansagen. */
    private func updateExitHint(_ current: LatLon, _ tracker: RouteProgressTracker) {
        guard settings.exitLaneHint,
              let exit = motorwayPois.filter({ $0.isOurExit && $0.along > tracker.traveled(current) }).min(by: { $0.along < $1.along }),
              exit.kind == .exit || exit.kind == .interchange else { return }
        let distance = exit.along - tracker.traveled(current)
        let near = distance <= 350 && distance > 60
        guard near || (distance <= 1500 && distance > 800),
              announcedExitHints.insert("\(exit.id)-\(near)").inserted else { return }
        say(MotorwayInfo.exitHintSentence(exit, left: MotorwayInfo.exitIsOnLeft(exit, tracker: tracker), near: near))
    }

    /** Pausen-Erinnerung: nach [AppSettings.breakReminderMinutes] reiner Fahrzeit (Stillstand > 15 min setzt zurück). */
    private func updateBreakReminder() {
        guard navigationActive, demoDrive == nil, settings.breakReminderMinutes > 0 else {
            lastBreakTick = nil
            return
        }
        let now = Date()
        defer { lastBreakTick = now }
        guard let last = lastBreakTick else { return }
        if (speedKmh ?? 0) > 5 {
            movingSeconds += min(now.timeIntervalSince(last), 5)
            lastMoveAt = now
        } else if now.timeIntervalSince(lastMoveAt) > 15 * 60 {
            movingSeconds = 0
            breaksAnnounced = 0
        }
        guard movingSeconds >= Double(settings.breakReminderMinutes * 60 * (breaksAnnounced + 1)) else { return }
        breaksAnnounced += 1
        var text = String(localized: "Du fährst seit \(FormatUtils.formatDuration((movingSeconds / 60).rounded() * 60)). Zeit für eine Pause.")
        if let tracker, let position = lastDisplayPosition {
            let traveled = tracker.traveled(position)
            if let rest = motorwayPois.filter({ ($0.kind == .services || $0.kind == .restArea) && $0.along > traveled + 500 }).min(by: { $0.along < $1.along }) {
                text += " " + String(localized: "Nächste Rastmöglichkeit: \(rest.title) in \(FormatUtils.formatDistance(rest.along - traveled)).")
            }
        }
        say(text)
        showToast(text)
    }

    private func startTunnelWatch() {
        tunnelTimer?.invalidate()
        lastGoodFix = nil
        deadReckoning = nil
        tunnelTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tunnelTick() }
        }
    }

    /**
     * Tunnel-Modus: Bleibt der GPS-Empfang aus (keine oder nur sehr ungenaue Fixes), obwohl man
     * eben noch schneller als ≈ 30 km/h fuhr, rückt die Position mit dem letzten Tempo entlang der
     * Route weiter — Pfeil, Anweisungen und Ansagen laufen weiter. Liegt laut OSM ein Tunnel auf der
     * Route, sofort; sonst erst nach 4 s ohne jeden Fix (an der Ampel kommen ohnehin Fixes, solange
     * man abbremst). Endet beim ersten genauen Fix, nach 10 km (Tunnel) bzw. 2 km oder 10 Minuten.
     */
    private func tunnelTick() {
        guard navigationActive, settings.tunnelMode, let tracker, let good = lastGoodFix else {
            if deadReckoning != nil { deadReckoning = nil }
            return
        }
        let now = Date()
        let sinceGood = now.timeIntervalSince(good.time)
        if deadReckoning == nil {
            let noFix = now.timeIntervalSince(lastRawFixAt)
            let signalLost = noFix > 2.5 || (lastRawAccuracy > 50 && sinceGood > 2.5)
            guard signalLost, good.speed > 8 else { return }
            let tunnel = tunnelAhead(tracker, from: good.along)
            guard tunnel || noFix > 4 else { return }
            deadReckoning = DeadReckoning(inTunnel: tunnel)
        }
        let along = good.along + good.speed * sinceGood
        let maxDistance = deadReckoning?.inTunnel == true ? 10_000.0 : 2_000.0
        guard along - good.along <= maxDistance, sinceGood <= 600, along < tracker.totalLength - 30,
              let position = tracker.position(along: along) else {
            deadReckoning = nil
            lastGoodFix = nil
            return
        }
        let loc = CLLocation(coordinate: position.point.coordinate, altitude: 0, horizontalAccuracy: 10, verticalAccuracy: -1,
                             course: position.bearing, speed: good.speed, timestamp: now)
        onLocationUpdate(loc, synthetic: true)
    }

    /** Liegt kurz vor/an [along] ein Tunnelabschnitt (OSM `tunnel=*`)? */
    private func tunnelAhead(_ tracker: RouteProgressTracker, from along: Double) -> Bool {
        stride(from: along - 50, through: along + 400, by: 25).contains { d in
            guard let point = tracker.position(along: d)?.point else { return false }
            return speedLimits.peekSegment(at: point)?.tunnel == true
        }
    }

    /**
     * Geschwindigkeit in km/h: `CLLocation.speed`, falls gültig — iOS meldet oft -1 (Stand,
     * schwaches GPS, Gebäude). Dann aus Strecke/Zeit seit dem letzten Fix berechnen; bei kurzen
     * Aussetzern bleibt der letzte Wert bis zu 5 s stehen, danach 0 (Anzeige verschwindet nie).
     */
    private func updateCurrentSpeed(_ loc: CLLocation) {
        defer {
            previousFix = loc
            lastFixAt = Date()
        }
        var mps: Double?
        if loc.speed >= 0 {
            mps = loc.speed
        } else if let prev = previousFix, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 50,
                  prev.horizontalAccuracy >= 0, prev.horizontalAccuracy < 50 {
            let dt = loc.timestamp.timeIntervalSince(prev.timestamp)
            if dt >= 0.5 && dt <= 10 { mps = loc.distance(from: prev) / dt }
        }
        if let mps {
            speedKmh = Int((mps * 3.6).rounded())
            lastSpeedAt = Date()
        } else if speedKmh == nil || Date().timeIntervalSince(lastSpeedAt) > 5 {
            // Keine verwertbare Messung — meist Stillstand oder drinnen: 0 statt ausblenden.
            speedKmh = 0
        }
    }

    private func updateSpeed(_ position: LatLon, _ loc: CLLocation) {
        updateCurrentSpeed(loc)
        updateBreakReminder()
        speedLimit = speedLimits.limit(at: position)
        currentSpeedSegment = speedLimit != nil ? speedLimits.peekSegment(at: position) : nil
        // Kleine Toleranz: GPS misst die echte Geschwindigkeit, Tachos zeigen eher etwas mehr an.
        let over: Bool
        if let limit = speedLimit?.kmhValue, let kmh = speedKmh {
            let motorway = speedLimits.peekSegment(at: position)?.motorway == true
            over = kmh > limit + settings.tolerance(limit: limit, motorway: motorway)
        } else {
            over = false
        }
        isSpeeding = over
        guard over, let limit = speedLimit?.kmhValue else {
            speedingSince = nil
            return
        }
        let now = Date()
        if speedingSince == nil { speedingSince = now }
        // Erst nach 3 s Überschreitung warnen; dasselbe Limit höchstens alle 2 Minuten.
        guard settings.showSpeedLimit, settings.speedWarning,
              now.timeIntervalSince(speedingSince!) >= 3 else { return }
        if let last = lastSpeedWarning, last.limit == limit, now.timeIntervalSince(last.at) < 120 { return }
        lastSpeedWarning = (limit, now)
        say(String(localized: "Achtung, Tempolimit \(limit)."))
    }

    /** Kompass dreht den Pfeil nur im freien Modus und nur, wenn gerade kein GPS-Kurs vorliegt. */
    private func onCompassHeading(_ heading: Double) {
        guard !navigationActive, settings.compassWhenIdle, Date().timeIntervalSince(lastReliableCourseAt) > 3,
              let position = lastDisplayPosition else { return }
        navBearing = heading
        map.updatePuck(position, heading: heading)
    }

    /**
     * Neue Route ab der aktuellen Position zu den noch nicht erreichten Zielen. [legIndex] = Etappe
     * der bisherigen Route, in der man gerade ist (alles davor gilt als erreicht).
     */
    private func reroute(from current: LatLon, legIndex: Int, announce: Bool = true) {
        if activeTour == nil {
            waypointOffset = min(waypointOffset + legIndex, max(waypoints.count - 1, 0))
        } else if legIndex > 0 {
            tourStop = nil // Halt schon erreicht
        }
        let request = routeRequest(from: current)
        guard request.points.count >= 2 else { return }
        reroutingInProgress = true
        routeRequestNumber += 1
        let number = routeRequestNumber
        if announce, !rerouteFailed { say(String(localized: "Route wird neu berechnet."), interrupt: true, clips: ["msg.reroute"]) }
        let profile = settings.routingProfile
        var avoid = activeTour == nil ? settings.avoidOptions : .none
        if activeTour == nil { avoid.excludePolygons = detourPolygons }
        // Ohne erlaubte Kehrtwende: die neue Route beginnt in Fahrtrichtung (nur bei verlässlichem GPS-Kurs
        // und echter Fahrt — im Stand/bei einem Halt-Einfügen gilt keine Richtung).
        let bearing: Double? = !settings.rerouteUTurn && announce ? lastLocation.flatMap { BearingFilter.isReliable($0) ? $0.course : nil } : nil
        Task {
            defer { if number == routeRequestNumber { reroutingInProgress = false } }
            do {
                let result = try await RouteFetcher.getRoutes(request.points, alternatives: false, profile: profile, avoid: avoid, startBearing: bearing)
                guard number == routeRequestNumber, navigationActive, let raw = result.routes.first else { return }
                installRerouted(request.finish(raw))
                if let warning = result.vehicleWarning {
                    alertMessage = warning
                    say(warning)
                    return
                }
                // Kein „Los geht's auf …“ mitten auf der Fahrt: die nächste Vorankündigung kommt von selbst.
                say(L("Neue Route berechnet."), clips: ["msg.newroute"])
            } catch {
                guard number == routeRequestNumber else { return }
                rerouteFailed = true
                rerouteRetryAt = Date().addingTimeInterval(15)
                showToast(String(localized: "Neuberechnung fehlgeschlagen."))
            }
        }
    }

    /** Neue Route während der Navigation übernehmen (Neuberechnung, Stau-Umfahrung). */
    private func installRerouted(_ route: OsrmRoute) {
        rerouteFailed = false
        rerouteRetryAt = .distantPast
        lastRoute = route
        routeOptions = [route]
        selectedRouteIndex = 0
        map.setRoutes([route.geometry], selected: 0)
        let newTracker = RouteProgressTracker(route: route)
        tracker = newTracker
        if let driver = demoDriver { demoDriver = DemoDriver(tracker: newTracker, startSpeed: driver.speed) }
        resetGuidanceExtras()
        lastGoodFix = nil
        instructions = RouteProgressTracker.previewInstructions(route)
        announcer.reset()
        jamDetourOffer = nil
        loadSpeedLimits(route)
    }

    private func updateHud(_ current: LatLon, _ tracker: RouteProgressTracker) {
        let remainingDistance = tracker.remainingDistance(current)
        let remainingDuration = tracker.remainingDuration(current) + trafficDelaySeconds(current, tracker)
        // Das gerade angesagte Manöver bleibt sichtbar, bis man es durchfahren hat.
        let (next, distanceToNext) = tracker.displayedManeuver(current)
        let arrival = Date().addingTimeInterval(remainingDuration)
        arrivalDate = arrival
        if settings.etaSharePrompt, let shared = sharedArrival, abs(arrival.timeIntervalSince(shared)) > 5 * 60 {
            let text = FormatUtils.formatEta(remainingDuration)
            if etaShiftedTo != text { etaShiftedTo = text }
        }
        hud = NavHudState(
            distanceText: FormatUtils.formatDistance(distanceToNext),
            instruction: next.instruction,
            icon: ManeuverIconResolver.resolve(type: next.maneuverType, modifier: next.maneuverModifier, exit: next.exit),
            etaText: FormatUtils.formatEta(remainingDuration),
            summaryText: "\(FormatUtils.formatDistance(remainingDistance)) · \(FormatUtils.formatDuration(remainingDuration))",
            // Spurempfehlung erst kurz vor der Abzweigung (wie Google Maps).
            lanes: settings.laneGuidance && distanceToNext <= 400 ? (next.lanes ?? []) : [],
            roadName: settings.showRoadName ? tracker.currentRoadName(current) : nil,
            distanceMeters: distanceToNext
        )
        guard demoDrive == nil else { return }
        LockScreenNav.shared.update(mode: settings.lockScreenMode, hud: hud, arrival: arrival)
        if navigationActive {
            liveActivity.update(liveActivityState())
            if settings.navWidgetEnabled { navWidget.publish(navWidgetState(current, tracker, displayed: next)) }
        }
    }

    // MARK: - Ankunftszeit teilen

    /** „Ich bin voraussichtlich um 17:42 in … (noch 12 km).“ + Kartenlink zum Ziel. */
    private func etaShareText() -> String? {
        guard navigationActive, let arrival = arrivalDate, let destination = waypoints.last else { return nil }
        let time = arrival.formatted(date: .omitted, time: .shortened)
        let name = destination.label.components(separatedBy: ",").first ?? destination.label
        let rest = hud.summaryText.components(separatedBy: " · ").first.map { String(localized: " (noch \($0))") } ?? ""
        let p = destination.point
        let link = String(format: "https://www.openstreetmap.org/?mlat=%.5f&mlon=%.5f#map=17/%.5f/%.5f", p.latitude, p.longitude, p.latitude, p.longitude)
        return String(localized: "Ich bin voraussichtlich um \(time) in \(name)\(rest).\n\(link)")
    }

    /** Teilen-Menü; nur wenn wirklich geteilt wurde, gilt die Zeit als „geteilt“ (für den Verschiebe-Hinweis). */
    func shareEta() {
        guard !blockedInDemo(), let text = etaShareText() else { return }
        let arrival = arrivalDate
        ShareSheet.present(items: [text]) { [weak self] completed in
            guard let self, completed else { return }
            self.sharedArrival = arrival
            self.etaShiftedTo = nil
        }
    }

    func dismissEtaShift() {
        // Hinweis weg; erst bei weiteren 5 Minuten Verschiebung (ab jetzt) wieder.
        sharedArrival = arrivalDate
        etaShiftedTo = nil
    }

    // MARK: - Sprachausgabe

    /** [voice] = andere Stimme als die der Navi-Ansagen. [clips] = dieselbe Ansage aus aufgenommenen Bausteinen (eigene Stimme); fehlt einer, spricht die normale Stimme. */
    private func say(_ text: String, interrupt: Bool = false, force: Bool = false, voice: String = "", clips: [String]? = nil) {
        guard settings.voiceEnabled || force else { return }
        if demoDrive != nil, !settings.demoDriveVoice, !force { return }
        if settings.customVoice, let clips, let urls = CustomVoiceStore.urls(clips) {
            speech.speakClips(urls, volume: settings.speechVolume * (force ? 1 : speedVolumeFactor),
                              duckOthers: settings.duckMusic, interrupt: interrupt)
            return
        }
        speech.speak(
            SpeechService.polished(text),
            voiceIdentifier: [voice, settings.voiceIdentifier].first { !$0.isEmpty },
            rate: settings.speechRate,
            volume: settings.speechVolume * (force ? 1 : speedVolumeFactor),
            duckOthers: settings.duckMusic,
            interrupt: interrupt
        )
    }

    /**
     * Lautstärke nach Tempo (nur Navigation): Apps können die Systemlautstärke nicht anheben —
     * deshalb unter 30 km/h 75 % der eingestellten Lautstärke, ab 100 km/h 100 %, dazwischen gleitend.
     */
    private var speedVolumeFactor: Float {
        guard settings.speedAdaptiveVolume, navigationActive, let kmh = speedKmh else { return 1 }
        return Self.speedVolumeFactor(kmh: kmh)
    }

    static func speedVolumeFactor(kmh: Int) -> Float {
        let t = min(max((Float(kmh) - 30) / 70, 0), 1)
        return 0.75 + 0.25 * t
    }

    /** Hörprobe für die Einstellungen (auch wenn Ansagen aus sind). */
    func previewVoice() {
        say(String(localized: "In 300 Metern rechts abbiegen auf Hauptstraße. Danach links halten."), interrupt: true, force: true)
    }

    /** Hörprobe für Geschichten: Jahrhundert, Jahreszahl und Herrschername sind für die Stimmen am schwierigsten. */
    func previewStoryVoice() {
        tellStory([String(localized: "Es war einmal eine Burg aus dem 14. Jahrhundert."),
                   String(localized: "Im Jahr 1742 zog dort Graf Otto II. ein und blieb bis an sein Lebensende.")]) { _ in }
    }

    private func tellStory(_ sentences: [String], completion: @escaping (Bool) -> Void) {
        let voice = settings.storyVoiceIdentifier.isEmpty ? settings.voiceIdentifier : settings.storyVoiceIdentifier
        speech.tellStory(sentences, voiceIdentifier: voice.isEmpty ? nil : voice, rate: settings.storyRate,
                         volume: settings.speechVolume, duckOthers: settings.duckMusic, completion: completion)
    }

    /** Kleinster Winkel zwischen zwei Richtungen (0…180°). */
    private static func angleDifference(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    /** Zoomstufe während der Navigation: nach Tempo oder fest. */
    private func navZoom(_ speedMps: Double) -> Double {
        // Vor einer Abbiegung: so weit heraus, dass sie im Bild ist, beim Näherkommen wieder heran.
        if navigationActive, navFlat, let turn = navTurnZoom { return turn }
        let base = settings.autoZoom ? NavZoom.forSpeed(speedMps) : 17
        // Kreuzungsansicht: eine Stufe näher heran.
        return junction != nil ? min(base + 1, 19) : base
    }

    // MARK: - Kamera

    /** Beim Folgen ohne Navigation: Kamerafahrten enden auf dem Pfeil (sonst bliebe eine halb
     *  fertige Fahrt stehen, wenn eine neue beginnt). */
    private var idleFollowCenter: LatLon? { followEnabled && !navigationActive ? lastDisplayPosition : nil }

    func recenter() {
        followEnabled = true
        guard let loc = lastLocation else { return }
        // Auf den gezeichneten Pfeil zentrieren (auf die Straße gesetzt), nicht auf die rohe GPS-Position.
        let center = tracker?.snapToRoute(LatLon(loc.coordinate)) ?? lastDisplayPosition ?? LatLon(loc.coordinate)
        if navigationActive {
            map.ease(center: center, zoom: navZoom(loc.speed), pitch: currentTilt(), heading: cameraHeading(), duration: 0.8)
        } else {
            // Weit herausgezoomt: auch wieder heran (vorher blieb der Zoom stehen, Nutzermeldung).
            let zoom = map.zoomLevel < 15 ? 16 : map.zoomLevel
            recenterZoom = (zoom, Date().addingTimeInterval(2.5))
            map.ease(center: center, zoom: zoom, pitch: currentTilt(), duration: 0.8)
        }
    }

    /** Ziel-Zoom des Standort-Knopfs: Ein GPS-Punkt während der Kamerafahrt bricht sie ab, das Folgen führt sie dann zu Ende. */
    private var recenterZoom: (zoom: Double, until: Date)?
    private var idleFollowZoom: Double? { recenterZoom.flatMap { $0.until > Date() ? $0.zoom : nil } }

    func toggle3D() {
        is3DEnabled.toggle()
        map.ease(center: idleFollowCenter, pitch: currentTilt(), duration: 0.4)
    }

    /** Kamera dreht nur in der Vektorkarte mit der Fahrtrichtung; die klassische OSM-Karte bleibt
     *  nordausgerichtet (wie osmdroid auf Android) — dort zeigt nur der Pfeil die Richtung. */
    private func cameraHeading() -> Double {
        mapRotatable && !northUpNavigation ? navBearing : 0
    }

    /** Vektorkarte immer drehbar, die OSM-Karte nur mit Einstellung „Karte drehbar“. */
    var mapRotatable: Bool {
        settings.mapEngine.supports3D || settings.osmRotatable
    }

    /** Kompass-Knopf: frei = Karte nach Norden drehen; Navigation = „Norden oben“ umschalten. */
    func compassTapped() {
        if navigationActive {
            northUpNavigation.toggle()
            showToast(northUpNavigation ? String(localized: "Norden oben") : String(localized: "In Fahrtrichtung"))
            map.ease(heading: cameraHeading(), duration: 0.5)
        } else {
            map.ease(center: idleFollowCenter, heading: 0, duration: 0.5)
        }
    }

    private func currentTilt() -> Double {
        if !is3DEnabled || !settings.mapEngine.supports3D { return 0 }
        // Kurz vor dem Abbiegen flach (2D) — so ist die Kreuzung besser zu überblicken; danach wieder 3D.
        if navigationActive, navFlat { return 0 }
        return navigationActive ? Self.navTilt : Self.idle3DTilt
    }

    /** Höchstens ab dieser Entfernung zum nächsten Manöver zeigt die Navigation die Karte in 2D. */
    private static let flatBeforeTurnMeters = 500.0
    /** Gerade flach (2D) wegen eines nahen Manövers — siehe `updateNavFlat`. */
    private var navFlat = false
    /** Manöver, zu dem die flache Ansicht gehört (Wechsel nur, wenn es durchfahren ist). */
    private var navFlatIndex: Int?
    private var navFlatChangedAt = Date.distantPast
    /** Zoom, bei dem die nächste Abbiegung ganz im Bild ist (nur in der flachen Ansicht). */
    private var navTurnZoom: Double?

    /**
     * Kurz vor einem Manöver flach (≈ 15 s vorher, 150–500 m), sobald es durchfahren ist wieder 3D —
     * früher blieb die Karte nach der Kreuzung flach, weil das nächste Manöver oft unter 500 m entfernt
     * war (Nutzermeldung). Nach einer Kreuzung erst 60 m in 3D, bevor die nächste wieder flach macht.
     * Gilt nur für die Vektorkarte; die OSM-Karte ist ohnehin immer flach.
     */
    private func updateNavFlat(_ current: LatLon, _ tracker: RouteProgressTracker, speedMps: Double) {
        navTurnZoom = nil
        guard let index = tracker.junctionManeuverIndex(current, passedMeters: 10), index > 0 else {
            setNavFlat(false, index: nil)
            return
        }
        let traveled = tracker.traveled(current)
        let toGo = max(tracker.maneuverAlong(index) - traveled, 0)
        let window = min(max(speedMps * 15, 150), Self.flatBeforeTurnMeters)
        let held = Date().timeIntervalSince(navFlatChangedAt) >= 3
        if navFlat {
            // Flach bleibt flach, bis die Abbiegung durchfahren ist — Tempo- oder GPS-Schwankungen
            // schalten nicht mehr hin und her (Nutzermeldung „wechselt immer“). Kommt gleich die
            // nächste Abbiegung, bleibt die Karte flach statt kurz in 3D zu springen.
            if navFlatIndex != index {
                if toGo <= window + 150 {
                    navFlatIndex = index
                } else if held {
                    setNavFlat(false, index: nil)
                }
            }
        } else if toGo <= window, held, traveled - tracker.maneuverAlong(index - 1) >= 40 || toGo <= 60 {
            setNavFlat(true, index: index)
        }
        if navFlat, settings.autoZoom { navTurnZoom = zoomShowing(meters: toGo + 40, at: current) }
    }

    private func setNavFlat(_ flat: Bool, index: Int?) {
        navFlatIndex = index
        guard flat != navFlat else { return }
        navFlat = flat
        navFlatChangedAt = Date()
    }

    /** Zoomstufe, bei der [meters] vor dem Pfeil (bis zum oberen Rand) ins Bild passen. */
    private func zoomShowing(meters: Double, at point: LatLon) -> Double {
        let room = Double(max(max(map.viewHeight * 0.5, 200) - map.puckLift, 120))
        let metersPerPoint = max(meters, 60) / room
        let zoom = log2(cos(point.latitude * .pi / 180) * 2 * .pi * 6_378_137 / (512 * metersPerPoint))
        return zoom.isFinite ? min(max(zoom, 14), 18.5) : 16
    }

    // MARK: - Favoriten

    struct PendingFavorite: Identifiable {
        let id = UUID()
        var name: String
        let point: LatLon
    }

    @Published var pendingFavorite: PendingFavorite?

    func saveCurrentPositionAsFavorite() {
        guard let pos = currentPosition else {
            showToast(String(localized: "Standort noch nicht verfügbar."))
            return
        }
        pendingFavorite = PendingFavorite(name: String(localized: "Mein Standort"), point: pos)
    }

    func saveSearchResultAsFavorite(_ result: SearchResult) {
        pendingFavorite = PendingFavorite(name: result.displayName, point: result.point)
    }

    func confirmFavorite(name: String, point: LatLon, asHome: Bool, symbol: String? = nil, colorHex: Int? = nil, group: String? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let finalName = trimmed.isEmpty ? Self.defaultLabel(point) : trimmed
        let cleanGroup = group?.trimmingCharacters(in: .whitespaces)
        if asHome {
            FavoritesStore.setHome(name: finalName, point: point, symbol: symbol, colorHex: colorHex, group: cleanGroup)
        } else {
            FavoritesStore.add(name: finalName, point: point, symbol: symbol, colorHex: colorHex, group: cleanGroup)
        }
        showToast(asHome ? String(localized: "Als Zuhause gespeichert.") : String(localized: "Favorit gespeichert."))
    }

    /** Favoriten-Pins auf der Karte (Einstellung „Favoriten auf der Karte“). */
    func refreshFavoriteMarkers() {
        let notes = settings.osmNotesOnMap && !navigationActive ? osmNotes.map {
            Favorite(id: OsmNote.pinPrefix + "\($0.id)", name: $0.title, point: $0.point, isHome: false,
                     symbol: "exclamationmark.bubble.fill", colorHex: 0xD32F2F)
        } : []
        map.setFavorites((settings.favoritesOnMap ? FavoritesStore.list() : []) + MarkerStore.list().map(\.asMapPin) + notes)
    }

    // MARK: - OpenStreetMap

    func openOsm() { requestedSheet = .some(.osm) }

    /** Karte steht still → offene Hinweise im Ausschnitt laden (ab Stadtteil-Zoom, gedrosselt). */
    private func regionIdle(_ s: Double, _ w: Double, _ n: Double, _ e: Double, zoom: Double) {
        notesTask?.cancel()
        guard settings.osmNotesOnMap, !navigationActive, zoom >= 12 else { return }
        if let last = lastNotesBounds, s >= last.s, w >= last.w, n <= last.n, e <= last.e { return }
        let task = DispatchWorkItem { [weak self] in self?.loadNotes(s, w, n, e) }
        notesTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: task)
    }

    private func loadNotes(_ s: Double, _ w: Double, _ n: Double, _ e: Double) {
        // Etwas größer laden, damit kleines Verschieben keine neue Abfrage auslöst.
        let dLat = (n - s) * 0.3, dLon = (e - w) * 0.3
        let bounds = (s: s - dLat, w: w - dLon, n: n + dLat, e: e + dLon)
        OsmApi.notes(south: bounds.s, west: bounds.w, north: bounds.n, east: bounds.e) { [weak self] notes in
            guard let self, let notes else { return }
            self.lastNotesBounds = bounds
            self.osmNotes = notes
            self.refreshFavoriteMarkers()
        }
    }

    /** Nach Einstellungs- oder Serverwechsel neu laden. */
    func reloadOsmNotes() {
        lastNotesBounds = nil
        osmNotes = []
        refreshFavoriteMarkers()
    }

    func noteUpdated(_ note: OsmNote) {
        if let index = osmNotes.firstIndex(where: { $0.id == note.id }) { osmNotes[index] = note }
    }

    /** „Kartenfehler melden“: offene Blätter schließen, Pin in die Kartenmitte. */
    func startNotePicking() {
        if blockedInDemo() { return }
        requestedSheet = .some(nil)
        if showSearchResults || searchFocused { dismissSearch() }
        followEnabled = false
        notePicking = true
    }

    func sendNote(text: String, completion: @escaping (Bool) -> Void) {
        guard let point = map.centerPoint else { return completion(false) }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n#LumoGo"
        OsmApi.createNote(at: point, text: body) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let note):
                self.notePicking = false
                self.osmNotes.append(note)
                self.refreshFavoriteMarkers()
                self.showToast(L("Danke! Hinweis #%lld ist gemeldet.", note.id))
                completion(true)
            case .failure(let error):
                self.alertMessage = error.localizedDescription
                completion(false)
            }
        }
    }

    /** Tempolimit-Schild angetippt: im Stand gleich korrigieren, während der Fahrt nur merken. */
    func speedSignTapped() {
        if blockedInDemo() { return }
        guard let segment = currentSpeedSegment, let wayId = segment.wayId else {
            showToast(L("Für diese Stelle ist kein OSM-Weg bekannt."))
            return
        }
        let position = currentPosition ?? segment.a
        let fix = SpeedFixCandidate(id: UUID().uuidString, wayId: wayId, name: segment.wayName ?? "", forward: segment.forward,
                                    shown: segment.limit.map(OsmApi.maxspeedValue) ?? "", lat: position.latitude, lon: position.longitude,
                                    date: Date())
        SpeedFixStore.add(fix)
        if (speedKmh ?? 0) > 8 {
            showToast(L("Gemerkt – nach der Fahrt unter „OpenStreetMap“ korrigieren."))
        } else {
            speedFixEditor = fix
        }
    }

    // MARK: - Eigene Markierungen

    /** Markierung setzen — Standard: am aktuellen Standort (z.B. „Blitzer hier“ während der Fahrt). */
    @discardableResult
    func addMarker(_ kind: MarkerKind, note: String = "", at point: LatLon? = nil) -> Bool {
        if point == nil, blockedInDemo() { return false }
        guard let point = point ?? currentPosition else {
            showToast(String(localized: "Standort noch nicht verfügbar."))
            return false
        }
        MarkerStore.add(MapMarker(id: UUID().uuidString, kind: kind, note: note, lat: point.latitude, lon: point.longitude, createdAt: Date()))
        refreshFavoriteMarkers()
        if let route = lastRoute, navigationActive { updateMarkerHazards(route) }
        showToast(String(localized: "\(kind.label) markiert."))
        return true
    }

    func removeMarker(id: String) {
        MarkerStore.remove(id: id)
        refreshFavoriteMarkers()
        if let route = lastRoute, navigationActive { updateMarkerHazards(route) }
    }

    func showMarker(_ marker: MapMarker) {
        followEnabled = false
        map.ease(center: marker.point, zoom: 16, duration: 0.8)
    }

    /** Tipp auf einen Favoriten-Pin: Ort-Blatt wie bei POIs (Route, Infos aus OSM, falls vorhanden). */
    private func onFavoriteTap(_ id: String) {
        if id.hasPrefix(OsmNote.pinPrefix) {
            let noteId = Int64(id.dropFirst(OsmNote.pinPrefix.count))
            if !notePicking, !pickingFavoriteLocation { selectedNote = osmNotes.first { $0.id == noteId } }
            return
        }
        if id.hasPrefix(MapMarker.pinPrefix) {
            let markerId = String(id.dropFirst(MapMarker.pinPrefix.count))
            if !pickingFavoriteLocation { selectedMarker = MarkerStore.list().first { $0.id == markerId } }
            return
        }
        guard !navigationActive, !pickingFavoriteLocation, let favorite = FavoritesStore.list().first(where: { $0.id == id }) else { return }
        if showSearchResults || searchFocused { dismissSearch() }
        poiSelection = PoiSelection(name: favorite.name, point: favorite.point)
        loadPoiDetails()
    }

    // MARK: - Auf der Route suchen

    /** „Auf der Route suchen“ öffnen (aus Routen-Panel und Navi-Leiste). */
    func openAlongRoute() {
        guard lastRoute != nil else { return }
        requestedSheet = .some(.alongRoute)
    }

    func openWeather() { requestedSheet = .some(.weather) }

    func openTraffic() { requestedSheet = .some(.traffic) }

    func openWeatherWarnings() { requestedSheet = .some(.warnings) }

    /** Für das Wetter-Blatt: Strecke, die noch vor einem liegt, + Fahrzeit dafür; nil = keine Route. */
    func weatherRoute() -> (line: [LatLon], duration: Double)? {
        if navigationActive, let tracker, let position = lastDisplayPosition {
            let remaining = tracker.remainingDistance(position)
            return (tracker.geometryAround(position, behindMeters: 0, aheadMeters: remaining + 50), tracker.remainingDuration(position))
        }
        guard let route = lastRoute else { return nil }
        return (route.geometry, route.duration)
    }

    /** Strecke, die noch vor einem liegt (Navigation: ab Position, sonst ab Routenstart), höchstens [meters]. */
    func routeAhead(meters: Double) -> [LatLon] {
        if navigationActive, let tracker, let position = lastDisplayPosition {
            return tracker.geometryAround(position, behindMeters: 0, aheadMeters: meters)
        }
        guard let route = lastRoute, let start = route.geometry.first else { return [] }
        return RouteProgressTracker(route: route).geometryAround(start, behindMeters: 0, aheadMeters: meters)
    }

    func searchAlongRoute(_ category: AlongRouteCategory) async throws -> [AlongRoutePlace] {
        let line = routeAhead(meters: Double(settings.alongRouteKm) * 1000)
        guard line.count >= 2 else { return [] }
        let key = settings.tankerkoenigKey.trimmingCharacters(in: .whitespaces)
        return try await AlongRouteSearch.search(category, ahead: line, corridorMeters: Double(settings.alongRouteCorridor),
                                                 fuel: key.isEmpty ? nil : (key, settings.fuelType))
    }

    /** Ort von „Auf der Route“ als nächsten Halt in der passenden Etappe einfügen und neu berechnen. */
    func addStopOnRoute(_ place: AlongRoutePlace) {
        let stop = Waypoint(point: place.point, label: place.name)
        if activeTour != nil {
            tourStop = stop
            refreshDestinationMarkers()
            if navigationActive, let raw = lastLocation.map({ LatLon($0.coordinate) }) {
                reroute(from: raw, legIndex: 0, announce: false)
                say(String(localized: "Zwischenstopp \(place.name) hinzugefügt."), interrupt: true)
            } else {
                calculateRoute()
            }
        } else if navigationActive, let tracker, let position = lastDisplayPosition,
                  let raw = lastLocation.map({ LatLon($0.coordinate) }) {
            // In die Etappe einfügen, in der der Ort liegt (könnte hinter dem nächsten Ziel sein).
            let leg = tracker.legIndex(aheadMeters: place.alongMeters, from: position)
            waypoints.insert(stop, at: min(waypointOffset + leg, waypoints.count - 1))
            refreshDestinationMarkers()
            reroute(from: raw, legIndex: tracker.currentLegIndex(), announce: false)
            say(String(localized: "Zwischenstopp \(place.name) hinzugefügt."), interrupt: true)
        } else {
            let leg = lastRoute.flatMap { route in route.geometry.first.map { RouteProgressTracker(route: route).legIndex(aheadMeters: place.alongMeters, from: $0) } } ?? 0
            var updated = waypoints
            updated.insert(stop, at: min(leg, max(updated.count - 1, 0)))
            waypoints = updated
            waypointsChanged()
            calculateRoute()
        }
        showToast(String(localized: "„\(place.name)“ als Zwischenstopp eingefügt."))
    }

    // MARK: - GPX-Touren & gespeicherte Routen

    /** Tour laden: Spur auf die Karte, Route zum Tourstart und durch die Tour berechnen. */
    func startTour(_ tour: Tour) {
        if navigationActive { stopNavigation() }
        clearSearch()
        activeTour = tour
        tourProgress = 0
        tourStop = nil
        waypoints = [Waypoint(point: tour.vias.last ?? tour.track.last!, label: tour.name)]
        refreshDestinationMarkers()
        map.setTourTrack(settings.showTourTrack ? tour.track : [])
        resetRoute()
        followEnabled = false
        calculateRoute()
    }

    private func endTour() {
        activeTour = nil
        tourStop = nil
        tourProgress = 0
        map.setTourTrack([])
    }

    /** GPX-Datei einlesen, als gespeicherte Tour ablegen und sofort laden. */
    func importGPX(_ data: Data, fileName: String) -> Bool {
        let fallback = (fileName as NSString).deletingPathExtension
        guard let tour = GPXReader.read(data, fallbackName: fallback.isEmpty ? "GPX-Tour" : fallback) else { return false }
        TourStore.save(tour)
        SavedRoutesStore.add(SavedRoute(id: UUID().uuidString, name: tour.name, stops: [], profile: settings.routingProfile.rawValue,
                                        tourId: tour.id, createdAt: Date()))
        startTour(tour)
        showToast(String(localized: "Tour „\(tour.name)“ (\(FormatUtils.formatDistance(tour.lengthMeters))) geladen."))
        return true
    }

    /** Aktuelle Ziele (oder die laufende Tour) unter [name] speichern. */
    func saveCurrentRoute(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let tour = activeTour {
            var renamed = tour
            renamed.name = trimmed.isEmpty ? tour.name : trimmed
            TourStore.save(renamed)
            SavedRoutesStore.add(SavedRoute(id: UUID().uuidString, name: renamed.name, stops: [],
                                            profile: settings.routingProfile.rawValue, tourId: renamed.id, createdAt: Date()))
        } else {
            guard !waypoints.isEmpty else { return }
            let stops = waypoints.map { SavedStop(label: $0.label, lat: $0.point.latitude, lon: $0.point.longitude) }
            SavedRoutesStore.add(SavedRoute(id: UUID().uuidString, name: trimmed.isEmpty ? (waypoints.last?.label ?? String(localized: "Route")) : trimmed,
                                            stops: stops, profile: settings.routingProfile.rawValue, tourId: nil, createdAt: Date()))
        }
        showToast(String(localized: "Route gespeichert."))
    }

    /** Gespeicherte Route/Tour laden und berechnen. */
    func loadSavedRoute(_ saved: SavedRoute) {
        if let profile = RoutingProfile(rawValue: saved.profile) { settings.routingProfile = profile }
        if let tourId = saved.tourId {
            guard let tour = TourStore.load(id: tourId) else {
                showToast(String(localized: "Die Tour-Datei fehlt."))
                return
            }
            startTour(tour)
            return
        }
        if navigationActive { stopNavigation() }
        clearSearch()
        waypoints = saved.stops.map { Waypoint(point: $0.point, label: $0.label) }
        waypointsChanged()
        followEnabled = false
        calculateRoute()
    }

    // MARK: - Widget, Live-Aktivität, Siri

    /** `lumogo://…` aus Widget oder Live-Aktivität. */
    func handle(_ url: URL) {
        guard let link = DeepLink(url: url) else { return }
        handle(link)
    }

    func handle(_ link: DeepLink) {
        switch link {
        case .home:
            guard let home = FavoritesStore.home() else {
                showToast(String(localized: "Noch kein Zuhause gespeichert — in den Favoriten festlegen."))
                requestedSheet = .some(.favorites)
                return
            }
            navigateNow(to: home)
        case .favorite(let id):
            guard let favorite = FavoritesStore.list().first(where: { $0.id == id }) else {
                showToast(String(localized: "Diesen Favoriten gibt es nicht mehr."))
                return
            }
            navigateNow(to: favorite)
        case .favorites:
            requestedSheet = .some(.favorites)
        case .search:
            if navigationActive { return }
            requestedSheet = .some(nil)
            searchFocused = true
        case .nearbyFuel:
            if navigationActive { return }
            searchNearby(.fuel)
        case .shared:
            checkSharedInbox()
        case .car:
            if parkedCar == nil {
                showToast(String(localized: "Kein Parkplatz gemerkt"))
            } else {
                requestedSheet = .some(.parking)
            }
        case .walkToCar:
            if parkedCar == nil { showToast(String(localized: "Kein Parkplatz gemerkt")) } else { walkToCar() }
        case .open:
            break
        }
    }

    /** Ziel ersetzen, Route berechnen und sofort losnavigieren (Widget „Nach Hause“, Siri). */
    func navigateNow(to favorite: Favorite) {
        if navigationActive { stopNavigation() }
        requestedSheet = .some(nil)
        clearSearch()
        waypoints = []
        addDestination(favorite.point, label: favorite.name)
        if currentPosition == nil {
            pendingAutoNavigation = true
            showToast(String(localized: "Warte auf den Standort …"))
        } else {
            calculateRoute(startNavigationAfter: true)
        }
    }

    func navigateToFavorite(_ favorite: Favorite) {
        selectSearchResult(SearchResult(displayName: favorite.name, lat: favorite.point.latitude, lon: favorite.point.longitude, boundingBox: nil))
    }

    /** Für Siri „Wann komme ich an?“; nil = keine Navigation. */
    func navigationStatusSentence() -> String? {
        guard navigationActive, let tracker, let position = lastDisplayPosition else { return nil }
        let distance = FormatUtils.formatDistance(tracker.remainingDistance(position))
        let duration = FormatUtils.formatDuration(tracker.remainingDuration(position) + trafficDelaySeconds(position, tracker))
        let destination = waypoints.last.map { $0.label.components(separatedBy: ",").first ?? $0.label } ?? String(localized: "Ziel")
        return String(localized: "Ankunft in \(destination) um \(hud.etaText) – noch \(distance), etwa \(duration).")
    }

    /** Für Siri „Wie geht es weiter?“; nil = keine Navigation. */
    func nextInstructionSentence() -> String? {
        guard navigationActive, let tracker, let position = lastDisplayPosition else { return nil }
        let next = tracker.displayedManeuver(position)
        return String(localized: "In \(FormatUtils.formatDistance(next.distance)): \(next.step.instruction)")
    }

    /** Für Siri „Navigation beenden“; false = lief keine. */
    @discardableResult
    func stopNavigationBySiri() -> Bool {
        guard navigationActive else { return false }
        stopNavigation(userEnded: true)
        return true
    }

    // MARK: - Falschfahrer-Warnung

    private func updateWrongWay(_ loc: CLLocation, _ raw: LatLon) {
        guard settings.wrongWayWarning, settings.routingProfile == .car, profileBeforeWalk == nil else {
            if wrongWay { wrongWay = false }
            return
        }
        if wrongWay, Date().timeIntervalSince(wrongWayLastHit) > 6 { wrongWay = false }
        guard loc.speed > 4, BearingFilter.isReliable(loc) else { return }
        loadOneWaysIfNeeded(raw)
        let result = wrongWayDetector.update(position: raw, course: loc.course, speedMps: loc.speed, accuracy: loc.horizontalAccuracy,
                                             oneWays: oneWays, others: twoWays)
        guard result.wrong else { return }
        wrongWayLastHit = Date()
        wrongWay = true
        guard Date().timeIntervalSince(wrongWayAnnouncedAt) > 12 else { return }
        wrongWayAnnouncedAt = Date()
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        say(result.motorway ? String(localized: "Achtung! Du fährst in die falsche Richtung. Fahr sofort an den Rand, schalte den Warnblinker ein und ruf die 112.")
            : String(localized: "Achtung! Du fährst entgegen der Einbahnstraße."), interrupt: true, force: true)
    }

    /** Straßen der Umgebung aus OpenStreetMap; neu nach 600 m (Autobahnen reichen weiter voraus). */
    private func loadOneWaysIfNeeded(_ raw: LatLon) {
        if let center = wayCenter, GeoUtils.distanceMeters(center, raw) < 600 { return }
        guard wayTask == nil, Date().timeIntervalSince(wayQueriedAt) > 15, NetworkPolicy.allowsAppRequests else { return }
        wayQueriedAt = Date()
        wayTask = Task { [weak self] in
            let result = try? await OneWayClient.fetch(around: raw)
            guard let self else { return }
            self.wayTask = nil
            guard let result else { return }
            self.oneWays = result.oneWays
            self.twoWays = result.others
            self.wayCenter = raw
        }
    }

    // MARK: - Parken am Ziel

    /** Auf der letzten Etappe ≈ 1,5 km vor dem Ziel einmal Parkplätze in Laufweite suchen. */
    private func updateDestinationParking(_ position: LatLon, _ tracker: RouteProgressTracker) {
        guard settings.destinationParking, !parkingAsked, walkTarget == nil, activeTour == nil, profileBeforeWalk == nil,
              settings.routingProfile == .car, let destination = waypoints.last,
              waypointOffset + tracker.currentLegIndex() >= waypoints.count - 1, (lastRoute?.distance ?? 0) > 2500 else { return }
        let remaining = tracker.remainingDistance(position)
        guard remaining < 1500, remaining > 200 else { return }
        parkingAsked = true
        // Zu Hause weiß man, wo man parkt.
        if let home = FavoritesStore.home(), GeoUtils.distanceMeters(home.point, destination.point) < 150 { return }
        Task { [weak self] in
            guard let spots = try? await DestinationParkingClient.fetch(near: destination.point), let first = spots.first,
                  first.walkMeters > 60, let self, self.navigationActive, self.walkTarget == nil,
                  self.waypoints.last?.id == destination.id else { return }
            self.parkingOffer = ParkingOffer(spots: spots, destination: destination)
            self.say(String(localized: "Parkplätze am Ziel gefunden."))
        }
    }

    func declineParkingOffer() { parkingOffer = nil }

    func acceptParkingOffer(_ spot: ParkingSpot) {
        guard let offer = parkingOffer, navigationActive, let tracker, !waypoints.isEmpty, let loc = lastLocation else { return }
        parkingOffer = nil
        walkTarget = offer.destination
        waypoints[waypoints.count - 1] = Waypoint(point: spot.point, label: spot.name)
        refreshDestinationMarkers()
        reroute(from: LatLon(loc.coordinate), legIndex: tracker.currentLegIndex(), announce: false)
    }

    private func walkToDestination(_ target: Waypoint) {
        clearSearch()
        waypoints = []
        addDestination(target.point, label: target.label)
        profileBeforeWalk = settings.routingProfile
        walkingToDestination = true
        settings.routingProfile = .foot
        calculateRoute(startNavigationAfter: true)
    }

    // MARK: - Listen

    /** Route durch alle Orte einer Liste (Reihenfolge der Liste, „Reihenfolge optimieren“ steht im Panel). */
    func loadPlaceList(_ list: PlaceList) {
        guard !list.places.isEmpty else { return }
        if navigationActive { stopNavigation() }
        clearSearch()
        waypoints = list.places.map { Waypoint(point: $0.point, label: $0.label) }
        waypointsChanged()
        followEnabled = false
        calculateRoute()
    }

    func showPlace(_ place: SavedStop) {
        followEnabled = false
        map.ease(center: place.point, zoom: 15)
    }

    // MARK: - Regenradar

    /** Einstellung geändert/App-Start: laden und auffrischen bzw. ausblenden. */
    func rainRadarSettingChanged() {
        rainTimer?.invalidate()
        rainTimer = nil
        rainFailureShown = false
        rainOutsideShown = false
        guard settings.rainRadar else {
            rainTask?.cancel()
            rainTask = nil
            rainRadarLoading = false
            clearRainRadar()
            return
        }
        reloadRainRadar()
        // Kurzer Takt, geladen wird nur bei neuem 5-Minuten-Bild oder wenn man weit genug gefahren ist.
        rainTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.loadRainRadar() }
        }
    }

    /** Umkreis/Deutschland geändert — erst laden, wenn der Regler 1 s ruht. */
    func rainRadarAreaChanged() {
        guard settings.rainRadar else { return }
        rainAreaTask?.cancel()
        rainAreaTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.reloadRainRadar()
        }
    }

    private func reloadRainRadar() {
        rainTask?.cancel()
        rainTask = nil
        rainRadarLoading = false
        rainAttemptAt = .distantPast
        loadRainRadar()
    }

    private func clearRainRadar() {
        rainRadarArea = nil
        if rainRadarTime != nil { rainRadarTime = nil }
        map.setRainRadar(nil)
    }

    private func loadRainRadar() {
        guard settings.rainRadar, rainTask == nil, UIApplication.shared.applicationState != .background,
              Date().timeIntervalSince(rainAttemptAt) > 45 else { return }
        let area: RainRadarClient.Area
        if settings.rainRadarGermany {
            area = .germany
        } else {
            guard let here = currentPosition else { return } // kommt mit dem ersten Standort
            guard RainRadarClient.covers(here) else {
                if !rainOutsideShown { showToast(String(localized: "Das Regenradar gibt es nur für Deutschland.")) }
                rainOutsideShown = true
                if rainRadarTime != nil { clearRainRadar() }
                return
            }
            area = .around(here, radiusKm: settings.rainRadarRadius)
        }
        let time = RainRadarClient.frameTime()
        guard rainRadarTime != time || (rainRadarArea.map { area.needsReload(from: $0) } ?? true) else { return }
        rainAttemptAt = Date()
        rainRadarLoading = true
        rainTask = Task { [weak self] in
            let image = try? await RainRadarClient.image(at: time, area: area)
            guard let self, !Task.isCancelled else { return }
            self.rainTask = nil
            self.rainRadarLoading = false
            if let image {
                self.rainRadarTime = time
                self.rainRadarArea = area
                self.rainFailureShown = false
                self.map.setRainRadar((image: image, bounds: area.bounds))
            } else if self.rainRadarTime.map({ Date().timeIntervalSince($0) > 20 * 60 }) ?? true {
                // Altes Radarbild wäre irreführend.
                if !self.rainFailureShown { self.showToast(String(localized: "Regenradar gerade nicht erreichbar.")) }
                self.rainFailureShown = true
                self.clearRainRadar()
            }
        }
    }

    // MARK: - Parken

    private func refreshParkedCarMarker() {
        map.setParkedCar(settings.parkingMemory ? parkedCar?.point : nil)
    }

    /** Einstellung „Parkplatz merken“ geändert. */
    func parkingSettingChanged() { refreshParkedCarMarker() }

    /** Parkplatz hier merken (bei Ankunft automatisch, sonst über das Auto-Blatt). */
    func rememberParking(at point: LatLon, announce: Bool = false) {
        ParkingStore.cancelReminder()
        var car = ParkedCar(lat: point.latitude, lon: point.longitude, date: Date())
        ParkingStore.save(car)
        parkedCar = car
        refreshParkedCarMarker()
        if announce { showToast(String(localized: "Parkplatz gemerkt – das Auto-Symbol zeigt, wo es steht.")) }
        Task {
            guard let address = try? await NominatimClient.reverse(point), parkedCar?.date == car.date else { return }
            car.address = address
            car.note = parkedCar?.note
            car.reminder = parkedCar?.reminder
            car.expires = parkedCar?.expires
            car.disc = parkedCar?.disc
            parkedCar = car
            ParkingStore.save(car)
        }
    }

    func rememberParkingHere() {
        if blockedInDemo() { return }
        guard let pos = currentPosition else {
            showToast(String(localized: "Standort noch nicht verfügbar."))
            return
        }
        rememberParking(at: pos)
        showToast(String(localized: "Parkplatz hier gemerkt."))
    }

    func forgetParking() {
        ParkingStore.clear()
        parkedCar = nil
        refreshParkedCarMarker()
    }

    func setParkingNote(_ note: String) {
        guard var car = parkedCar else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        car.note = trimmed.isEmpty ? nil : trimmed
        parkedCar = car
        ParkingStore.save(car)
    }

    /** Parkuhr bis [expires] stellen, nil = aus; [disc] = Einstellung der Parkscheibe (nil = Parkschein). */
    func setParkingTimer(expires: Date?, disc: Date? = nil) {
        guard var car = parkedCar else { return }
        ParkingStore.cancelReminder()
        car.expires = expires
        car.disc = expires == nil ? nil : disc
        car.reminder = expires.map { ParkingTimer.leaveTime(expires: $0, walkMinutes: walkMinutesToCar) }
        parkedCar = car
        ParkingStore.save(car)
        scheduleParkingTimer()
    }

    /** Fußweg zum Auto in Minuten; nil = nicht einrechnen (Schalter aus, Standort unbekannt, am Auto, zu weit). */
    var walkMinutesToCar: Int? {
        guard settings.parkingTimerWalk, demoDrive == nil, let car = parkedCar, let position = currentPosition else { return nil }
        return ParkingTimer.walkMinutes(meters: GeoUtils.distanceMeters(position, car.point))
    }

    private func scheduleParkingTimer() {
        guard let car = parkedCar, let expires = car.expires, let leave = car.reminder else { return }
        let walk = walkMinutesToCar
        Task {
            let allowed = await ParkingStore.scheduleTimer(expires: expires, leave: leave, walkMinutes: walk, address: car.address)
            parkingTimerScheduled(allowed)
        }
    }

    private func parkingTimerScheduled(_ allowed: Bool) {
        // In der Zwischenzeit ausgeschaltet oder weggefahren.
        guard parkedCar?.expires != nil else { return ParkingStore.cancelReminder() }
        // Die Parkuhr läuft trotzdem weiter, nur ohne Mitteilung.
        if !allowed { showToast(String(localized: "Mitteilungen sind für LumoGo aus — in den iPhone-Einstellungen erlauben.")) }
    }

    /** Neuer Standort: Ist der Fußweg länger oder kürzer geworden, rückt die Losgehzeit mit — bis sie erreicht ist. */
    private func updateParkingTimer() {
        guard var car = parkedCar, let expires = car.expires, let reminder = car.reminder, reminder > Date(), expires > Date(),
              Date().timeIntervalSince(parkingTimerUpdatedAt) > 30 else { return }
        parkingTimerUpdatedAt = Date()
        let leave = max(ParkingTimer.leaveTime(expires: expires, walkMinutes: walkMinutesToCar), Date())
        guard abs(leave.timeIntervalSince(reminder)) >= 120 else { return }
        car.reminder = leave
        parkedCar = car
        ParkingStore.save(car)
        scheduleParkingTimer()
    }

    func showParkedCar() {
        guard let car = parkedCar else { return }
        requestedSheet = .some(nil)
        followEnabled = false
        map.ease(center: car.point, zoom: 17, duration: 0.8)
    }

    /** Zu Fuß zum Auto: Profil vorübergehend „Fuß“, nach Ankunft/Beenden wieder wie vorher. */
    func walkToCar() {
        guard let car = parkedCar else { return }
        if navigationActive { stopNavigation() }
        requestedSheet = .some(nil)
        clearSearch()
        waypoints = []
        addDestination(car.point, label: car.address.map { String(localized: "Mein Auto, \($0)") } ?? String(localized: "Mein Auto"))
        if settings.routingProfile != .foot {
            profileBeforeWalk = settings.routingProfile
            settings.routingProfile = .foot
        }
        if currentPosition == nil {
            pendingAutoNavigation = true
            showToast(String(localized: "Warte auf den Standort …"))
        } else {
            calculateRoute(startNavigationAfter: true)
        }
    }

    private func restoreWalkProfile() {
        guard let previous = profileBeforeWalk else { return }
        profileBeforeWalk = nil
        walkingToDestination = false
        settings.routingProfile = previous
    }

    // MARK: - Aus anderen Apps geteilte Orte

    /** Beim Öffnen/Zurückkehren: hat die Teilen-Erweiterung einen Ort abgelegt? */
    func checkSharedInbox() {
        guard let place = SharedPlaceInbox.take() else { return }
        guard settings.sharedPlaces else { return }
        if navigationActive {
            pendingSharedPlace = place
            showToast(String(localized: "„\(place.displayName)“ wird nach der Navigation übernommen."))
            return
        }
        applySharedPlace(place)
    }

    private func applySharedPlace(_ place: SharedPlace) {
        requestedSheet = .some(nil)
        if let point = place.point {
            if navigationActive { stopNavigation() }
            clearSearch()
            waypoints = []
            addDestination(point, label: place.name ?? Self.defaultLabel(point))
            map.ease(center: point, zoom: 15)
            if settings.sharedPlaceRoute { calculateRoute() }
        } else if let query = place.query {
            // Nur Name/Adresse: in der Suche zeigen, der Nutzer wählt den Treffer.
            searchText = query
            searchFocused = true
            submitSearch()
        }
    }

    // MARK: - Probefahrt

    /**
     * Route ohne Fahren abspielen: [DemoDriver] liefert die Positionen, alles andere (Ansagen, Spuren, Kamera,
     * Schilder) läuft wie in der echten Navigation. Echte GPS-Positionen werden solange nur gemerkt. Nichts davon
     * landet im Fahrtenbuch, beim Parkplatz, bei „Zurück zum Start“ oder in den gewohnten Strecken.
     */
    func startDemoDrive() {
        guard settings.demoDrive, !navigationActive, let route = lastRoute, let real = lastLocation else {
            if lastRoute == nil { showToast(L("Bitte zuerst eine Route berechnen.")) }
            return
        }
        guard (speedKmh ?? 0) < 10 else {
            showToast(L("Die Probefahrt geht nur im Stand."))
            return
        }
        demoRealLocation = real
        demoSaved = (tourProgress, tourStop, waypointOffset, route.id)
        demoDrive = DemoDrive()
        startNavigation()
        guard navigationActive, let tracker = tracker else {
            demoDrive = nil
            return
        }
        demoDriver = DemoDriver(tracker: tracker)
        scheduleDemoTimer()
        showToast(L("Probefahrt gestartet. Nichts davon wird gespeichert."))
    }

    func toggleDemoPause() {
        demoDrive?.paused.toggle()
        scheduleDemoTimer()
    }

    /** 1× → 2× → 4× → 1× */
    func cycleDemoSpeed() {
        guard let demo = demoDrive else { return }
        demoDrive?.factor = demo.factor >= 4 ? 1 : demo.factor * 2
        scheduleDemoTimer()
    }

    /** Kurz vor die nächste Abbiegung springen. */
    func skipDemoToNextManeuver() {
        guard let driver = demoDriver else { return }
        guard driver.skipToNextManeuver() else {
            showToast(L("Danach kommt nur noch das Ziel."))
            return
        }
        announcer.reset()
        demoTick()
    }

    /** Eine Sekunde Fahrt je Takt; schneller = kürzerer Takt, so bleiben die Abstände der Positionen echt. */
    private func scheduleDemoTimer() {
        demoTimer?.invalidate()
        demoTimer = nil
        guard let demo = demoDrive, !demo.paused else { return }
        demoTimer = Timer.scheduledTimer(withTimeInterval: 1 / Double(demo.factor), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.demoTick() }
        }
    }

    private func demoTick() {
        guard demoDrive != nil, navigationActive, let driver = demoDriver else { return }
        let limit = speedLimit?.kmhValue.map { Double($0) / 3.6 }
        guard let position = driver.advance(seconds: 1, limit: limit) else { return }
        onLocationUpdate(CLLocation(coordinate: position.point.coordinate, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: -1,
                                    course: position.bearing, speed: position.speed, timestamp: Date()), synthetic: true)
    }

    /** Echte Position während der Probefahrt: nur merken; wer wirklich losfährt, bekommt die Karte zurück. */
    private func demoRealFix(_ loc: CLLocation) {
        demoRealLocation = loc
        if loc.speed > 7, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 30 {
            showToast(L("Du fährst los, die Probefahrt ist beendet."))
            stopNavigation()
        }
    }

    /** Alles wie vor der Probefahrt; [recalculate] = Route neu, falls unterwegs umgeplant wurde. */
    private func finishDemoDrive(recalculate: Bool) {
        guard demoDrive != nil else { return }
        demoTimer?.invalidate()
        demoTimer = nil
        demoDriver = nil
        demoDrive = nil
        journey.endDemo()
        var changed = false
        if let saved = demoSaved {
            tourProgress = saved.tourProgress
            tourStop = saved.tourStop
            waypointOffset = saved.waypointOffset
            changed = lastRoute?.id != saved.routeId
        }
        demoSaved = nil
        refreshDestinationMarkers()
        if let real = demoRealLocation { onLocationUpdate(real, synthetic: true) }
        demoRealLocation = nil
        if recalculate, changed, !waypoints.isEmpty { calculateRoute() }
    }

    /** Aktionen, die in der Probefahrt falsche Orte speichern oder teilen würden. */
    private func blockedInDemo() -> Bool {
        guard demoDrive != nil else { return false }
        showToast(L("In der Probefahrt nicht möglich."))
        return true
    }

    // MARK: - Rettungsgasse

    /** Land der aktuellen Position („DE“), nil = noch unbekannt. */
    private var currentCountry: String? { journey.regionId.map { Region(id: $0).country } }

    private func updateRescueLane(_ current: LatLon, _ tracker: RouteProgressTracker, speedMps: Double) {
        guard settings.rescueLane, settings.routingProfile == .car else {
            if rescueLane { rescueLane = false }
            return
        }
        var jams: [(id: String, distance: Double)] = []
        if let traffic = routeTraffic, traffic.routeId == lastRoute?.id {
            let traveled = tracker.traveled(current)
            jams = traffic.onRoute
                .filter { [.jam, .slow, .accident].contains($0.event.kind) && $0.alongEnd > traveled }
                .map { (id: $0.id, distance: $0.along - traveled) }
        }
        let motorway = speedLimits.peekSegment(at: current)?.motorway
        guard rescueDetector.update(kmh: speedMps * 3.6, motorway: motorway, jams: jams, country: currentCountry,
                                    slowTraffic: settings.rescueLaneSlow) != nil else { return }
        rescueLane = true
        rescueLaneNumber += 1
        let number = rescueLaneNumber
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self = self, self.rescueLaneNumber == number else { return }
            self.rescueLane = false
        }
        if settings.rescueLaneVoice {
            say(L("Bitte Rettungsgasse bilden. Linke Spur nach links, alle anderen nach rechts."))
        }
    }

    func dismissRescueLane() { rescueLane = false }

    // MARK: - Unwetterwarnungen

    /**
     * Warnungen des DWD für die Route. Geladen wird immer ganz Deutschland, verglichen wird auf dem iPhone:
     * Der Dienst erfährt weder Route noch Standort. [force] = Einstellungen geändert.
     */
    private func loadWeatherWarnings(_ route: OsrmRoute, force: Bool = false) {
        weatherWarningTask?.cancel()
        guard settings.weatherWarnings,
              stride(from: 0, to: route.geometry.count, by: max(1, route.geometry.count / 50)).contains(where: { RainRadarClient.covers(route.geometry[$0]) }) else {
            weatherOnRoute = nil
            weatherAhead = nil
            return
        }
        if weatherOnRoute?.routeId != route.id { weatherOnRoute = nil }
        weatherCheckedAt = Date()
        let maxAge = navigationActive ? WeatherWarningClient.refresh * 2 : WeatherWarningClient.refresh
        if let cached = dwdWarnings, Date().timeIntervalSince(cached.loadedAt) < maxAge {
            matchWeatherWarnings(cached.list, route)
            return
        }
        weatherWarningTask = Task {
            guard let list = try? await WeatherWarningClient.load(), !Task.isCancelled else { return }
            dwdWarnings = (list, Date())
            guard let current = lastRoute, current.id == route.id else { return }
            matchWeatherWarnings(list, current)
        }
    }

    /** Welche Warnungen gelten zur Durchfahrtszeit? (im Hintergrund, lange Routen haben viele Punkte) */
    private func matchWeatherWarnings(_ list: [WeatherWarning], _ route: OsrmRoute) {
        let enabled = list.filter { warning in
            // Glätte, Schnee und Nebel stuft der DWD oft nur als „Wetterwarnung“ ein, zum Fahren zählen sie trotzdem.
            settings.weatherWarningEnabled(warning.kind)
                && (warning.level >= settings.weatherWarningLevel || warning.kind == .ice || warning.kind == .fog)
        }
        let line = route.geometry
        var start = 0.0, duration = route.duration
        if navigationActive, let tracker = tracker, let position = lastDisplayPosition {
            start = tracker.traveled(position)
            duration = tracker.remainingDuration(position)
        }
        let from = start, seconds = duration
        Task {
            let result = await Task.detached(priority: .utility) {
                WeatherWarningMatcher.match(enabled, line: line, duration: seconds, departure: Date(), startAlong: from)
            }.value
            guard lastRoute?.id == route.id, settings.weatherWarnings else { return }
            weatherOnRoute = RouteWeatherWarnings(routeId: route.id, items: result)
        }
    }

    func weatherWarningSettingsChanged() {
        guard let route = lastRoute else { return }
        loadWeatherWarnings(route)
    }

    /** Nächstes Warngebiet voraus: Hinweis ab 10 km, Ansage einmal je Art rund 2 Minuten vorher. */
    private func updateWeatherWarnings(_ current: LatLon, _ tracker: RouteProgressTracker, speedMps: Double) {
        guard settings.weatherWarnings, let route = lastRoute else {
            if weatherAhead != nil { weatherAhead = nil }
            return
        }
        // Alle 10 Minuten neu vergleichen: Warnungen ändern sich, und die Ankunftszeit auch.
        if Date().timeIntervalSince(weatherCheckedAt) > 600 { loadWeatherWarnings(route) }
        guard let warnings = weatherOnRoute, warnings.routeId == route.id else {
            if weatherAhead != nil { weatherAhead = nil }
            return
        }
        let traveled = tracker.traveled(current)
        let next = warnings.items
            .filter { !$0.onlyHighGround && $0.to > traveled && $0.from - traveled <= 10_000 && traveled - $0.from < 3000 }
            .max { ($0.warning.level, -$0.from) < ($1.warning.level, -$1.from) }
        guard let next = next else {
            if weatherAhead != nil { weatherAhead = nil }
            return
        }
        let distance = next.from - traveled
        let ahead = WeatherAhead(id: next.id, kind: next.warning.kind, level: next.warning.level, title: next.warning.title,
                                 distanceText: distance > 300 ? FormatUtils.formatDistance(distance) : nil)
        if weatherAhead != ahead { weatherAhead = ahead }
        guard settings.weatherWarningsVoice, distance <= max(3000, speedMps * 120) else { return }
        if let last = announcedWeather[next.warning.kind], last.level >= next.warning.level,
           Date().timeIntervalSince(last.date) < 45 * 60 { return }
        announcedWeather[next.warning.kind] = (next.warning.level, Date())
        say(distance > 300 ? L("Achtung, in %@ gilt eine Wetterwarnung: %@.", FormatUtils.formatDistance(distance), next.warning.title)
                           : L("Achtung, hier gilt eine Wetterwarnung: %@.", next.warning.title))
    }

    // MARK: - Kennzeichen-Spiel

    /** Vorlesen, woher das Kennzeichen kommt. */
    func speakPlate(_ text: String) {
        guard settings.plateVoice else { return }
        say(text, force: true, voice: settings.plateVoiceIdentifier)
    }

    /** Hörprobe der Stimme im Kennzeichen-Spiel. */
    func previewPlateVoice() {
        say("München, \(Region(id: "DE-BY").name)", interrupt: true, force: true, voice: settings.plateVoiceIdentifier)
    }
}

private extension SharedPlace {
    var point: LatLon? {
        guard let latitude, let longitude else { return nil }
        return LatLon(latitude, longitude)
    }
}
