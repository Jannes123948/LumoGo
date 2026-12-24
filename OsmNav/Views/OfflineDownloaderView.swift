import SwiftUI

/**
 * Offline-Karten im neuen Design (Einstellungen → Offline → „Neues Design (Beta)“):
 * Speicherübersicht oben, darunter „Neues Gebiet“ (Suche, Karte, aktueller Ausschnitt) mit
 * Detail-Stufen und Größenschätzung, dann je Paket eine Karte mit Fortschritt, Restzeit, Tempo und
 * dem Stand von Karte, Suche und Routing. Gleiche Technik wie [OfflineMapsView].
 */
struct OfflineDownloaderView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = OfflineMapsManager.shared

    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var searching = false
    @State private var selectedName = ""
    @State private var selectedBox: BoundingBox?
    @State private var preset = ZoomPreset.standard
    @State private var showAreaPicker = false
    @State private var deleting: OfflinePackInfo?
    @State private var dataSizes: [String: (key: String, search: Int64, routing: Int64)] = [:]

    private static let presets: [ZoomPreset] = [.overview, .standard, .detailed, .navigation]
    private static let tileWarning = 300_000

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        storageCard
                        areaCard
                        if let box = selectedBox {
                            selectionCard(box).id("selection")
                        }
                        Text("Deine Pakete").font(.title3.bold()).id("packs")
                        if manager.packs.isEmpty {
                            DownloaderCard {
                                VStack(spacing: 10) {
                                    Image(systemName: "map.fill").font(.system(size: 34, weight: .semibold)).foregroundStyle(.tint)
                                    Text("Noch keine Offline-Karten. Oben ein Gebiet suchen oder auf der Karte wählen — danach gehen Karte, Suche und Routing auch ohne Internet.")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                        ForEach(manager.packs) { pack in
                            let sizes = dataSize(pack)
                            PackCard(pack: pack, searchBytes: sizes.search, routingBytes: sizes.routing,
                                     onDelete: { deleting = pack })
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(Color(.systemGroupedBackground))
                .onChange(of: selectedBox == nil) { isNil in
                    guard !isNil else { return }
                    withAnimation { proxy.scrollTo("selection", anchor: .top) }
                }
                .onChange(of: manager.packs.count) { _ in
                    withAnimation { proxy.scrollTo("packs", anchor: .top) }
                }
            }
            .navigationTitle("Offline-Karten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .onAppear { manager.refresh() }
            .fullScreenCover(isPresented: $showAreaPicker) {
                OfflineAreaPickerView(
                    initialBounds: selectedBox ?? model.map.visibleBounds,
                    existingPacks: manager.packs.map(\.context.boundingBox),
                    preset: Binding(get: { preset }, set: { preset = Self.presets.contains($0) ? $0 : .detailed }),
                    customRange: 6...14
                ) { box in
                    let name = selectedBox == nil || selectedName.isEmpty
                        ? L("Eigener Bereich %@", Date().formatted(date: .numeric, time: .omitted)) : selectedName
                    select(name: name, box: box)
                }
            }
            .alert("Offline-Karten", isPresented: Binding(get: { manager.lastMessage != nil }, set: { if !$0 { manager.lastMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(manager.lastMessage ?? "")
            }
            .confirmationDialog(L("„%@“ löschen?", deleting?.context.name ?? ""), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    if let pack = deleting { manager.delete(pack) }
                    deleting = nil
                }
                Button("Abbrechen", role: .cancel) { deleting = nil }
            } message: {
                Text("Karte, Suchdaten und Straßennetz dieses Pakets werden entfernt.")
            }
        }
    }

    // MARK: Speicher

    private var storageCard: some View {
        var mapBytes: Int64 = 0, searchBytes: Int64 = 0, routingBytes: Int64 = 0
        for pack in manager.packs {
            mapBytes += Int64(pack.bytes)
            let sizes = dataSize(pack)
            searchBytes += sizes.search
            routingBytes += sizes.routing
        }
        let total = mapBytes + searchBytes + routingBytes
        let freeBytes = Self.freeSpace()
        var caption = manager.packs.count == 1 ? L("1 Paket") : L("%lld Pakete", manager.packs.count)
        if let free = freeBytes {
            caption += " · " + L("%@ frei auf dem iPhone", Self.bytes(free))
        }
        let colors: [Color] = [.blue, .purple, .orange]
        let parts = [(L("Karte"), mapBytes), (L("Suche"), searchBytes), (L("Routing"), routingBytes)]
        return DownloaderCard {
            VStack(alignment: .leading, spacing: 0) {
                Text("Speicher").font(.subheadline.weight(.semibold))
                Text(Self.bytes(total)).font(.system(size: 30, weight: .bold, design: .rounded))
                    .padding(.bottom, 2)
                Text(caption).font(.footnote).foregroundStyle(.secondary)
                    .padding(.bottom, 12)
                StorageBar(values: parts.map { Double($0.1) }, colors: colors,
                           total: max(Double(total) + Double(freeBytes ?? 0), 1))
                    .frame(height: 10)
                    .padding(.bottom, 10)
                HStack(spacing: 12) {
                    ForEach(0..<3, id: \.self) { index in
                        HStack(spacing: 4) {
                            Circle().fill(colors[index]).frame(width: 8, height: 8)
                            Text(verbatim: "\(parts[index].0) \(Self.bytes(parts[index].1))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if let line = activeLine {
                    Label(line.text, systemImage: line.icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tint)
                        .padding(.top, 10)
                }
            }
        }
    }

    private var activeLine: (text: String, icon: String)? {
        if let active = manager.packs.first(where: { $0.isActive && !$0.isComplete }) {
            var text = L("Lädt „%@“ · %lld %%", active.context.name, Int((active.fraction * 100).rounded(.down)))
            if let eta = manager.remainingSeconds(active) { text += " · " + Self.remainingText(eta) }
            let queued = manager.packs.filter { manager.isQueued($0.id) }.count
            if queued > 0 { text += " · " + L("%lld warten", queued) }
            return (text, "arrow.down.circle.fill")
        }
        if let id = manager.routingProgress.keys.first ?? manager.searchFraction.keys.first,
           let pack = manager.packs.first(where: { $0.id == id }) {
            return (L("Suche & Routing für „%@“ werden gebaut …", pack.context.name), "point.3.connected.trianglepath.dotted")
        }
        return nil
    }

    // MARK: Neues Gebiet

    private var areaCard: some View {
        DownloaderCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Neues Gebiet").font(.title3.bold())
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
                    TextField("Stadt, Landkreis, Bundesland …", text: $query)
                        .submitLabel(.search)
                        .onSubmit(search)
                    if searching { ProgressView() }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                ForEach(results.filter { $0.boundingBox != nil }) { result in
                    let parts = result.displayName.components(separatedBy: ",")
                    Button {
                        select(name: parts.first ?? result.displayName, box: result.boundingBox)
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(parts.first ?? result.displayName).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                Text(parts.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.prefix(3).joined(separator: ", "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.down.circle.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(.tint)
                        }
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
                HStack(spacing: 10) {
                    ActionTile(title: "Auf der Karte wählen", symbol: "square.dashed") { showAreaPicker = true }
                    ActionTile(title: "Aktueller Ausschnitt", symbol: "viewfinder") { useViewport() }
                }
            }
        }
    }

    // MARK: Auswahl

    private func selectionCard(_ box: BoundingBox) -> some View {
        let range = preset.range ?? 6...12
        let tiles = TileMath.tileCount(box, minZoom: range.lowerBound, maxZoom: range.upperBound)
        let bytes = Double(tiles) * manager.averageBytesPerTile
        return DownloaderCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Auswahl").font(.title3.bold())
                    Spacer()
                    Button {
                        selectedBox = nil
                        selectedName = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Auswahl entfernen")
                }
                HStack(spacing: 8) {
                    Image(systemName: "pencil").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                    TextField("Name", text: $selectedName).font(.headline).submitLabel(.done)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Label(Self.areaText(box), systemImage: "square.dashed").font(.subheadline.weight(.semibold))
                Button { showAreaPicker = true } label: {
                    Label("Bereich anpassen", systemImage: "square.dashed").font(.subheadline)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Detail-Stufe").font(.subheadline.weight(.semibold))
                    Picker("Detail-Stufe", selection: Binding(get: { Self.presets.contains(preset) ? preset : .standard }, set: { preset = $0 })) {
                        Text("Übersicht").tag(ZoomPreset.overview)
                        Text("Standard").tag(ZoomPreset.standard)
                        Text("Detail").tag(ZoomPreset.detailed)
                        Text("Navi").tag(ZoomPreset.navigation)
                    }
                    .pickerStyle(.segmented)
                }
                Text(Self.presetHint(preset)).font(.footnote).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(L("ca. %@", Self.bytes(Int64(bytes))))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(tiles > Self.tileWarning ? Color.red : Color.primary)
                    Text(L("≈ %@ Kacheln · Zoom %lld–%lld", Fmt.number(tiles), range.lowerBound, range.upperBound))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if tiles > Self.tileWarning {
                    Text("Sehr großes Paket — der kostenlose Kachelserver kann dabei hängen bleiben. Bereich verkleinern oder eine kleinere Detail-Stufe wählen.")
                        .font(.footnote).foregroundStyle(.red)
                }
                Button(action: startDownload) {
                    Label("Herunterladen", systemImage: "arrow.down.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 14))
                .disabled(tiles == 0)
                Text("Danach werden Suchdaten und Straßennetz automatisch geladen. Mehrere Pakete laden nacheinander. Die App muss offen bleiben — sonst pausiert iOS den Download.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Aktionen

    /** Größe von Such-/Routing-Daten — nur neu ermitteln, wenn sich deren Stand geändert hat. */
    private func dataSize(_ pack: OfflinePackInfo) -> (search: Int64, routing: Int64) {
        let key = "\(pack.placesCount)|\(pack.hasRouting)|\(manager.isLoadingData(pack.id))"
        if let cached = dataSizes[pack.id], cached.key == key { return (cached.search, cached.routing) }
        let sizes = manager.dataBytes(pack.id)
        DispatchQueue.main.async { dataSizes[pack.id] = (key, sizes.search, sizes.routing) }
        return sizes
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        Task {
            let found = (try? await NominatimClient.search(q)) ?? []
            results = found
            searching = false
            if found.allSatisfy({ $0.boundingBox == nil }) { manager.lastMessage = L("Kein passendes Gebiet gefunden.") }
        }
    }

    private func select(name: String, box: BoundingBox?) {
        guard let box else { return }
        selectedName = name
        selectedBox = box
        results = []
        query = ""
    }

    private func useViewport() {
        guard let box = model.map.visibleBounds else { return }
        select(name: L("Kartenausschnitt %@", Date().formatted(date: .numeric, time: .omitted)), box: box)
    }

    private func startDownload() {
        guard let box = selectedBox else { return }
        let range = preset.range ?? 6...12
        let name = selectedName.trimmingCharacters(in: .whitespaces)
        manager.download(name: name.isEmpty ? L("Kartenpaket") : name,
                         bbox: box, minZoom: range.lowerBound, maxZoom: range.upperBound,
                         styleURL: colorScheme == .dark ? MapController.darkStyleURL : MapController.lightStyleURL)
        selectedBox = nil
        selectedName = ""
    }

    // MARK: Texte

    static func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }

    /** Freier Speicher, höchstens alle 15 s neu gefragt (die Abfrage kann spürbar dauern). */
    private static var freeSpaceCache: (value: Int64?, at: Date)?
    private static func freeSpace() -> Int64? {
        if let cache = freeSpaceCache, Date().timeIntervalSince(cache.at) < 15 { return cache.value }
        let url = URL(fileURLWithPath: NSHomeDirectory())
        var value: Int64?
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage, capacity > 0 {
            value = capacity
        } else {
            let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
            value = (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
        }
        freeSpaceCache = (value, Date())
        return value
    }

    static func remainingText(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return L("noch < 1 min") }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return L("noch ca. %lld min", minutes) }
        return L("noch ca. %lld h %lld min", minutes / 60, minutes % 60)
    }

    private static func presetHint(_ preset: ZoomPreset) -> String {
        switch preset {
        case .overview: return L("Grobe Übersicht, sehr klein — beim Hineinzoomen wird die Karte unscharf.")
        case .standard: return L("Gut für Orte und Straßen — die meisten Pakete.")
        case .detailed: return L("Mit Hausnummern und kleinen Wegen; Suche und Routing müssen danach kaum noch etwas laden.")
        default: return L("Größte Detailtiefe zum Navigieren; deutlich größer.")
        }
    }

    /** „ca. 12 × 8 km“ aus der Bounding Box. */
    private static func areaText(_ box: BoundingBox) -> String {
        let midLat = (box.north + box.south) / 2
        let width = GeoUtils.distanceMeters(LatLon(midLat, box.west), LatLon(midLat, box.east)) / 1000
        let height = GeoUtils.distanceMeters(LatLon(box.south, box.west), LatLon(box.north, box.west)) / 1000
        func f(_ km: Double) -> String { km < 10 ? FormatUtils.decimal(km, digits: 1) : "\(Int(km.rounded()))" }
        return L("Gebiet ca. %@ × %@ km", f(width), f(height))
    }
}

// MARK: - Bausteine

/** Abgerundete Fläche (Karten des neuen Designs). */
private struct DownloaderCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.06), radius: 6, y: 2)
    }
}

/** Gestapelter Balken (Karte / Suche / Routing vom Gesamtplatz); kleine Anteile mind. 3 pt. */
private struct StorageBar: View {
    let values: [Double]
    let colors: [Color]
    let total: Double

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(zip(values, colors).enumerated()), id: \.offset) { _, item in
                    if item.0 > 0 {
                        item.1.frame(width: max(3, CGFloat(item.0 / total) * geo.size.width))
                    }
                }
                Spacer(minLength: 0)
            }
            .background(Color(.tertiarySystemFill))
            .clipShape(Capsule())
        }
    }
}

/** Großer Knopf mit Symbol über Text. */
private struct ActionTile: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
                Text(title).font(.footnote.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2)
            }
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .padding(.horizontal, 8)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/** Stand von Karte, Suche oder Routing eines Pakets als kleine Kapsel. */
private struct StatusChip: View {
    enum State: Equatable { case done, loading(Double), waiting, missing, later, paused }
    let title: String
    let state: State
    var onTap: () -> Void = {}

    var body: some View {
        let (color, symbol, text) = look
        Button(action: onTap) {
            HStack(spacing: 5) {
                if case .loading(let fraction) = state {
                    ZStack {
                        Circle().stroke(color.opacity(0.25), lineWidth: 2.5)
                        Circle().trim(from: 0, to: max(fraction, 0.02))
                            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 13, height: 13)
                } else if let symbol {
                    Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                }
                Text(text).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 6)
            .background(color.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(state != .missing)
        .accessibilityLabel(text)
    }

    private var look: (Color, String?, String) {
        switch state {
        case .done: return (.green, "checkmark.circle.fill", title)
        case .loading(let fraction): return (.accentColor, nil, "\(title) \(Int((fraction * 100).rounded(.down))) %")
        case .waiting: return (.secondary, "clock", title)
        case .missing: return (.orange, "exclamationmark.circle", title)
        case .later: return (Color(.tertiaryLabel), "clock", title)
        case .paused: return (.secondary, "pause.fill", title)
        }
    }
}

/** Karte eines Pakets: Name, Größen, Fortschritt mit Restzeit/Tempo, Stand von Karte/Suche/Routing. */
private struct PackCard: View {
    let pack: OfflinePackInfo
    let searchBytes: Int64
    let routingBytes: Int64
    let onDelete: () -> Void
    @ObservedObject private var manager = OfflineMapsManager.shared
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        let queued = manager.isQueued(pack.id)
        let isRoute = pack.context.corridor != nil
        let total = Int64(pack.bytes) + searchBytes + routingBytes
        let waiting = manager.waitingData.contains(pack.id)
        let details = manager.buildDetailLines(pack.id)
        DownloaderCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: isRoute ? "point.3.connected.trianglepath.dotted" : "map.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(pack.isComplete ? (isRoute ? Color.purple : Color.blue) : (pack.isActive ? Color.accentColor : Color.gray),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pack.context.name).font(.headline).lineLimit(2)
                        Text(L("%@ · Zoom %lld–%lld · %@", OfflineDownloaderView.bytes(total), pack.context.minZoom, pack.context.maxZoom,
                               pack.context.createdAt.formatted(date: .numeric, time: .omitted)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    menu
                }
                .padding(.bottom, 2)
                if !pack.isComplete {
                    ProgressView(value: pack.fraction)
                        .tint(pack.isActive ? Color.accentColor : Color.gray)
                        .scaleEffect(x: 1, y: 2)
                    Text(progressText(queued: queued)).font(.caption).foregroundStyle(.secondary)
                } else if pack.placesCount > 0 {
                    Text(L("%@ Orte & Adressen offline suchbar", Fmt.number(pack.placesCount))).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    StatusChip(title: L("Karte"), state: pack.isComplete ? .done : (pack.isActive ? .loading(pack.fraction) : (queued ? .waiting : .paused)))
                    StatusChip(title: L("Suche"), state: dataState(done: pack.placesCount > 0, fraction: manager.searchFraction[pack.id], waiting: waiting)) {
                        manager.refreshSearchData(pack.context)
                    }
                    StatusChip(title: L("Routing"), state: dataState(done: pack.hasRouting, fraction: manager.routingFraction[pack.id], waiting: waiting)) {
                        manager.refreshRoutingData(pack.context)
                    }
                }
                if !details.isEmpty {
                    Label(details.joined(separator: "\n"), systemImage: "stopwatch")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                if !pack.isComplete {
                    Button(action: primary) {
                        Label(pack.isActive ? L("Pausieren") : (queued ? L("Als Nächstes laden") : L("Fortsetzen")),
                              systemImage: pack.isActive ? "pause.fill" : (queued ? "arrow.up.to.line" : "play.fill"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 12))
                }
            }
        }
        .alert("Paket umbenennen", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Umbenennen") { manager.rename(pack, to: newName) }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private var menu: some View {
        Menu {
            if !pack.isComplete {
                if pack.isActive {
                    Button("Pausieren") { manager.pause(pack) }
                } else if manager.isQueued(pack.id) {
                    Button("Als Nächstes laden") { manager.prioritize(pack) }
                    Button("Aus Warteschlange nehmen") { manager.pause(pack) }
                } else {
                    Button("Fortsetzen") { manager.resume(pack) }
                }
            } else {
                Button("Suche & Routing aktualisieren") { manager.refreshAllData(pack.context, fresh: true) }
                Button("Suchdaten aktualisieren") { manager.refreshSearchData(pack.context, fresh: true) }
                Button(pack.hasRouting ? "Routing-Daten aktualisieren" : "Routing-Daten laden") { manager.refreshRoutingData(pack.context, fresh: true) }
            }
            Button {
                newName = pack.context.name
                renaming = true
            } label: {
                Label("Umbenennen", systemImage: "pencil")
            }
            Button("Löschen", role: .destructive, action: onDelete)
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 22))
        }
    }

    private func progressText(queued: Bool) -> String {
        var parts = ["\(Int((pack.fraction * 100).rounded(.down))) %",
                     L("%@ / %@ Kacheln", Fmt.number(Int(pack.completed)), Fmt.number(Int(pack.expected)))]
        if pack.isActive {
            if let eta = manager.remainingSeconds(pack) { parts.append(OfflineDownloaderView.remainingText(eta)) }
            if let rate = manager.bytesPerSecond(pack.id), rate > 0 { parts.append(OfflineDownloaderView.bytes(Int64(rate)) + "/s") }
        } else if queued {
            parts.append(L("wartet in der Reihe"))
        } else {
            parts.append(L("pausiert"))
        }
        return parts.joined(separator: " · ")
    }

    private func primary() {
        if pack.isActive { manager.pause(pack) }
        else if manager.isQueued(pack.id) { manager.prioritize(pack) }
        else { manager.resume(pack) }
    }

    private func dataState(done: Bool, fraction: Double?, waiting: Bool) -> StatusChip.State {
        if waiting && fraction != nil { return .waiting }
        if let fraction { return .loading(fraction) }
        if done { return .done }
        return pack.isComplete ? .missing : .later
    }
}
