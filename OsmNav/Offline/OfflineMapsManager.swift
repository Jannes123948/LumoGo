import Foundation
import MapLibre

/** Metadaten eines Offline-Kartenpakets — liegen als `context` direkt im MapLibre-Paket. */
struct OfflinePackContext: Codable {
    let id: String
    /** Anzeigename — lässt sich umbenennen (`OfflineMapsManager.rename`). */
    var name: String
    let boundingBox: BoundingBox
    let minZoom: Int
    let maxZoom: Int
    let createdAt: Date
    /** Nur bei „Route offline sichern“: Korridor-Abschnitte entlang der Route (Suchdaten/Straßennetz je
     *  Abschnitt statt für [boundingBox]). Optional — ältere Pakete bleiben lesbar. */
    var corridor: [BoundingBox]? = nil

    /** Gebiete, für die Suchdaten und Straßennetz geladen werden. */
    var dataAreas: [BoundingBox] { corridor ?? [boundingBox] }
}

/** Anzeige-Zustand eines Pakets für die Liste. */
struct OfflinePackInfo: Identifiable {
    let id: String
    let context: OfflinePackContext
    let completed: UInt64
    let expected: UInt64
    let bytes: UInt64
    let isComplete: Bool
    let isActive: Bool
    let placesCount: Int
    let hasRouting: Bool

    var fraction: Double { expected > 0 ? Double(completed) / Double(expected) : 0 }
}

/** Slippy-Map-Kachelmathematik für die Größenschätzung vor dem Download. */
enum TileMath {
    static func tileCount(_ bbox: BoundingBox, minZoom: Int, maxZoom: Int) -> Int {
        guard minZoom <= maxZoom else { return 0 }
        return (minZoom...maxZoom).reduce(0) { total, z in
            let n = pow(2.0, Double(z))
            func x(_ lon: Double) -> Int { Int(floor((lon + 180) / 360 * n)).clamped(0, Int(n) - 1) }
            func y(_ lat: Double) -> Int {
                let rad = min(max(lat, -85.0511), 85.0511) * .pi / 180
                return Int(floor((1 - log(tan(rad) + 1 / cos(rad)) / .pi) / 2 * n)).clamped(0, Int(n) - 1)
            }
            let xs = x(bbox.east) - x(bbox.west) + 1
            let ys = y(bbox.south) - y(bbox.north) + 1
            return total + max(xs, 0) * max(ys, 0)
        }
    }
}

private extension Int {
    func clamped(_ lo: Int, _ hi: Int) -> Int { Swift.min(Swift.max(self, lo), hi) }
}

/**
 * Offline-Kartenpakete über MapLibres `MLNOfflineStorage` (Port von `OfflineMapsActivity`/
 * `MapLibreOfflineDownloader`/`OfflineDownloadService`). Nach dem Kachel-Download werden die
 * Suchdaten (benannte Orte, Overpass) und das Straßennetz (Vektorkacheln bzw. Overpass) geholt,
 * damit Suche UND Routing auch offline funktionieren.
 *
 * Warteschlangen: Es lädt immer nur EIN Kartenpaket, und Suchdaten/Straßennetz werden nacheinander
 * gebaut (je Bau-Block bis ≈ 250 MB) — mehrere gleichzeitig ließen iOS die App auf dem iPhone 6
 * (1 GB) beenden. Weitere Pakete warten und starten automatisch (nach einem Neustart der App stehen
 * unterbrochene Pakete als „pausiert“ da — automatisches Fortsetzen beim Start fror die App ein).
 *
 * Hinweis iOS: MapLibre lädt nur weiter, solange die App aktiv ist (kein Foreground-Service wie
 * auf Android) — wird die App verlassen, pausiert der Download und läuft beim Zurückkehren weiter.
 */
@MainActor
final class OfflineMapsManager: ObservableObject {
    static let shared = OfflineMapsManager()

    @Published private(set) var packs: [OfflinePackInfo] = []
    @Published var lastMessage: String?
    /** Fortschritt des Straßennetz-Downloads je Paket (z.B. "3/9"), nil = läuft nicht. */
    @Published private(set) var routingProgress: [String: String] = [:]
    /** Anteil 0…1 der laufenden Straßennetz- bzw. Suchdaten-Downloads je Paket. */
    @Published private(set) var routingFraction: [String: Double] = [:]
    @Published private(set) var searchFraction: [String: Double] = [:]
    /** Pakete, deren Such-/Routing-Daten in der Warteschlange stehen (noch nicht begonnen). */
    @Published private(set) var waitingData: Set<String> = []

    /** Kartenpakete, die laden sollen (Reihenfolge = Warteschlange; das erste unfertige lädt). Nur für diese Sitzung. */
    private var wanted: [String] {
        didSet { UserDefaults.standard.set(wanted, forKey: Self.wantedKey) }
    }
    /** Pakete, deren Such-/Routing-Daten nach dem Kachel-Download noch fehlen (übersteht Neustarts). */
    private var pendingData: Set<String> {
        didSet { UserDefaults.standard.set(Array(pendingData), forKey: Self.pendingKey) }
    }
    private static let wantedKey = "offline_wanted_packs"
    private static let pendingKey = "offline_pending_data"

    /** Wartet das Paket auf seinen Start (ein anderes lädt gerade)? */
    func isQueued(_ id: String) -> Bool {
        wanted.contains(id) && packs.contains { $0.id == id && !$0.isActive && !$0.isComplete }
    }

    /**
     * Gesamtfortschritt aller laufenden Downloads (Kartenpakete, Suchdaten, Straßennetz) als
     * Mittelwert 0…1 — für die Prozentanzeige links neben der Suchleiste; nil = nichts lädt.
     */
    var activeDownloadFraction: Double? {
        var fractions = packs.filter { ($0.isActive || isQueued($0.id)) && !$0.isComplete }.map(\.fraction)
        fractions += Array(searchFraction.values) + Array(routingFraction.values)
        guard !fractions.isEmpty else { return nil }
        return min(max(fractions.reduce(0, +) / Double(fractions.count), 0), 1)
    }

    /** Was gerade lädt (Text unter der Prozentanzeige / Bedienungshilfe). */
    var activeDownloadLabel: String {
        if packs.contains(where: { $0.isActive && !$0.isComplete }) { return L("Karte") }
        if !searchFraction.isEmpty && routingFraction.isEmpty { return L("Suche") }
        return L("Routing")
    }

    /** Geschätzte Restzeit des Kachel-Downloads (Sekunden), nil = unbekannt. */
    func remainingSeconds(_ info: OfflinePackInfo) -> TimeInterval? {
        guard info.isActive, !info.isComplete, let rate = resourceRate[info.id], rate > 0.5,
              info.expected > info.completed else { return nil }
        return Double(info.expected - info.completed) / rate
    }

    /** Aktuelles Tempo (Bytes/s) des Kachel-Downloads, nil = unbekannt. */
    func bytesPerSecond(_ id: String) -> Double? { byteRate[id] }

    /** Ein ganzes Bundesland bei hohem Zoom überfordert den kostenlosen Kachelserver irgendwann
     *  ohne Fehlermeldung — der Watchdog bricht nach 120s ohne Fortschritt sauber ab. */
    private static let stallTimeout: TimeInterval = 120

    private var observers: [NSObjectProtocol] = []
    private var packsObservation: NSKeyValueObservation?
    private var lastProgressAt: [String: (UInt64, Date)] = [:]
    private var watchdog: Timer?
    private var fetchingPlaces: Set<String> = []
    private var fetchingRouting: Set<String> = []
    /** Pakete, die in dieser Sitzung unfertig gesehen wurden (werden sie fertig, folgen die Daten). */
    private var seenIncomplete: Set<String> = []
    /** Gelöschte Pakete: ein noch laufender Daten-Job speichert für sie nichts mehr. */
    private var deletedIds: Set<String> = []
    /** Tempo-Messung: letzte Stichprobe (Ressourcen, Bytes, Zeit) und geglättete Raten je Paket. */
    private var rateSample: [String: (UInt64, UInt64, Date)] = [:]
    private var resourceRate: [String: Double] = [:]
    private var byteRate: [String: Double] = [:]
    /** Zerlegte Paket-Kontexte (JSON) — früher bei jeder Fortschrittsmeldung neu dekodiert. */
    private var contextCache: [Data: OfflinePackContext] = [:]
    private var refreshScheduled = false
    private var lastRefresh = Date.distantPast
    private var lastDataUpdate: [String: Date] = [:]
    private var lastErrorAt = Date.distantPast

    private struct DataTask {
        let ctx: OfflinePackContext
        var search: Bool
        var routing: Bool
        var fresh: Bool
    }
    private var dataQueue: [DataTask] = []
    /** Such-/Routing-Daten erst eine Weile nach dem Start bauen (Karte und Bedienung zuerst). */
    private let launchedAt = Date()
    private static let dataStartDelay: TimeInterval = 20
    private var dataStartScheduled = false
    private var dirtyPacks: [ObjectIdentifier: MLNOfflinePack] = [:]
    private var progressScheduled = false
    private var dataJob: Task<Void, Never>?
    private var dataJobId: String?
    /** Zeitmessung des laufenden Straßennetz-Baus (nur aus Kacheln). */
    private var runningStats: (id: String, stats: BuildStats)?
    private static let statsKey = "offline_build_stats"

    /** Laden/Bauen-Zeiten des laufenden Baus für [id], nil = läuft nicht. */
    func buildStats(_ id: String) -> BuildStats.Snapshot? {
        guard let running = runningStats, running.id == id else { return nil }
        return running.stats.snapshot()
    }

    /** Laden/Bauen-Zeiten des letzten fertigen Baus (übersteht Neustarts). */
    func lastBuildStats(_ id: String) -> BuildStats.Snapshot? {
        let all = UserDefaults.standard.dictionary(forKey: Self.statsKey) as? [String: [Double]]
        return all?[id].flatMap { BuildStats.Snapshot($0) }
    }

    private func saveBuildStats(_ id: String, _ snapshot: BuildStats.Snapshot?) {
        var all = UserDefaults.standard.dictionary(forKey: Self.statsKey) as? [String: [Double]] ?? [:]
        all[id] = snapshot?.asArray
        UserDefaults.standard.set(all, forKey: Self.statsKey)
    }

    /** Zeilen für die Bau-Details eines Pakets (leer, wenn ausgeschaltet oder nichts gemessen). */
    func buildDetailLines(_ id: String) -> [String] {
        guard UserDefaults.standard.object(forKey: "offline_build_details") as? Bool ?? true else { return [] }
        if let s = buildStats(id) {
            var lines = [L("Laden %@ · Bauen %@ · gesamt %@", Self.clock(s.wait), Self.clock(s.build), Self.clock(s.total))]
            if s.fromDisk + s.fromNetwork > 0 {
                lines.append(L("%lld Kacheln vom iPhone, %lld aus dem Internet", s.fromDisk, s.fromNetwork))
            }
            if s.total > 3 {
                lines.append(s.waiting ? L("Bremst gerade: Kacheln laden (Internet/Speicher)") : L("Bremst gerade: Bauen (iPhone rechnet)"))
            }
            return lines
        }
        if let s = lastBuildStats(id) {
            return [L("Straßennetz zuletzt in %@ gebaut (Laden %@, Bauen %@; %lld Kacheln vom iPhone, %lld aus dem Internet)",
                      Self.clock(s.total), Self.clock(s.wait), Self.clock(s.build), s.fromDisk, s.fromNetwork)]
        }
        return []
    }

    /** „42 s“ bzw. „1:23 min“. */
    nonisolated static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s < 60 ? L("%lld s", s) : L("%lld:%@ min", s / 60, String(format: "%02d", s % 60))
    }

    private init() {
        let defaults = UserDefaults.standard
        // Unterbrochene Kartenpakete NICHT beim Start fortsetzen: MapLibre prüft dann zuerst das ganze
        // Paket auf demselben Thread, der die Karte lädt — die Karte blieb ~25 s schwarz. Sie stehen
        // als „pausiert“ in der Liste und werden per Tipp fortgesetzt.
        wanted = []
        defaults.removeObject(forKey: Self.wantedKey)
        pendingData = Set(defaults.stringArray(forKey: Self.pendingKey) ?? [])
        let storage = MLNOfflineStorage.shared
        let center = NotificationCenter.default
        // MapLibre meldet Fortschritt für JEDE Kachel — beim Prüfen eines großen Pakets tausende Male pro
        // Sekunde. Nur merken und gebündelt auswerten, sonst ist der Haupt-Thread dicht.
        // `queue: nil`: MapLibre meldet ohnehin auf dem Haupt-Thread.
        observers.append(center.addObserver(forName: .MLNOfflinePackProgressChanged, object: nil, queue: nil) { [weak self] note in
            guard let pack = note.object as? MLNOfflinePack else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.markDirty(pack) }
            } else {
                Task { @MainActor in self?.markDirty(pack) }
            }
        })
        observers.append(center.addObserver(forName: .MLNOfflinePackError, object: nil, queue: .main) { [weak self] note in
            guard let self else { return }
            // MapLibre meldet Fehler u. U. für jede Kachel — höchstens alle 30 s einen Hinweis.
            guard Date().timeIntervalSince(self.lastErrorAt) > 30 else { return }
            self.lastErrorAt = Date()
            let error = note.userInfo?[MLNOfflinePackUserInfoKey.error] as? NSError
            self.lastMessage = (L("Download-Fehler: %@", "\(error?.localizedDescription ?? L("unbekannt"))"))
        })
        packsObservation = storage.observe(\.packs, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                MLNOfflineStorage.shared.packs?.forEach { $0.requestProgress() }
                self?.refresh()
            }
        }
        watchdog = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkStalls() }
        }
    }

    static func context(of pack: MLNOfflinePack) -> OfflinePackContext? {
        try? JSONDecoder().decode(OfflinePackContext.self, from: pack.context)
    }

    private func context(of pack: MLNOfflinePack) -> OfflinePackContext? {
        let data = pack.context
        if let cached = contextCache[data] { return cached }
        let ctx = Self.context(of: pack)
        if let ctx { contextCache[data] = ctx }
        return ctx
    }

    var allContexts: [OfflinePackContext] { packs.map(\.context) }

    /** Paketliste neu einlesen — gebündelt (höchstens ≈ 3× pro Sekunde): MapLibre meldet Fortschritt
     *  für jede einzelne Kachel, und jede Aktualisierung zeichnet die ganze Oberfläche neu. */
    func setNeedsRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        let delay = max(0, 0.35 - Date().timeIntervalSince(lastRefresh))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refresh()
        }
    }

    func refresh() {
        lastRefresh = Date()
        packs = (MLNOfflineStorage.shared.packs ?? []).compactMap { pack in
            guard let ctx = context(of: pack) else { return nil }
            let p = pack.progress
            return OfflinePackInfo(
                id: ctx.id,
                context: ctx,
                completed: p.countOfResourcesCompleted,
                expected: p.countOfResourcesExpected,
                bytes: p.countOfBytesCompleted,
                isComplete: pack.state == .complete,
                isActive: pack.state == .active,
                placesCount: OfflinePlacesStore.shared.countWithoutWaiting(regionId: ctx.id),
                hasRouting: RoadDataStore.has(ctx.id)
            )
        }.sorted { $0.context.createdAt > $1.context.createdAt }
        // Laufende Paket-Downloads dürfen trotz Offline-Modus ins Netz.
        NetworkPolicy.setPackDownloadsActive(packs.contains { $0.isActive && !$0.isComplete })
    }

    /**
     * Durchschnittliche Bytes je Kachel aus den fertigen Paketen (für die Größenschätzung vor dem
     * Download); ohne Erfahrungswerte grob 15 KB (OpenFreeMap-Vektorkacheln).
     */
    var averageBytesPerTile: Double {
        let done = packs.filter { $0.isComplete && $0.completed > 50 }
        let tiles = done.reduce(0) { $0 + Double($1.completed) }
        let bytes = done.reduce(0) { $0 + Double($1.bytes) }
        return tiles > 0 ? bytes / tiles : 15_000
    }

    /** Größe der Such- und Routing-Daten eines Pakets auf dem Gerät (Bytes). */
    func dataBytes(_ id: String) -> (search: Int64, routing: Int64) {
        let fm = FileManager.default
        func size(_ url: URL) -> Int64 {
            ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let search = size(base.appendingPathComponent("offline_places/\(id).json"))
        let routing = RoadDataStore.list().filter { $0.owner == id }.reduce(Int64(0)) { $0 + size(RoadDataStore.file($1.id)) }
        return (search, routing)
    }

    func download(name: String, bbox: BoundingBox, minZoom: Int, maxZoom: Int, styleURL: URL) {
        let ctx = OfflinePackContext(id: UUID().uuidString, name: name, boundingBox: bbox, minZoom: minZoom, maxZoom: maxZoom, createdAt: Date())
        let bounds = MLNCoordinateBounds(
            sw: CLLocationCoordinate2D(latitude: bbox.south, longitude: bbox.west),
            ne: CLLocationCoordinate2D(latitude: bbox.north, longitude: bbox.east)
        )
        let region = MLNTilePyramidOfflineRegion(styleURL: styleURL, bounds: bounds, fromZoomLevel: Double(minZoom), toZoomLevel: Double(maxZoom))
        addPack(region, ctx)
    }

    /**
     * Korridor entlang einer Route als EIN Kartenpaket (MapLibre-Form aus den Abschnitt-Rechtecken,
     * Zoom 6–14 — z14 braucht das Offline-Routing). Suchdaten + Straßennetz folgen nach dem Download
     * automatisch, je Abschnitt.
     */
    func downloadCorridor(name: String, corridor: [BoundingBox], styleURL: URL) {
        guard let bounds = RouteCorridor.bounds(corridor) else { return }
        let ctx = OfflinePackContext(id: UUID().uuidString, name: name, boundingBox: bounds, minZoom: 6, maxZoom: 14,
                                     createdAt: Date(), corridor: corridor)
        let polygons = corridor.map { box -> MLNPolygon in
            var coords = [
                CLLocationCoordinate2D(latitude: box.south, longitude: box.west),
                CLLocationCoordinate2D(latitude: box.south, longitude: box.east),
                CLLocationCoordinate2D(latitude: box.north, longitude: box.east),
                CLLocationCoordinate2D(latitude: box.north, longitude: box.west),
                CLLocationCoordinate2D(latitude: box.south, longitude: box.west),
            ]
            return MLNPolygon(coordinates: &coords, count: UInt(coords.count))
        }
        let region = MLNShapeOfflineRegion(styleURL: styleURL, shape: MLNMultiPolygon(polygons: polygons),
                                           fromZoomLevel: Double(ctx.minZoom), toZoomLevel: Double(ctx.maxZoom))
        addPack(region, ctx)
    }

    private func addPack(_ region: MLNOfflineRegion, _ ctx: OfflinePackContext) {
        guard let data = try? JSONEncoder().encode(ctx) else { return }
        wanted.append(ctx.id)
        pendingData.insert(ctx.id)
        seenIncomplete.insert(ctx.id)
        MLNOfflineStorage.shared.addPack(for: region, withContext: data) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.wanted.removeAll { $0 == ctx.id }
                    self.pendingData.remove(ctx.id)
                    self.lastMessage = L("Download konnte nicht gestartet werden: %@", "\(error.localizedDescription)")
                    return
                }
                self.refresh()
                self.startNextPack()
            }
        }
    }

    /** Startet das nächste wartende Kartenpaket, wenn gerade keins lädt. */
    private func startNextPack() {
        let all = MLNOfflineStorage.shared.packs ?? []
        guard !all.contains(where: { $0.state == .active }) else { return }
        var remaining = wanted
        defer { if remaining != wanted { wanted = remaining } }
        while let id = remaining.first {
            guard let pack = all.first(where: { context(of: $0)?.id == id }), pack.state != .complete else {
                remaining.removeFirst()
                continue
            }
            // Zustand noch unbekannt (direkt nach dem Start): später erneut versuchen.
            if pack.state == .unknown {
                pack.requestProgress()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.startNextPack() }
                return
            }
            seenIncomplete.insert(id)
            NetworkPolicy.setPackDownloadsActive(true)
            pack.resume()
            lastProgressAt[id] = (pack.progress.countOfResourcesCompleted, Date())
            setNeedsRefresh()
            return
        }
    }

    func delete(_ info: OfflinePackInfo) {
        guard let pack = findPack(info.id) else { return }
        deletedIds.insert(info.id)
        wanted.removeAll { $0 == info.id }
        pendingData.remove(info.id)
        // Wartende Daten verwerfen, laufende abbrechen.
        dataQueue.removeAll { $0.ctx.id == info.id }
        waitingData.remove(info.id)
        if dataJobId == info.id { dataJob?.cancel() }
        clearDataState(info.id)
        saveBuildStats(info.id, nil)
        OfflinePlacesStore.shared.delete(regionId: info.id)
        RoadDataStore.delete(info.id)
        Task { await OfflineRouter.shared.invalidate() }
        MLNOfflineStorage.shared.removePack(pack) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
                self?.startNextPack()
            }
        }
    }

    /** Paket umbenennen: der Name steht im MapLibre-Kontext des Pakets. */
    func rename(_ info: OfflinePackInfo, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != info.context.name, let pack = findPack(info.id) else { return }
        var ctx = info.context
        ctx.name = String(name.prefix(80))
        guard let data = try? JSONEncoder().encode(ctx) else { return }
        pack.setContext(data) { [weak self] error in
            Task { @MainActor in
                if let error { self?.lastMessage = error.localizedDescription }
                self?.refresh()
            }
        }
    }

    /** Fortsetzen: lädt gerade ein anderes Paket, kommt dieses in die Warteschlange. */
    func resume(_ info: OfflinePackInfo) {
        if !wanted.contains(info.id) { wanted.append(info.id) }
        startNextPack()
        refresh()
    }

    /** Pausieren bzw. aus der Warteschlange nehmen. */
    func pause(_ info: OfflinePackInfo) {
        wanted.removeAll { $0 == info.id }
        findPack(info.id)?.suspend()
        lastProgressAt[info.id] = nil
        resourceRate[info.id] = nil
        byteRate[info.id] = nil
        rateSample[info.id] = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.startNextPack() }
        refresh()
    }

    /** Dieses Paket als nächstes laden (vor alle anderen wartenden). */
    func prioritize(_ info: OfflinePackInfo) {
        wanted.removeAll { $0 == info.id }
        wanted.insert(info.id, at: 0)
        // Das laufende Paket anhalten (bleibt in der Warteschlange), dann startet dieses.
        for pack in MLNOfflineStorage.shared.packs ?? [] where pack.state == .active {
            if context(of: pack)?.id != info.id { pack.suspend() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.startNextPack() }
        refresh()
    }

    // MARK: - Such- und Routing-Daten (Warteschlange)

    /**
     * Suchdaten für ein Paket (neu) holen — aus der eingestellten Quelle: Kartenkacheln (Standard,
     * MIT Adressen und Straßen, siehe [TilePlacesBuilder]) oder Overpass (nur benannte Orte, dafür mit
     * Öffnungszeiten); scheitert sie, automatisch die andere. [fresh] = Kacheln neu vom Server statt
     * aus dem Kartenpaket (⋯-Menü „aktualisieren“ — das Paket hält den Stand seines Downloads).
     */
    func refreshSearchData(_ ctx: OfflinePackContext, fresh: Bool = false) {
        enqueueData(ctx, search: true, routing: false, fresh: fresh)
    }

    /**
     * Straßennetz fürs Offline-Routing laden — aus der eingestellten Quelle (Standard: Vektorkacheln,
     * siehe [TileRoadBuilder]), scheitert sie, automatisch aus der anderen (Overpass). [fresh] wie bei
     * [refreshSearchData].
     */
    func refreshRoutingData(_ ctx: OfflinePackContext, fresh: Bool = false) {
        enqueueData(ctx, search: false, routing: true, fresh: fresh)
    }

    /** Suchdaten UND Straßennetz — mit Kartenkacheln als Quelle in einem Durchgang (Kacheln nur einmal laden). */
    func refreshAllData(_ ctx: OfflinePackContext, fresh: Bool = false) {
        enqueueData(ctx, search: true, routing: true, fresh: fresh)
    }

    /** Such- und Routing-Daten aller fertigen Pakete neu laden (nach Wechsel der Quelle). */
    func refreshAllPacks() {
        for pack in packs where pack.isComplete { refreshAllData(pack.context, fresh: false) }
    }

    /** Wird für das Paket gerade etwas geladen oder wartet darauf? */
    func isLoadingData(_ id: String) -> Bool { fetchingPlaces.contains(id) || fetchingRouting.contains(id) }

    private func enqueueData(_ ctx: OfflinePackContext, search: Bool, routing: Bool, fresh: Bool) {
        let search = search && !fetchingPlaces.contains(ctx.id)
        let routing = routing && !fetchingRouting.contains(ctx.id)
        guard search || routing else { return }
        deletedIds.remove(ctx.id)
        if search {
            fetchingPlaces.insert(ctx.id)
            searchFraction[ctx.id] = 0
        }
        if routing {
            fetchingRouting.insert(ctx.id)
            routingProgress[ctx.id] = L("wartet …")
            routingFraction[ctx.id] = 0
        }
        if let i = dataQueue.firstIndex(where: { $0.ctx.id == ctx.id }) {
            dataQueue[i].search = dataQueue[i].search || search
            dataQueue[i].routing = dataQueue[i].routing || routing
            dataQueue[i].fresh = dataQueue[i].fresh || fresh
        } else {
            dataQueue.append(DataTask(ctx: ctx, search: search, routing: routing, fresh: fresh))
        }
        waitingData.insert(ctx.id)
        runNextData()
    }

    private func clearDataState(_ id: String) {
        fetchingPlaces.remove(id)
        fetchingRouting.remove(id)
        searchFraction[id] = nil
        routingProgress[id] = nil
        routingFraction[id] = nil
        lastDataUpdate["s" + id] = nil
        lastDataUpdate["r" + id] = nil
    }

    /** Fortschritt aus dem Hintergrund — höchstens ≈ 4× pro Sekunde in die Oberfläche. */
    private func updateSearch(_ id: String, _ fraction: Double) {
        guard searchFraction[id] != nil else { return }
        let now = Date()
        if let last = lastDataUpdate["s" + id], now.timeIntervalSince(last) < 0.25, fraction < 1 { return }
        lastDataUpdate["s" + id] = now
        searchFraction[id] = fraction
    }

    private func updateRouting(_ id: String, _ text: String, _ fraction: Double) {
        guard routingProgress[id] != nil else { return }
        let now = Date()
        if let last = lastDataUpdate["r" + id], now.timeIntervalSince(last) < 0.25, fraction < 1 { return }
        lastDataUpdate["r" + id] = now
        routingProgress[id] = text
        routingFraction[id] = fraction
    }

    private func runNextData() {
        guard dataJob == nil, !dataQueue.isEmpty else { return }
        let wait = Self.dataStartDelay - Date().timeIntervalSince(launchedAt)
        if wait > 0 {
            guard !dataStartScheduled else { return }
            dataStartScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.dataStartScheduled = false
                self?.runNextData()
            }
            return
        }
        let task = dataQueue.removeFirst()
        let id = task.ctx.id
        waitingData.remove(id)
        if task.routing { routingProgress[id] = L("startet …") }
        let source = OfflineRoadSource.current
        let includePaths = UserDefaults.standard.object(forKey: "offline_paths") as? Bool ?? false
        let databasePath = MLNOfflineStorage.shared.databasePath
        NetworkPolicy.beginDataDownload()
        dataJobId = id
        let stats = task.routing ? BuildStats() : nil
        runningStats = stats.map { (id: id, stats: $0) }
        dataJob = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            var messages = await self.performData(task, source: source, includePaths: includePaths, databasePath: databasePath, stats: stats)
            NetworkPolicy.endDataDownload()
            let snapshot = stats?.snapshot()
            let measured = snapshot.map { $0.fromDisk + $0.fromNetwork > 0 } ?? false
            if let snapshot, measured, !messages.isEmpty, UserDefaults.standard.object(forKey: "offline_build_details") as? Bool ?? true {
                messages.append(L("Dauer %@ — Laden %@, Bauen %@ (%lld Kacheln vom iPhone, %lld aus dem Internet).",
                                  Self.clock(snapshot.total), Self.clock(snapshot.wait), Self.clock(snapshot.build),
                                  snapshot.fromDisk, snapshot.fromNetwork))
            }
            await self.finishData(task, id: id, messages: messages, measured: measured, snapshot: snapshot)
        }
    }

    private func finishData(_ task: DataTask, id: String, messages: [String], measured: Bool, snapshot: BuildStats.Snapshot?) {
        if measured, !deletedIds.contains(id) { saveBuildStats(id, snapshot) }
        runningStats = nil
        if !messages.isEmpty, !deletedIds.contains(id) { lastMessage = messages.joined(separator: "\n\n") }
        if task.search { fetchingPlaces.remove(id); searchFraction[id] = nil }
        if task.routing { fetchingRouting.remove(id); routingProgress[id] = nil; routingFraction[id] = nil }
        if !isLoadingData(id) { pendingData.remove(id) }
        dataJob = nil
        dataJobId = nil
        refresh()
        runNextData()
    }

    private func isDeleted(_ id: String) -> Bool { deletedIds.contains(id) }

    /** Läuft im Hintergrund; liefert die Meldungen für den Nutzer (leer bei Abbruch). Wirft nie. */
    private nonisolated func performData(_ task: DataTask, source: OfflineRoadSource, includePaths: Bool, databasePath: String?, stats: BuildStats?) async -> [String] {
        let ctx = task.ctx
        var messages: [String] = []
        var searchDone = !task.search, routingDone = !task.routing

        // Beides aus Kartenkacheln: Kacheln nur EINMAL laden (früher luden Suche und Straßennetz
        // dieselben Kacheln gleichzeitig je für sich — doppelte Downloads und doppelter Speicher).
        if task.search && task.routing && source == .tiles {
            do {
                let (places, parts) = try await Self.buildCombined(ctx, includePaths: includePaths, databasePath: databasePath, fresh: task.fresh, stats: stats) { text, fraction in
                    Task { @MainActor in
                        self.updateRouting(ctx.id, text, fraction)
                        self.updateSearch(ctx.id, fraction)
                    }
                }
                if await isDeleted(ctx.id) { return [] }
                OfflinePlacesStore.shared.replace(regionId: ctx.id, places: places)
                try RoadDataStore.replace(packId: ctx.id, parts: parts)
                await OfflineRouter.shared.invalidate()
                let size = ByteCountFormatter.string(fromByteCount: Int64(parts.reduce(0) { $0 + $1.data.count }), countStyle: .file)
                messages.append(L("Offline-Daten für „%@“ sind bereit: %@ Orte und Adressen, Straßennetz %@.", "\(ctx.name)", "\(Fmt.number(places.count))", "\(size)"))
                searchDone = true
                routingDone = true
            } catch {
                if error is CancellationError || Task.isCancelled { return [] }
                // Sonst einzeln versuchen (mit Ausweichen auf Overpass).
            }
        }
        if !searchDone {
            guard let message = await runSearch(ctx, source: source, databasePath: databasePath, fresh: task.fresh) else { return messages }
            messages.append(message)
        }
        if !routingDone {
            guard let message = await runRouting(ctx, source: source, includePaths: includePaths, databasePath: databasePath, fresh: task.fresh, stats: stats) else { return messages }
            messages.append(message)
        }
        return messages
    }

    /** Suchdaten + Straßennetz aus denselben Kacheln (je Gebiet bzw. Korridor-Abschnitt). */
    private nonisolated static func buildCombined(_ ctx: OfflinePackContext, includePaths: Bool, databasePath: String?, fresh: Bool, stats: BuildStats?,
                                                  progress: @escaping (String, Double) -> Void) async throws -> ([OverpassPlace], [(info: RoadDataInfo, data: Data)]) {
        let areas = ctx.dataAreas
        let collector = PlaceCollector()
        var parts: [(info: RoadDataInfo, data: Data)] = []
        for (i, area) in areas.enumerated() {
            try Task.checkCancellation()
            let prefix = areas.count > 1 ? "\(ctx.id)_\(i)" : ctx.id
            let built = try await TileRoadBuilder.download(area, includePaths: includePaths, databasePath: databasePath, preferNetwork: fresh, stats: stats, progress: { text, fraction in
                let label = areas.count > 1 ? L("Abschnitt %lld/%lld · %@", Int(i + 1), Int(areas.count), "\(text)") : text
                progress(label, (Double(i) + fraction) / Double(areas.count))
            }, tileHandler: { tiles in
                // Suchdaten eines Blocks parallel zum Bau des Straßennetzes auswerten (zweiter Kern).
                collector.add(tiles)
            })
            collector.finish()
            parts += built.enumerated().map { j, part in
                (RoadDataInfo(id: "\(prefix)_\(j)", boundingBox: part.boundingBox, nodeCount: part.nodeCount, createdAt: Date(), packId: ctx.id), part.data)
            }
        }
        return (collector.places, parts)
    }

    /**
     * Wertet die Suchdaten der Kachel-Blöcke auf einem zweiten Thread aus, während das Straßennetz
     * gebaut wird — höchstens ein Block gleichzeitig (Speicher). Nachbarblöcke überlappen um eine
     * Kachelreihe: Orte nur aus noch nicht ausgewerteten Kacheln.
     */
    private final class PlaceCollector: @unchecked Sendable {
        private var seen = Set<OverpassPlace>()
        private(set) var places: [OverpassPlace] = []
        private var extracted = Set<Int64>()
        private var pending: DispatchGroup?
        private var pendingResult: [OverpassPlace] = []
        private let queue = DispatchQueue(label: "lumogo.places", qos: .userInitiated)

        func add(_ tiles: [TileData]) {
            finish()
            let own = Set(tiles.map(TilePlacesBuilder.tileKey)).subtracting(extracted)
            extracted.formUnion(own)
            let group = DispatchGroup()
            pending = group
            queue.async(group: group) { [self] in
                pendingResult = autoreleasepool { TilePlacesBuilder.extract(tiles, only: own) }
            }
        }

        /** Wartet auf den laufenden Block und übernimmt seine Orte. */
        func finish() {
            guard let group = pending else { return }
            pending = nil
            group.wait()
            for place in pendingResult where seen.insert(place).inserted { places.append(place) }
            pendingResult = []
        }
    }

    /** Suchdaten allein; nil = abgebrochen. */
    private nonisolated func runSearch(_ ctx: OfflinePackContext, source: OfflineRoadSource, databasePath: String?, fresh: Bool) async -> String? {
        do {
            // Je Gebiet (bei einer Route: je Korridor-Abschnitt) und zusammenführen.
            let areas = ctx.dataAreas
            var seen = Set<OverpassPlace>()
            var places: [OverpassPlace] = []
            for (i, area) in areas.enumerated() {
                let part = try await Self.fetchSearchData(area, source: source, databasePath: databasePath, fresh: fresh) { fraction in
                    let total = (Double(i) + fraction) / Double(areas.count)
                    Task { @MainActor in self.updateSearch(ctx.id, total) }
                }
                for place in part where seen.insert(place).inserted { places.append(place) }
            }
            if await isDeleted(ctx.id) { return nil }
            OfflinePlacesStore.shared.replace(regionId: ctx.id, places: places)
            return L("Offline-Suche für „%@“: %@ Orte und Adressen gespeichert.", "\(ctx.name)", "\(Fmt.number(places.count))")
        } catch {
            if error is CancellationError || Task.isCancelled { return nil }
            return L("Suchdaten für „%@“ konnten nicht geladen werden (Kachel- und Overpass-Server nicht erreichbar?).", "\(ctx.name)")
        }
    }

    /** Straßennetz allein; nil = abgebrochen. */
    private nonisolated func runRouting(_ ctx: OfflinePackContext, source: OfflineRoadSource, includePaths: Bool, databasePath: String?, fresh: Bool,
                                        stats: BuildStats?) async -> String? {
        do {
            let areas = ctx.dataAreas
            var parts: [(info: RoadDataInfo, data: Data)] = []
            var used = source
            for (i, area) in areas.enumerated() {
                let built = try await Self.buildRoadData(ctx, area: area, index: areas.count > 1 ? i : nil, source: source,
                                                         includePaths: includePaths, databasePath: databasePath, fresh: fresh, stats: stats) { text, fraction in
                    let label = areas.count > 1 ? L("Abschnitt %lld/%lld · %@", Int(i + 1), Int(areas.count), "\(text)") : text
                    let total = (Double(i) + fraction) / Double(areas.count)
                    Task { @MainActor in self.updateRouting(ctx.id, label, total) }
                }
                parts += built.parts
                if built.used != source { used = built.used }
            }
            if await isDeleted(ctx.id) { return nil }
            try RoadDataStore.replace(packId: ctx.id, parts: parts)
            await OfflineRouter.shared.invalidate()
            let size = ByteCountFormatter.string(fromByteCount: Int64(parts.reduce(0) { $0 + $1.data.count }), countStyle: .file)
            let fallback = used == source ? "" : (used == .tiles
                ? L(" — aus Kartenkacheln, weil die eingestellte Quelle nicht ging")
                : L(" — aus Overpass, weil die eingestellte Quelle nicht ging"))
            return L("Offline-Routing für „%@“ ist bereit (%@%@).", "\(ctx.name)", "\(size)", "\(fallback)")
        } catch {
            if error is CancellationError || Task.isCancelled { return nil }
            return L("Straßennetz für „%@“ konnte nicht geladen werden (Kachel- und Overpass-Server nicht erreichbar?). Über das Menü des Pakets später erneut versuchen.", "\(ctx.name)")
        }
    }

    private nonisolated static func fetchSearchData(_ bbox: BoundingBox, source: OfflineRoadSource, databasePath: String?, fresh: Bool,
                                                    progress: @escaping (Double) -> Void) async throws -> [OverpassPlace] {
        let order: [OfflineRoadSource] = source == .tiles ? [.tiles, .overpass] : [.overpass, .tiles]
        var lastError: Error = AppError.noResults
        for candidate in order {
            try Task.checkCancellation()
            do {
                switch candidate {
                case .tiles: return try await TilePlacesBuilder.download(bbox, databasePath: databasePath, preferNetwork: fresh, progress: progress)
                case .overpass: return try await fetchPlacesInChunks(bbox, progress: progress)
                }
            } catch {
                if error is CancellationError { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    /** Baut das Straßennetz aus [source], bei Fehler aus der anderen Quelle. Läuft nicht auf dem Main-Thread. */
    private nonisolated static func buildRoadData(
        _ ctx: OfflinePackContext, area: BoundingBox, index: Int?, source: OfflineRoadSource, includePaths: Bool, databasePath: String?, fresh: Bool,
        stats: BuildStats? = nil, progress: @escaping (String, Double) -> Void
    ) async throws -> (parts: [(info: RoadDataInfo, data: Data)], used: OfflineRoadSource) {
        // Bei Korridor-Abschnitten bekommt jede Datei eine eigene ID (Paket-ID_Abschnitt_Block).
        let prefix = index.map { "\(ctx.id)_\($0)" } ?? ctx.id
        let order: [OfflineRoadSource] = source == .tiles ? [.tiles, .overpass] : [.overpass, .tiles]
        var lastError: Error = AppError.noResults
        for candidate in order {
            try Task.checkCancellation()
            do {
                switch candidate {
                case .tiles:
                    let parts = try await TileRoadBuilder.download(area, includePaths: includePaths, databasePath: databasePath,
                                                                   preferNetwork: fresh, stats: stats, progress: progress)
                    return (parts.enumerated().map { i, part in
                        (RoadDataInfo(id: "\(prefix)_\(i)", boundingBox: part.boundingBox, nodeCount: part.nodeCount, createdAt: Date(), packId: ctx.id), part.data)
                    }, .tiles)
                case .overpass:
                    let (data, nodeCount) = try await RoadDataBuilder.download(area, includePaths: includePaths) { done, total in
                        progress("Overpass \(done)/\(total)", Double(done) / Double(max(total, 1)))
                    }
                    return ([(RoadDataInfo(id: prefix, boundingBox: area, nodeCount: nodeCount, createdAt: Date(), packId: ctx.id), data)], .overpass)
                }
            } catch {
                if error is CancellationError { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    /**
     * Suchdaten abschnittsweise (≈ 0,25°, ca. 28 × 17 km) statt als eine große Abfrage: liefert einen
     * echten Fortschritt für die Prozentanzeige, und ein überlasteter Server bricht nicht gleich
     * alles ab. Orte auf Abschnittsgrenzen werden entdoppelt.
     */
    private nonisolated static func fetchPlacesInChunks(_ bbox: BoundingBox, progress: @escaping (Double) -> Void) async throws -> [OverpassPlace] {
        let chunks = RoadDataBuilder.chunks(bbox, size: 0.25)
        var seen = Set<OverpassPlace>()
        var places: [OverpassPlace] = []
        for (i, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let found = try await fetchChunkWithRetry(chunk)
            for place in found where seen.insert(place).inserted {
                places.append(place)
            }
            progress(Double(i + 1) / Double(chunks.count))
        }
        return places
    }

    /** Server voll (504/429) → derselbe Abschnitt nach einer Pause nochmal, statt alles abzubrechen. */
    private nonisolated static func fetchChunkWithRetry(_ chunk: BoundingBox) async throws -> [OverpassPlace] {
        let pauses: [UInt64] = [8, 20, 40]
        for attempt in 0...pauses.count {
            do {
                return try await OverpassClient.fetchNamedPlaces(chunk)
            } catch AppError.http(let code) where (code == 504 || code == 429) && attempt < pauses.count {
                try await Task.sleep(nanoseconds: pauses[attempt] * 1_000_000_000)
            }
        }
        throw AppError.noResults
    }

    private func findPack(_ id: String) -> MLNOfflinePack? {
        MLNOfflineStorage.shared.packs?.first { context(of: $0)?.id == id }
    }

    private func markDirty(_ pack: MLNOfflinePack) {
        dirtyPacks[ObjectIdentifier(pack)] = pack
        guard !progressScheduled else { return }
        progressScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            let packs = Array(self.dirtyPacks.values)
            self.dirtyPacks.removeAll()
            self.progressScheduled = false
            packs.forEach { self.handleProgress($0) }
        }
    }

    private func handleProgress(_ pack: MLNOfflinePack?) {
        guard let pack, let ctx = context(of: pack) else { return }
        let progress = pack.progress
        let completed = progress.countOfResourcesCompleted
        if lastProgressAt[ctx.id]?.0 != completed {
            lastProgressAt[ctx.id] = (completed, Date())
        }
        if pack.state == .active { measureRate(ctx.id, progress) }
        if pack.state == .active || pack.state == .inactive { seenIncomplete.insert(ctx.id) }
        if pack.state == .complete {
            lastProgressAt[ctx.id] = nil
            rateSample[ctx.id] = nil
            resourceRate[ctx.id] = nil
            byteRate[ctx.id] = nil
            let wasWanted = wanted.contains(ctx.id)
            if wasWanted { wanted.removeAll { $0 == ctx.id } }
            // Daten nur, wenn der Download gerade (bzw. vor einem Neustart) lief — nicht bei jedem
            // App-Start für alte Pakete ohne Daten (das brachte ohne Netz jedes Mal eine Fehlermeldung).
            if seenIncomplete.contains(ctx.id) || pendingData.contains(ctx.id) {
                seenIncomplete.remove(ctx.id)
                let needSearch = OfflinePlacesStore.shared.count(regionId: ctx.id) == 0
                let needRouting = !RoadDataStore.has(ctx.id)
                if needSearch || needRouting {
                    enqueueData(ctx, search: needSearch, routing: needRouting, fresh: false)
                } else {
                    pendingData.remove(ctx.id)
                }
            }
            if wasWanted { DispatchQueue.main.async { [weak self] in self?.startNextPack() } }
            refresh()
            return
        }
        setNeedsRefresh()
    }

    /** Tempo (Kacheln/s und Bytes/s) geglättet über Stichproben im Sekundenabstand. */
    private func measureRate(_ id: String, _ progress: MLNOfflinePackProgress) {
        let now = Date()
        guard let sample = rateSample[id] else {
            rateSample[id] = (progress.countOfResourcesCompleted, progress.countOfBytesCompleted, now)
            return
        }
        let dt = now.timeIntervalSince(sample.2)
        guard dt >= 1 else { return }
        guard progress.countOfResourcesCompleted >= sample.0, progress.countOfBytesCompleted >= sample.1 else {
            rateSample[id] = nil
            return
        }
        let r = Double(progress.countOfResourcesCompleted - sample.0) / dt
        let b = Double(progress.countOfBytesCompleted - sample.1) / dt
        resourceRate[id] = resourceRate[id].map { $0 * 0.7 + r * 0.3 } ?? r
        byteRate[id] = byteRate[id].map { $0 * 0.7 + b * 0.3 } ?? b
        rateSample[id] = (progress.countOfResourcesCompleted, progress.countOfBytesCompleted, now)
    }

    private func checkStalls() {
        let now = Date()
        for (id, entry) in lastProgressAt where now.timeIntervalSince(entry.1) > Self.stallTimeout {
            lastProgressAt[id] = nil
            guard let pack = findPack(id), pack.state == .active else { continue }
            pack.suspend()
            // Aus der Warteschlange nehmen, damit das nächste Paket starten kann.
            wanted.removeAll { $0 == id }
            lastMessage = L("Download hängt seit 2 Minuten (Kachelserver überlastet?). Pausiert — später fortsetzen oder kleinere Zoomstufe wählen.")
            refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.startNextPack() }
        }
    }
}
