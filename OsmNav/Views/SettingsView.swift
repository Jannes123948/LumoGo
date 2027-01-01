import SwiftUI

// MARK: - Übersicht

/** Einstellungen: Kopfkarte mit App-Infos, darunter je Bereich eine Zeile mit aktuellem Wert. */
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false
    @State private var language = AppLanguage.selected
    @State private var languageChanged = false
    let openTrips: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // Antippen öffnet „Über LumoGo“ (unsichtbarer Link: kein Pfeil über dem Banner).
                    SettingsHeaderCard()
                        .background(NavigationLink { AboutView() } label: { EmptyView() }.opacity(0))
                        .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                Section {
                    NavigationLink { MapSettingsPage() } label: {
                        SettingsRow(title: "Karte", symbol: "map.fill", color: .green,
                                    value: "\(settings.mapEngine == .vector ? "MapLibre" : "OSM") · \(settings.mapTheme.label)")
                    }
                    NavigationLink { DesignSettingsPage() } label: {
                        HStack {
                            SettingsRow(title: "Design & Farben", symbol: "paintpalette.fill", color: .pink)
                            Spacer()
                            ColorDots(hexes: [settings.accentHex, settings.resolvedHudBackgroundHex, settings.routeHex])
                        }
                    }
                    SettingToggle("Neues Design (Beta)", symbol: "sparkles", color: .purple, isOn: $settings.newDesign)
                    Picker(selection: $language) {
                        Text("Wie iPhone").tag(AppLanguage.system)
                        Text(verbatim: "Deutsch").tag(AppLanguage.de)
                        Text(verbatim: "English").tag(AppLanguage.en)
                    } label: {
                        SettingsRow(title: "Sprache", symbol: "globe", color: .blue)
                    }
                    .onChange(of: language) { newValue in
                        AppLanguage.select(newValue)
                        languageChanged = true
                    }
                } header: {
                    Text("Aussehen")
                } footer: {
                    Text("Neues Design: aufgeräumter Startbildschirm mit einem „Mehr“-Knopf statt zwei Knopfspalten und einem kompakten Routen-Panel. Die Navigation bleibt gleich.")
                }
                Section {
                    NavigationLink { NavigationSettingsPage() } label: {
                        SettingsRow(title: "Navigation", symbol: "location.north.line.fill", color: .blue, value: settings.routingProfile.label)
                    }
                    NavigationLink { VoiceSettingsPage() } label: {
                        SettingsRow(title: "Sprachausgabe", symbol: "speaker.wave.2.fill", color: .orange, value: settings.voiceEnabled ? String(localized: "An") : String(localized: "Aus"))
                    }
                    NavigationLink { SpeedSettingsPage() } label: {
                        SettingsRow(title: "Tempolimit", symbol: "gauge.medium", color: .red,
                                    value: settings.showSpeedLimit ? (settings.speedWarning ? String(localized: "Mit Warnung") : String(localized: "An")) : String(localized: "Aus"))
                    }
                    NavigationLink { OsmHubView() } label: {
                        SettingsRow(title: "OpenStreetMap", symbol: "exclamationmark.bubble.fill", color: .teal)
                    }
                    NavigationLink { SearchSettingsPage() } label: {
                        SettingsRow(title: "Suche & Orte", symbol: "magnifyingglass", color: .purple)
                    }
                    NavigationLink { MusicSettingsPage() } label: {
                        SettingsRow(title: "Musik", symbol: "music.note", color: .pink,
                                    value: settings.musicButton ? String(localized: "An") : String(localized: "Aus"))
                    }
                } header: {
                    Text("Unterwegs")
                }
                Section {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { openTrips() }
                    } label: {
                        HStack {
                            SettingsRow(title: "Fahrtenbuch", symbol: "book.closed.fill", color: .brown)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(.primary)
                    NavigationLink { BackupSettingsPage() } label: {
                        SettingsRow(title: "Datensicherung", symbol: "externaldrive.fill", color: .cyan)
                    }
                    NavigationLink { AboutView() } label: {
                        SettingsRow(title: "Über LumoGo", symbol: "info.circle.fill", color: .blue)
                    }
                } header: {
                    Text("Daten")
                }
                Section {
                    Button(role: .destructive) { confirmReset = true } label: {
                        SettingsRow(title: "Alle Einstellungen zurücksetzen", symbol: "arrow.counterclockwise", color: .gray)
                            .foregroundStyle(.red)
                    }
                } footer: {
                    Text("Favoriten, Suchverlauf, Fahrtenbuch und Offline-Karten bleiben erhalten.\n\nKartendaten © OpenStreetMap-Mitwirkende (ODbL) · Kacheln: OpenFreeMap © OpenMapTiles · Routing: OSRM · Meiden: © openrouteservice.org by HeiGIT, Valhalla (FOSSGIS) · Suche: Photon, Nominatim, Overpass · Höhen: Open-Elevation · Wetter: Weather data by Open-Meteo.com (CC BY 4.0) · Regenradar und Unwetterwarnungen: Deutscher Wetterdienst (CC BY 4.0) · Kennzeichen: Wikipedia (CC BY-SA 4.0) · Spritpreise: Tankerkönig / MTS-K (CC BY 4.0) · Verkehr: Autobahn GmbH des Bundes")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .confirmationDialog("Alle Einstellungen auf Standard zurücksetzen?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Zurücksetzen", role: .destructive) { settings.resetAll() }
            }
            // iOS lädt eine andere Sprache erst beim nächsten Start der App.
            .alert("Sprache geändert", isPresented: $languageChanged) {
                Button("Später", role: .cancel) {}
                Button("App jetzt beenden") { exit(0) }
            } message: {
                Text("Die neue Sprache gilt ab dem nächsten Öffnen von LumoGo — für Oberfläche, Ansagen und Stimme. Widgets folgen nach ihrer nächsten Aktualisierung.")
            }
        }
    }
}

/** Kopf der Einstellungen: App-Symbol, Name, Version — in der gewählten Oberflächenfarbe getönt. */
private struct SettingsHeaderCard: View {
    @EnvironmentObject private var settings: AppSettings

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private var season: Season? { settings.seasonalDecor ? Season.current() : nil }

    var body: some View {
        HStack(spacing: 16) {
            AppIconBadge(size: 64, season: settings.seasonalLogo ? season : nil)
            VStack(alignment: .leading, spacing: 4) {
                Text("LumoGo").font(.title2.weight(.bold))
                Text("Version \(version)").font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim: "„\(AppInfo.codename)“").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                HStack(spacing: 6) {
                    Label(settings.routingProfile.label, systemImage: settings.routingProfile.symbol)
                    if settings.fullyOffline || settings.offlineMapsOnly {
                        Label("Offline", systemImage: "wifi.slash")
                    }
                }
                .font(.caption.weight(.medium))
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.tint)
            }
            Spacer(minLength: 0)
            if let season {
                SeasonalMascot(season: season, fontSize: 40)
                    .fixedSize()
            }
        }
        .padding(16)
        .background {
            ZStack {
                LinearGradient(colors: [settings.accent.opacity(0.22), settings.accent.opacity(0.06)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let season, settings.seasonalParticles {
                    SeasonalOverlay(season: season, compact: true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(settings.accent.opacity(0.25)))
    }
}

/** Nachbau des App-Symbols (leuchtender Pfeil auf dunkelblauem Verlauf). */
struct AppIconBadge: View {
    let size: CGFloat
    /** Jahreszeiten-Look (verschneit im Winter, Abzeichen sonst); nil = normal. */
    var season: Season? = nil

    var body: some View {
        // Das echte App-Symbol (Kopie als Bild „AppLogo“) — der frühere Nachbau wirkte eintönig.
        Image("AppLogo")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
        .overlay {
            if let season { SeasonalLogoDecoration(season: season, size: size) }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
    }
}

/** Farbiges Symbol-Kästchen wie in den iPhone-Einstellungen. */
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var foreground: Color = .white

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: 29, height: 29)
            .background(
                LinearGradient(colors: [color.opacity(0.85), color], startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
    }
}

/** Zeile mit Symbol-Kästchen, Titel und optionalem aktuellen Wert rechts. */
struct SettingsRow: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    var value: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol, color: color)
            Text(title)
            if let value {
                Spacer(minLength: 8)
                Text(value).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/** Schalter mit Symbol-Kästchen. */
struct SettingToggle: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, symbol: String, color: Color, isOn: Binding<Bool>) {
        self.title = title
        self.symbol = symbol
        self.color = color
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                SettingsIcon(symbol: symbol, color: color)
                Text(title)
            }
        }
    }
}

/** Kleine überlappende Farbpunkte (Vorschau der gewählten Farben in der Übersicht). */
private struct ColorDots: View {
    let hexes: [UInt32]

    var body: some View {
        HStack(spacing: -6) {
            ForEach(Array(hexes.enumerated()), id: \.offset) { _, hex in
                Circle()
                    .fill(Color(hex: hex))
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 2))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
            }
        }
    }
}

// MARK: - Karte

private struct MapSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    private var offlineValue: String {
        if settings.fullyOffline { return String(localized: "Komplett offline") }
        return settings.offlineMapsOnly ? String(localized: "Nur Offline-Karten") : String(localized: "Aus")
    }

    var body: some View {
        Form {
            Section {
                NavigationLink { MapStyleSettingsPage() } label: {
                    SettingsRow(title: "Kartenstil", symbol: "map.fill", color: .green,
                                value: "\(settings.mapEngine == .vector ? "MapLibre" : "OSM") · \(settings.mapTheme.label)")
                }
                NavigationLink { MapOfflineSettingsPage() } label: {
                    SettingsRow(title: "Offline", symbol: "wifi.slash", color: .gray, value: offlineValue)
                }
                NavigationLink { MapLocationSettingsPage() } label: {
                    SettingsRow(title: "Standort", symbol: "location.fill", color: .blue)
                }
            }
        }
        .navigationTitle("Karte")
    }
}

private struct MapStyleSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var confirmOsm = false

    /** OSM-Karte gibt es offline nicht: bei „Komplett offline“ erst nachfragen. */
    private var engine: Binding<MapEngine> {
        Binding(get: { settings.mapEngine }, set: { engine in
            if engine == .osm, settings.fullyOffline { confirmOsm = true } else { settings.mapEngine = engine }
        })
    }

    var body: some View {
        Form {
            Section {
                Picker(selection: engine) {
                    ForEach(MapEngine.allCases) { Text($0.label).tag($0) }
                } label: {
                    SettingsRow(title: "Karte", symbol: "map.fill", color: .green)
                }
                Picker(selection: $settings.mapTheme) {
                    ForEach(MapTheme.allCases) { Text($0.label).tag($0) }
                } label: {
                    SettingsRow(title: "Hell / Dunkel", symbol: "circle.lefthalf.filled", color: .indigo)
                }
            } footer: {
                if settings.mapEngine == .osm {
                    Text("Klassische OpenStreetMap-Karte: flach (ohne 3D-Neigung). Offline-Karten werden hier nicht angezeigt (der OSM-Server erlaubt keine Massen-Downloads) — Offline-Suche und Offline-Routing funktionieren trotzdem.")
                }
            }
            Section {
                SettingToggle("Regenradar", symbol: "cloud.rain.fill", color: .blue, isOn: $settings.rainRadar)
                if settings.rainRadar {
                    SettingToggle("Ganz Deutschland", symbol: "map.fill", color: .teal, isOn: $settings.rainRadarGermany)
                    if !settings.rainRadarGermany {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Umkreis")
                                Spacer()
                                Text(verbatim: "\(Int(settings.rainRadarRadius)) km").foregroundStyle(.secondary).monospacedDigit()
                            }
                            Slider(value: $settings.rainRadarRadius, in: 25...200, step: 5)
                                .accessibilityLabel("Umkreis")
                        }
                    }
                }
            } footer: {
                Text("Regen der letzten Minuten als Farbe auf der Karte. Alle 5 Minuten kommt ein neues Bild, das Laden dauert meist 10 bis 40 Sekunden. Umkreis: rund um deinen Standort, die Karte wandert beim Fahren mit; dafür geht der ungefähre Standort an den Wetterdienst. Nur Deutschland und nur online. Quelle: Deutscher Wetterdienst.")
            }
            if settings.mapEngine == .osm {
                Section {
                    SettingToggle("Karte drehbar", symbol: "arrow.triangle.2.circlepath", color: .teal, isOn: $settings.osmRotatable)
                    SettingToggle("Kompass-Knopf", symbol: "safari.fill", color: .red, isOn: $settings.showCompassButton)
                } header: {
                    Text("Darstellung")
                } footer: {
                    Text("Drehbar: mit zwei Fingern drehen, in der Navigation zeigt die Karte in Fahrtrichtung. Aus = immer Norden oben. Beschriftungen drehen sich bei dieser Karte mit.")
                }
            }
            if settings.mapEngine == .vector {
                Section("Darstellung") {
                    SettingToggle("3D-Ansicht beim App-Start", symbol: "view.3d", color: .blue, isOn: $settings.start3D)
                    SettingToggle("3D-Gebäude", symbol: "building.2.fill", color: .brown, isOn: $settings.buildings3D)
                    SettingToggle("Bushaltestellen", symbol: "bus.fill", color: .green, isOn: $settings.busStops)
                    SettingToggle("Bahn- & Straßenbahn-Haltestellen", symbol: "tram.fill", color: .purple, isOn: $settings.railStops)
                    SettingToggle("Straßennamen hervorheben", symbol: "textformat.size", color: .indigo, isOn: $settings.emphasizeStreetNames)
                    SettingToggle("Autobahnen breiter zeichnen", symbol: "road.lanes", color: .orange, isOn: $settings.widerMotorways)
                    SettingToggle("Kompass-Knopf", symbol: "safari.fill", color: .red, isOn: $settings.showCompassButton)
                }
            }
            Section {
                Picker(selection: $settings.glassFps) {
                    Text("30 fps (sparsam)").tag(30)
                    Text(verbatim: "60 fps").tag(60)
                } label: {
                    SettingsRow(title: "Bildrate", symbol: "speedometer", color: .blue)
                }
            } footer: {
                Text("60 fps bewegt die Karte flüssiger, 30 fps schont den Akku.")
            }
        }
        .navigationTitle("Kartenstil")
        .alert("Komplett offline ausschalten?", isPresented: $confirmOsm) {
            Button("Nein", role: .cancel) {}
            Button("Ja") {
                settings.fullyOffline = false
                settings.mapEngine = .osm
            }
        } message: {
            Text("Die OSM-Karte gibt es nicht offline — mit „Komplett offline“ bliebe sie leer. Zur OSM-Karte wechseln und „Komplett offline“ ausschalten? Routing, Suche und Karte nutzen dann wieder das Internet.")
        }
    }
}

/**
 * Alles zu Offline an EINER Stelle (früher: Modus unter Karte, Datenquelle unter Navigation → Mehr,
 * Pakete nur über den Hauptbildschirm): Modus, Offline-Karten, Quelle für Suche & Routing.
 */
private struct MapOfflineSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var manager = OfflineMapsManager.shared
    @State private var showPacks = false
    @State private var confirmReload = false

    /** „Komplett offline“ schließt „Nur Offline-Karten“ ein — der Schalter zeigt dann „an“. */
    private var mapsOnly: Binding<Bool> {
        Binding(get: { settings.offlineMapsOnly || settings.fullyOffline }, set: { settings.offlineMapsOnly = $0 })
    }

    private var packsValue: String {
        guard !manager.packs.isEmpty else { return String(localized: "Keine") }
        let bytes = manager.packs.reduce(Int64(0)) { $0 + Int64($1.bytes) }
        return "\(manager.packs.count) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }

    var body: some View {
        Form {
            Section {
                SettingToggle("Nur Offline-Karten verwenden", symbol: "map", color: .gray, isOn: mapsOnly)
                    .disabled(settings.fullyOffline)
                SettingToggle("Komplett offline", symbol: "wifi.slash", color: .gray, isOn: $settings.fullyOffline)
            } header: {
                Text("Modus")
            } footer: {
                Text(settings.mapEngine == .osm && (settings.offlineMapsOnly || settings.fullyOffline)
                     ? "Achtung: Offline-Pakete gibt es nur für die Vektorkarte (MapLibre) — die OSM-Karte bleibt offline leer. Oben „MapLibre“ wählen."
                     : "Nur Offline-Karten: Die Karte lädt nichts aus dem Internet und zeigt nur heruntergeladene Gebiete (spart Datenvolumen). Komplett offline: auch Routing, Suche und Ort-Infos nur aus den Offline-Daten. Eigene Offline-Downloads funktionieren trotzdem.")
            }
            Section {
                Button { showPacks = true } label: {
                    HStack {
                        SettingsRow(title: "Offline-Karten verwalten", symbol: "arrow.down.circle.fill", color: .blue, value: packsValue)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)
                if manager.activeDownloadFraction != nil {
                    Label("Downloads laufen — es lädt immer nur ein Paket gleichzeitig, weitere warten in der Reihe.", systemImage: "arrow.down.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                SettingToggle("Neues Design (Beta)", symbol: "sparkles", color: .purple, isOn: $settings.offlineNewDesign)
            } header: {
                Text("Offline-Karten")
            } footer: {
                Text("Neues Design: Speicherübersicht, Paket-Karten mit Restzeit und Tempo, Gebietswahl mit Größenschätzung. Noch in Arbeit — bei Problemen einfach ausschalten.")
            }
            Section {
                Picker(selection: $settings.offlineRoadSource) {
                    ForEach(OfflineRoadSource.allCases) { Text($0.label).tag($0) }
                } label: {
                    SettingsRow(title: "Offline-Daten aus", symbol: "point.3.connected.trianglepath.dotted", color: .purple)
                }
                SettingToggle("Rad- und Fußwege mitladen", symbol: "figure.walk", color: .green, isOn: $settings.offlinePaths)
                SettingToggle("Bau-Details anzeigen", symbol: "stopwatch", color: .indigo, isOn: $settings.offlineBuildDetails)
                if manager.packs.contains(where: { $0.isComplete }) {
                    Button { confirmReload = true } label: {
                        SettingsRow(title: "Daten aller Pakete neu laden", symbol: "arrow.clockwise", color: .orange)
                    }
                    .foregroundStyle(.primary)
                }
            } header: {
                Text("Suche & Routing offline")
            } footer: {
                Text("Gilt für Offline-Routing UND Offline-Suche. Kartenkacheln: in Sekunden fertig, auch für große Gebiete, Suche mit Adressen und Straßen; Routing ohne Abbiegeverbote und echte Tempolimits (Tempo nach Straßenart, innerorts 50). Overpass: genauere Routing-Daten, Suche nur mit benannten Orten (keine Adressen), aber der Server ist oft überlastet — klappt eine Quelle nicht, wird automatisch die andere versucht. Rad- und Fußwege aus: nur Straßen, kleiner und schneller, reicht fürs Auto; an: auch Feld-, Rad- und Fußwege fürs Fahrrad oder zu Fuß. Gilt für neu geladene Daten — bestehende Pakete mit „Daten aller Pakete neu laden“ aktualisieren. Bau-Details: beim Paket stehen die Zeit fürs Laden der Kacheln (Internet bzw. Speicher) und fürs Bauen (iPhone) und was gerade bremst.")
            }
        }
        .navigationTitle("Offline")
        .sheet(isPresented: $showPacks) { OfflineMapsScreen() }
        .confirmationDialog("Suchdaten und Straßennetz aller Pakete mit den aktuellen Einstellungen neu laden? Die Pakete werden nacheinander bearbeitet.",
                            isPresented: $confirmReload, titleVisibility: .visible) {
            Button("Neu laden") { OfflineMapsManager.shared.refreshAllPacks() }
        }
    }
}

/** Offline-Karten im gewählten Design (Einstellungen → Karte → Offline → „Neues Design (Beta)“). */
struct OfflineMapsScreen: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        if settings.offlineNewDesign {
            OfflineDownloaderView()
        } else {
            OfflineMapsView()
        }
    }
}

private struct MapLocationSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Position auf Straße einrasten", symbol: "road.lanes.curved.right", color: .blue, isOn: $settings.snapToRoad)
                SettingToggle("Kompass im Stand", symbol: "location.north.circle.fill", color: .teal, isOn: $settings.compassWhenIdle)
            } header: {
                Text("Standort")
            } footer: {
                Text("Einrasten: Der Pfeil sitzt auf der nächsten Straße statt an der ungenauen GPS-Position. Kompass: Im Stand zeigt der Pfeil in die Richtung, in die das iPhone zeigt.")
            }
        }
        .navigationTitle("Standort")
    }
}

// MARK: - Design & Farben

private struct DesignSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                ThemePreview()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                NavigationLink { SurfaceColorsPage() } label: {
                    HStack {
                        SettingsRow(title: "Oberfläche", symbol: "paintbrush.fill", color: .pink)
                        Spacer()
                        ColorDots(hexes: [settings.accentHex])
                    }
                }
                NavigationLink { NavBarColorsPage() } label: {
                    HStack {
                        SettingsRow(title: "Navigationsleisten", symbol: "rectangle.fill", color: .indigo)
                        Spacer()
                        ColorDots(hexes: [settings.resolvedHudBackgroundHex])
                    }
                }
                NavigationLink { MapColorsPage() } label: {
                    HStack {
                        SettingsRow(title: "Karte", symbol: "map.fill", color: .green)
                        Spacer()
                        ColorDots(hexes: [settings.routeHex, settings.puckHex])
                    }
                }
            }
            Section {
                SettingToggle("Neues Widget-Design (Beta)", symbol: "rectangle.bottomthird.inset.filled", color: .purple, isOn: $settings.barWidgets)
                    // Jetzt nach dem Zugriff auf Musik fragen, nicht erst während der Fahrt.
                    .onChange(of: settings.barWidgets) { on in
                        if on, settings.musicButton { MusicControl.shared.requestAccess { _ in } }
                    }
            } footer: {
                Text("Musik und Wetter sitzen während der Navigation in der unteren Leiste statt als Karten oben: links das Wetter-Symbol mit der Temperatur, darüber eine Musikzeile, solange ein Lied läuft oder pausiert ist. Antippen öffnet das Wetter bzw. den großen Player. Die Knöpfe rechts auf der Karte blenden beides aus und wieder ein.")
            }
            Section {
                SettingToggle("Jahreszeiten-Deko", symbol: "snowflake", color: .cyan, isOn: $settings.seasonalDecor)
                if settings.seasonalDecor {
                    SettingToggle("Schneeflocken & Co. auf der Karte", symbol: "cloud.snow.fill", color: .blue, isOn: $settings.seasonalMapParticles)
                    SettingToggle("Schnee & Co. im Banner", symbol: "sparkles", color: .teal, isOn: $settings.seasonalParticles)
                    SettingToggle("Figur während der Navigation", symbol: "figure.wave", color: .orange, isOn: $settings.seasonalNavMascot)
                    SettingToggle("Logo im Jahreszeiten-Look", symbol: "app.badge.fill", color: .indigo, isOn: $settings.seasonalLogo)
                    SettingToggle("Homescreen-Symbol im Jahreszeiten-Look", symbol: "apps.iphone", color: .purple, isOn: $settings.seasonalAppIcon)
                }
            } footer: {
                Text("Schnee im Winter und im Advent, Feuerwerk an Silvester, Ostereier zu Ostern, Blüten im Frühling, Schmetterlinge im Sommer, Laub im Herbst und Kürbisse zu Halloween – über der Karte (ohne Navigation) und im Banner der Einstellungen. Die Figur der Jahreszeit (Schneemann, Strandkorb, Kürbis …) sitzt während der Navigation klein auf der unteren Leiste und wackelt mit den Bewegungen des iPhones. Das Logo ist im Winter verschneit (Schalter aus = immer das normale Logo). Das Symbol auf dem Homescreen wechselt mit der Jahreszeit (verschneit, Weihnachtsbaum, Ostereier, Blüten, Sonne, Laub, Kürbis); iOS zeigt dabei kurz einen Hinweis. Dazu ein Gruß an Feiertagen.")
            }
            if LiquidGlass.isAvailable {
                Section {
                    SettingToggle("Liquid Glass", symbol: "drop.fill", color: .cyan, isOn: $settings.liquidGlass)
                } footer: {
                    Text("Gläserner Look von iOS 26 für Kartenknöpfe, Suchleiste, Panels und Navigationsleisten. Aus = klassischer Look wie unter iOS 16–18.")
                }
            }
            Section {
                Button("Farben zurücksetzen", role: .destructive) { confirmReset = true }
            }
        }
        .navigationTitle("Design & Farben")
        .confirmationDialog("Alle Farben auf Standard zurücksetzen?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Zurücksetzen", role: .destructive) { withAnimation { settings.resetColors() } }
        }
    }
}

private struct SurfaceColorsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            Section {
                ThemePreview()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                ColorSettingRow(title: "Oberflächenfarbe", symbol: "paintbrush.fill", hex: $settings.accentHex.asOptional)
                ColorSettingRow(title: "Schrift auf Knöpfen", symbol: "textformat", hex: $settings.buttonTextHex,
                                autoHex: HexColor.contrastText(on: settings.accentHex))
                ColorSettingRow(title: "Text & Links", symbol: "link", hex: $settings.textTintHex,
                                autoHex: HexColor.readable(settings.accentHex, dark: colorScheme == .dark))
            } header: {
                Text("Oberfläche")
            } footer: {
                Text("Oberflächenfarbe = gefüllte Knöpfe. „Text & Links“ = Text-Knöpfe wie „Fertig“, Schalter und Auswahl. „Automatisch“ hält alle Schrift lesbar — auch bei Weiß oder Gelb.")
            }
        }
        .navigationTitle("Oberfläche")
    }
}

private struct NavBarColorsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                ThemePreview()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                ColorSettingRow(title: "Hintergrund", symbol: "rectangle.fill", hex: $settings.hudBackgroundHex,
                                autoHex: HexColor.darker(settings.accentHex))
                ColorSettingRow(title: "Schriftfarbe", symbol: "character", hex: $settings.hudTextHex,
                                autoHex: HexColor.contrastText(on: settings.resolvedHudBackgroundHex))
                SettingToggle("Große Schrift", symbol: "textformat.size.larger", color: .indigo, isOn: $settings.largeHud)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "circle.lefthalf.filled", color: .gray)
                        Text("Deckkraft")
                        Spacer()
                        Text("\(Int((settings.hudOpacity * 100).rounded())) %").foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: $settings.hudOpacity, in: 0.6...1)
                }
            } header: {
                Text("Navigationsleisten")
            }
        }
        .navigationTitle("Navigationsleisten")
    }
}

private struct MapColorsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                ThemePreview()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                ColorSettingRow(title: "Routenlinie", symbol: "point.topleft.down.curvedto.point.bottomright.up.fill", hex: $settings.routeHex.asOptional)
                ColorSettingRow(title: "Standort-Pfeil", symbol: "location.north.fill", hex: $settings.puckHex.asOptional)
            } header: {
                Text("Karte")
            }
        }
        .navigationTitle("Karte")
    }
}

/**
 * Eine Farbeinstellung: zeigt die aktuelle Farbe; aufgeklappt die Palette (inkl. Weiß/Schwarz),
 * „Automatisch“ (wenn [autoHex] gesetzt) und das Farbrad für jede beliebige Farbe.
 */
private struct ColorSettingRow: View {
    let title: LocalizedStringKey
    let symbol: String
    @Binding var hex: UInt32?
    /** Farbe im Automatik-Modus; nil = Einstellung hat keinen Automatik-Modus. */
    var autoHex: UInt32? = nil
    @State private var expanded = false

    private var current: UInt32 { hex ?? autoHex ?? 0 }
    private var currentName: String { hex == nil ? String(localized: "Automatisch") : ColorPalette.name(of: current) }
    private let columns = [GridItem(.adaptive(minimum: 38, maximum: 46), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    // Symbol-Kästchen in der gewählten Farbe, Symbol in Kontrastfarbe (auch bei Weiß sichtbar).
                    SettingsIcon(symbol: symbol, color: Color(hex: current), foreground: Color(hex: HexColor.contrastText(on: current)))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(HexColor.isLight(current) ? 0.25 : 0), lineWidth: 0.5))
                    Text(title).foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text(currentName).foregroundStyle(.secondary).lineLimit(1)
                    Circle()
                        .fill(Color(hex: current))
                        .frame(width: 24, height: 24)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5))
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                LazyVGrid(columns: columns, spacing: 10) {
                    if let autoHex {
                        Swatch(color: Color(hex: autoHex), selected: hex == nil, isAuto: true) { hex = nil }
                    }
                    ForEach(ColorPalette.swatches) { swatch in
                        Swatch(color: Color(hex: swatch.hex), selected: hex == swatch.hex, isAuto: false) { hex = swatch.hex }
                            .accessibilityLabel(swatch.name)
                    }
                }
                ColorPicker(selection: Binding(get: { Color(hex: current) }, set: { hex = $0.hexValue }), supportsOpacity: false) {
                    Label("Eigene Farbe aus dem Farbrad", systemImage: "eyedropper.halffull")
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/** Farbkreis der Palette; Häkchen in Kontrastfarbe, „A“ für Automatisch. */
private struct Swatch: View {
    let color: Color
    let selected: Bool
    let isAuto: Bool
    let action: () -> Void

    var body: some View {
        let hex = color.hexValue
        Button(action: action) {
            ZStack {
                Circle().fill(color)
                Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
                if isAuto {
                    Text("A").font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: HexColor.contrastText(on: hex)))
                } else if selected {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color(hex: HexColor.contrastText(on: hex)))
                }
            }
            .frame(width: 36, height: 36)
            .padding(3)
            .overlay(Circle().strokeBorder(selected ? Color.primary : .clear, lineWidth: 2.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/** Live-Vorschau: Mini-Karte mit Route und Standort-Pfeil, Navigationsleiste und Knopf in den gewählten Farben. */
private struct ThemePreview: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .top) {
            mapBackground
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.turn.up.right")
                        .font(.system(size: settings.largeHud ? 30 : 24, weight: .bold))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("300 m").font(.system(size: settings.largeHud ? 24 : 20, weight: .bold))
                        Text("Rechts abbiegen auf Hauptstraße").font(.system(size: settings.largeHud ? 15 : 13, weight: .medium))
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(settings.hudText)
                .padding(12)
                .glassPanel(tint: settings.hudBackground.opacity(settings.hudOpacity), cornerRadius: 14)
                .padding(10)
                Spacer()
                HStack {
                    Toggle("", isOn: .constant(true)).labelsHidden().allowsHitTesting(false)
                    Text("Fertig").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                    Spacer()
                    Text("Navigation starten")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(settings.buttonText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(settings.accent, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(HexColor.isLight(settings.accentHex) ? 0.2 : 0), lineWidth: 0.5))
                }
                .padding(10)
            }
        }
        .frame(height: 230)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
        .animation(.easeInOut(duration: 0.2), value: settings.accentHex)
    }

    /** Stilisierte Karte: Blöcke, Straßen, Route mit Umrandung, Standort-Pfeil. */
    private var mapBackground: some View {
        let dark = colorScheme == .dark
        return Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(dark ? Color(hex: 0x24272B) : Color(hex: 0xF2EFE9)))
            // Häuserblöcke
            let blockColor = dark ? Color(hex: 0x2F3338) : Color(hex: 0xE4DFD6)
            for (x, y, w, h) in [(0.05, 0.42, 0.3, 0.2), (0.45, 0.4, 0.22, 0.25), (0.75, 0.38, 0.22, 0.3), (0.05, 0.74, 0.3, 0.3), (0.72, 0.78, 0.25, 0.25)] {
                context.fill(Path(roundedRect: CGRect(x: x * size.width, y: y * size.height, width: w * size.width, height: h * size.height), cornerRadius: 4),
                             with: .color(blockColor))
            }
            // Straßen
            var streets = Path()
            streets.move(to: CGPoint(x: 0, y: size.height * 0.68))
            streets.addLine(to: CGPoint(x: size.width, y: size.height * 0.7))
            streets.move(to: CGPoint(x: size.width * 0.4, y: 0))
            streets.addLine(to: CGPoint(x: size.width * 0.38, y: size.height))
            streets.move(to: CGPoint(x: size.width * 0.7, y: size.height * 0.7))
            streets.addLine(to: CGPoint(x: size.width * 0.7, y: 0))
            context.stroke(streets, with: .color(dark ? Color(hex: 0x4A4F56) : .white), style: StrokeStyle(lineWidth: 12, lineCap: .round))
            // Route
            var route = Path()
            route.move(to: CGPoint(x: size.width * 0.39, y: size.height * 0.98))
            route.addLine(to: CGPoint(x: size.width * 0.385, y: size.height * 0.69))
            route.addLine(to: CGPoint(x: size.width * 0.7, y: size.height * 0.7))
            route.addLine(to: CGPoint(x: size.width * 0.7, y: size.height * 0.3))
            let routeColor = Color(hex: settings.routeHex)
            context.stroke(route, with: .color(Color(hex: HexColor.darker(settings.routeHex, by: 0.6))),
                           style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            context.stroke(route, with: .color(routeColor), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            // Standort-Pfeil
            let center = CGPoint(x: size.width * 0.385, y: size.height * 0.82)
            let r: CGFloat = 13
            let lightPuck = HexColor.isLight(settings.puckHex)
            context.fill(Path(ellipseIn: CGRect(x: center.x - r - 3, y: center.y - r - 3, width: 2 * r + 6, height: 2 * r + 6)),
                         with: .color(lightPuck ? Color(hex: 0x333333) : .white))
            context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)), with: .color(Color(hex: settings.puckHex)))
            var arrow = Path()
            arrow.move(to: CGPoint(x: center.x, y: center.y - 8))
            arrow.addLine(to: CGPoint(x: center.x + 6, y: center.y + 7))
            arrow.addLine(to: CGPoint(x: center.x, y: center.y + 3))
            arrow.addLine(to: CGPoint(x: center.x - 6, y: center.y + 7))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(Color(hex: HexColor.contrastText(on: settings.puckHex))))
        }
    }
}

// MARK: - Navigation

private struct NavigationSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    private var avoidSummary: String {
        var parts: [String] = []
        if settings.avoidTolls { parts.append(String(localized: "Maut")) }
        if settings.avoidMotorways { parts.append(String(localized: "Autobahn")) }
        if settings.avoidFerries { parts.append(String(localized: "Fähren")) }
        return parts.isEmpty ? String(localized: "Aus") : parts.joined(separator: ", ")
    }

    var body: some View {
        Form {
            Section {
                NavigationLink { RouteSettingsPage() } label: {
                    SettingsRow(title: "Route", symbol: "signpost.right.and.left.fill", color: .blue, value: settings.routingProfile.label)
                }
                NavigationLink { AvoidSettingsPage() } label: {
                    SettingsRow(title: "Route meiden", symbol: "arrow.triangle.branch", color: .teal, value: avoidSummary)
                }
                NavigationLink { VehicleSettingsPage() } label: {
                    SettingsRow(title: "Fahrzeugprofil", symbol: "box.truck.fill", color: .orange,
                                value: settings.vehicleProfile ? String(localized: "An") : String(localized: "Aus"))
                }
                NavigationLink { FuelCostSettingsPage() } label: {
                    SettingsRow(title: "Spritkosten", symbol: "eurosign.circle.fill", color: .green,
                                value: settings.fuelCostEnabled ? String(localized: "An") : String(localized: "Aus"))
                }
                NavigationLink { DemoSettingsPage() } label: {
                    SettingsRow(title: "Probefahrt", symbol: "play.rectangle.fill", color: .purple,
                                value: settings.demoDrive ? String(localized: "An") : String(localized: "Aus"))
                }
            } header: {
                Text("Planung")
            }
            Section {
                NavigationLink { NavDisplaySettingsPage() } label: {
                    SettingsRow(title: "Anzeige", symbol: "rectangle.on.rectangle", color: .indigo)
                }
                NavigationLink { NavGuidanceSettingsPage() } label: {
                    SettingsRow(title: "Führung", symbol: "arrow.turn.up.right", color: .orange)
                }
                NavigationLink { NavWarningsSettingsPage() } label: {
                    SettingsRow(title: "Warnungen", symbol: "exclamationmark.triangle.fill", color: .yellow)
                }
                NavigationLink { TrafficSettingsPage() } label: {
                    SettingsRow(title: "Verkehrslage", symbol: "car.2.fill", color: .red,
                                value: settings.trafficAnyEnabled ? String(localized: "An") : String(localized: "Aus"))
                }
                NavigationLink { LockScreenSettingsPage() } label: {
                    SettingsRow(title: "Sperrbildschirm & Siri", symbol: "lock.iphone", color: .purple)
                }
                // Nur auf iPhones mit Dynamic Island; sonst bleibt die Live-Aktivität auf dem Sperrbildschirm
                // (Schalter unter „Sperrbildschirm & Siri“).
                if DeviceInfo.hasDynamicIsland {
                    NavigationLink { DynamicIslandSettingsPage() } label: {
                        SettingsRow(title: "Dynamic Island", symbol: "capsule.fill", color: .black,
                                    value: settings.liveActivityEnabled ? String(localized: "An") : String(localized: "Aus"))
                    }
                }
            } header: {
                Text("Während der Fahrt")
            }
            Section {
                NavigationLink { GuideSettingsPage() } label: {
                    SettingsRow(title: "Reiseführer", symbol: "headphones", color: .orange,
                                value: settings.travelGuide ? String(localized: "An") : String(localized: "Aus"))
                }
                NavigationLink { LongTripSettingsPage() } label: {
                    SettingsRow(title: "Grenzen, Planer & Andenken", symbol: "suitcase.fill", color: .teal)
                }
            } header: {
                Text("Lange Fahrt")
            }
            Section {
                NavigationLink { ParkingTripsSettingsPage() } label: {
                    SettingsRow(title: "Parken & Fahrtenbuch", symbol: "car.fill", color: .brown)
                }
                NavigationLink { OfflineRoutingSettingsPage() } label: {
                    SettingsRow(title: "Offline-Routing", symbol: "point.3.connected.trianglepath.dotted", color: .gray,
                                value: settings.offlineRoadSource.label)
                }
            } header: {
                Text("Mehr")
            }
        }
        .navigationTitle("Navigation")
    }
}

private struct RouteSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var habitCount = 0

    var body: some View {
        Form {
            Section {
                Picker(selection: $settings.routingProfile) {
                    ForEach(RoutingProfile.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                } label: {
                    SettingsRow(title: "Standard-Profil", symbol: settings.routingProfile.symbol, color: .blue)
                }
                SettingToggle("Alternativrouten anbieten", symbol: "arrow.triangle.branch", color: .teal, isOn: $settings.alternativeRoutes)
                SettingToggle("Routenvorschau", symbol: "list.bullet.rectangle.fill", color: .indigo, isOn: $settings.routePreviewEnabled)
                SettingToggle("Wetter auf der Route", symbol: "cloud.sun.fill", color: .cyan, isOn: $settings.routeWeather)
                SettingToggle("Wetter-Knopf auf der Karte", symbol: "cloud.sun.rain.fill", color: .blue, isOn: $settings.weatherButton)
                SettingToggle("„Route offline sichern“", symbol: "arrow.down.circle.fill", color: .purple, isOn: $settings.routeOffline)
                SettingToggle("„Ankommen um …“", symbol: "alarm.fill", color: .orange, isOn: $settings.arrivalPlanner)
                SettingToggle("Termine aus dem Kalender", symbol: "calendar", color: .red, isOn: $settings.calendarTrips)
                SettingToggle("GPX-Spur auf der Karte", symbol: "point.topleft.down.curvedto.point.bottomright.up", color: .orange, isOn: $settings.showTourTrack)
            } header: {
                Text("Route")
            } footer: {
                Text("Routenvorschau: Anweisungsliste und Höhenprofil vor dem Start. Wetter: Vorhersage für die Durchfahrtszeit (Open-Meteo) — am Ziel und erster Regen unterwegs. GPX-Spur: Originalspur einer importierten Tour gestrichelt (Touren: Favoriten & Routen → „GPX-Tour importieren“). Route offline sichern (Routen-Panel → „Mehr“): Karte, Suche und Straßennetz in einem 4 km breiten Streifen entlang der Route laden — für Funklöcher und Ausland; erscheint unter Offline-Karten. Ankommen um: Losfahrzeit aus Wunsch-Ankunft, Fahrzeit und Puffer, mit Erinnerung (Tippen startet die Navigation). Kalender: Termine mit Ort der nächsten 48 Stunden in „Favoriten & Routen“ und „Ankommen um …“.")
            }
            Section {
                SettingToggle("„Zurück zum Start“ anbieten", symbol: "arrow.uturn.backward.circle.fill", color: .blue, isOn: $settings.returnTripChip)
                SettingToggle("„Reihenfolge optimieren“", symbol: "wand.and.stars", color: .purple, isOn: $settings.optimizeStopsButton)
                SettingToggle("Nach Umsortieren neu berechnen", symbol: "arrow.up.arrow.down", color: .orange, isOn: $settings.recalcAfterReorder)
            } header: {
                Text("Ziele & Zwischenstopps")
            } footer: {
                Text("Zurück zum Start: Nach einer Fahrt steht bis zu 24 Stunden lang unter der Suchleiste ein Knopf, der dich mit einem Tipp zum Startpunkt zurückbringt (auch per Siri: „LumoGo zurück zum Start“). Reihenfolge optimieren: Ab zwei Zwischenstopps bringt ein Tipp die Stopps in die kürzeste Reihenfolge, das Ziel bleibt zuletzt; geht auch mit sehr vielen Stopps und ohne Internet (dann grob nach Luftlinie). Umsortieren: Ziele mit dem Griff rechts verschieben, die Route wird danach gleich neu berechnet.")
            }
            Section {
                Picker(selection: $settings.alongRouteKm) {
                    ForEach([25, 50, 100, 200], id: \.self) { Text("\($0) km").tag($0) }
                } label: {
                    SettingsRow(title: "Voraus suchen", symbol: "magnifyingglass", color: .blue)
                }
                Picker(selection: $settings.alongRouteCorridor) {
                    ForEach([300, 600, 1000, 2000], id: \.self) { Text($0 >= 1000 ? "\($0 / 1000) km" : "\($0) m").tag($0) }
                } label: {
                    SettingsRow(title: "Neben der Route", symbol: "arrow.left.and.right", color: .teal)
                }
            } header: {
                Text("Auf der Route suchen")
            } footer: {
                Text("Lupe in der Navi-Leiste bzw. „Auf der Route“ vor dem Start: Tankstellen, Rastplätze, Supermärkte, Toiletten, Essen, Parken, Ladesäulen entlang der Strecke — mit Umweg in Minuten; Antippen fügt einen Zwischenstopp ein. Größere Bereiche dauern länger.")
            }
            Section {
                SettingToggle("Meine Strecken lernen", symbol: "brain.head.profile", color: .purple, isOn: $settings.learnRoutes)
                SettingToggle("Kürzere Strecke bevorzugen", symbol: "arrow.triangle.swap", color: .teal, isOn: $settings.preferShorterRoute)
                Button(role: .destructive) {
                    RouteHabitStore.clear()
                    habitCount = 0
                } label: {
                    SettingsRow(title: "Gelernte Strecken löschen", symbol: "trash.fill", color: .red, value: "\(habitCount)")
                        .foregroundStyle(.red)
                }
                .disabled(habitCount == 0)
            } header: {
                Text("Gewohnte Strecken")
            } footer: {
                Text("Lernen: Fährst du von ungefähr demselben Start zum selben Ziel mindestens zweimal gleich (und öfter als anders), schlägt LumoGo diese Strecke zuerst vor — auch wenn die Berechnung eine andere für besser hält. Gelernt wird nur bei Ankunft, mit dem Auto und bei einem Ziel ohne Zwischenstopp; alles bleibt auf dem Gerät. Kürzere Strecke: bei Alternativrouten die kürzeste wählen, wenn sie höchstens etwa 12 % länger dauert.")
            }
        }
        .onAppear { habitCount = RouteHabitStore.count }
        .navigationTitle("Route")
    }
}

private struct VehicleSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Fahrzeugmaße beachten", symbol: "box.truck.fill", color: .orange, isOn: $settings.vehicleProfile)
                if settings.vehicleProfile {
                    row("Höhe", $settings.vehicleHeight, 1.5...4.5, 0.05, "m")
                    row("Breite", $settings.vehicleWidth, 1.5...3.0, 0.05, "m")
                    row("Länge", $settings.vehicleLength, 3...19, 0.25, "m")
                    row("Gewicht", $settings.vehicleWeight, 1...40, 0.25, "t")
                }
            } footer: {
                Text("Für Wohnmobil, Transporter oder Anhänger: Die Route umfährt zu niedrige Brücken und zu enge Stellen, über 3,5 t auch Straßen mit Längen-, Gewichts- und Lkw-Beschränkung. Nur Profil Auto und nur online (Valhalla, FOSSGIS). Grundlage ist OpenStreetMap, dort fehlen Angaben. Verlass dich nie allein darauf: Es gelten immer die Schilder. Ging die Prüfung nicht, warnt LumoGo.")
            }
        }
        .navigationTitle("Fahrzeugprofil")
    }

    private func row(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ unit: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(title)
                Spacer()
                Text(verbatim: "\(FormatUtils.decimal(value.wrappedValue, digits: 2)) \(unit)").foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}

private struct AvoidSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.openURL) private var openURL

    private var hasKey: Bool { !settings.orsKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Form {
            Section {
                SettingToggle("Maut meiden", symbol: "eurosign.circle.fill", color: .orange, isOn: $settings.avoidTolls)
                SettingToggle("Autobahn meiden", symbol: "road.lanes", color: .blue, isOn: $settings.avoidMotorways)
                SettingToggle("Fähren meiden", symbol: "ferry.fill", color: .teal, isOn: $settings.avoidFerries)
            } header: {
                Text("Route meiden")
            }
            Section {
                HStack(spacing: 12) {
                    SettingsIcon(symbol: "key.fill", color: .teal)
                    TextField("OpenRouteService-Schlüssel (kostenlos)", text: $settings.orsKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                    if hasKey {
                        Button { settings.orsKey = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !hasKey {
                    Button { openURL(OpenRouteServiceClient.signupURL) } label: {
                        Label("Kostenlosen Schlüssel holen", systemImage: "arrow.up.right.square")
                    }
                }
            } header: {
                Text(verbatim: "OpenRouteService")
            } footer: {
                Text("Nur Profil Auto und nur online. Den Streckenverlauf liefert OpenRouteService (mit eigenem, kostenlosem Schlüssel, bis 2000 Routen am Tag) oder ohne Schlüssel der Valhalla-Server (FOSSGIS); die Abbiegehinweise berechnet wie gewohnt OSRM. Lässt sich Maut oder eine Fähre nicht umgehen, sagt die App es. Ohne Internet (Offline-Routing) wird „Meiden“ nicht berücksichtigt. Auf langen Strecken kann die Route stellenweise vom Idealverlauf abweichen. GPX-Touren sind ausgenommen. Auch im Routen-Panel unter dem Profil umschaltbar.")
            }
            Section {
            } footer: {
                Text("Streckenverlauf beim Meiden: © openrouteservice.org by HeiGIT bzw. Valhalla (FOSSGIS) · Kartendaten © OpenStreetMap-Mitwirkende")
            }
        }
        .navigationTitle("Route meiden")
    }
}

private struct FuelCostSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel

    /** Ändert sich Schlüssel, Sorte oder Art, wird der Preis neu geholt. */
    private var priceSignature: [String] {
        [settings.tankerkoenigKey, settings.fuelType.rawValue, "\(settings.fuelPriceNearest)", "\(settings.fuelCostEnabled)"]
    }

    var body: some View {
        Form {
            Section {
                SettingToggle("Spritkosten anzeigen", symbol: "eurosign.circle.fill", color: .green, isOn: $settings.fuelCostEnabled)
                if settings.fuelCostEnabled {
                    Stepper(value: $settings.fuelConsumption, in: 2...25, step: 0.5) {
                        SettingsRow(title: "Verbrauch", symbol: "drop.fill", color: .orange,
                                    value: String(localized: "\(FormatUtils.decimal(settings.fuelConsumption, digits: 1)) l/100 km"))
                    }
                    if model.usesTankerkoenig {
                        SettingToggle("Preis der nächsten Tankstelle", symbol: "mappin.and.ellipse", color: .red, isOn: $settings.fuelPriceNearest)
                        tankerkoenigPrice
                    } else {
                        Stepper(value: $settings.fuelPriceManual, in: 0.5...4, step: 0.05) {
                            SettingsRow(title: "Literpreis", symbol: "fuelpump.fill", color: .blue,
                                        value: FormatUtils.decimal(settings.fuelPriceManual, digits: 2) + " €")
                        }
                    }
                }
            } header: {
                Text("Spritkosten")
            } footer: {
                Text("Geschätzte Kosten je Route (Profil Auto) und im Fahrtenbuch: Strecke × Verbrauch × Literpreis. Der Literpreis kommt von Tankerkönig: von der nächsten offenen Tankstelle oder, ausgeschaltet, als Durchschnitt in der Nähe. Dafür brauchst du unten bei „Spritpreise“ den kostenlosen Schlüssel; nur ohne Schlüssel gilt der selbst eingestellte Preis. Ohne Netz zählt der zuletzt geladene.")
            }
            FuelPriceSection()
        }
        .navigationTitle("Spritkosten")
        .task(id: priceSignature) {
            // Kurz warten, damit beim Eintippen des Schlüssels nicht jeder Buchstabe fragt.
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { model.updateFuelPrice() }
        }
    }

    private var tankerkoenigPrice: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let price = model.fuelPrice, price.fuel == settings.fuelType {
                SettingsRow(title: "Literpreis", symbol: "fuelpump.fill", color: .blue, value: FormatUtils.decimal(price.price, digits: 3) + " €")
                Text(verbatim: "\(price.sourceText) · \(Fmt.smart(price.date))").font(.caption).foregroundStyle(.secondary)
            } else {
                SettingsRow(title: "Literpreis", symbol: "fuelpump.fill", color: .blue, value: L("wird geladen …"))
            }
        }
    }
}

private struct NavDisplaySettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Display bleibt an", symbol: "sun.max.fill", color: .yellow, isOn: $settings.keepScreenOn)
                SettingToggle("Zoom passt sich dem Tempo an", symbol: "plus.magnifyingglass", color: .green, isOn: $settings.autoZoom)
                SettingToggle("Pfeil flüssig bewegen", symbol: "hare.fill", color: .mint, isOn: $settings.smoothPuck)
                SettingToggle("Pfeil unten im Bild", symbol: "arrow.down.to.line", color: .cyan, isOn: $settings.navPuckLow)
                SettingToggle("Straßenname unten anzeigen", symbol: "signpost.right.fill", color: .green, isOn: $settings.showRoadName)
                SettingToggle("Straßenname auch ohne Navigation", symbol: "signpost.right", color: .green, isOn: $settings.roadNameFreeMode)
                SettingToggle("Abbiegepfeil auf der Karte", symbol: "arrow.turn.up.right", color: .gray, isOn: $settings.maneuverArrow)
                SettingToggle("Autobahn-Leiste", symbol: "road.lanes", color: .blue, isOn: $settings.motorwayBar)
            } header: {
                Text("Während der Navigation")
            } footer: {
                Text("Pfeil flüssig: gleitet zwischen den GPS-Punkten, statt zu springen; die Karte fährt gleichmäßig mit. Pfeil unten: mehr Strecke voraus im Blick (wie Google Maps). Straßenname ohne Navigation: unten zwischen den Knöpfen, solange die Karte dir folgt (kommt mit dem Einrasten auf die Straße, offline aus den Routing-Daten). Abbiegepfeil: weißer Pfeil auf der Straße am nächsten Manöver. Autobahn-Leiste: auf der Autobahn die nächsten Ausfahrten und Rastanlagen mit Entfernung, deine Ausfahrt hervorgehoben (OpenStreetMap, nur online berechnete Auto-Routen).")
            }
            Section {
                SettingToggle("Rast- und Tanksymbole links", symbol: "fuelpump.fill", color: .blue, isOn: $settings.restAreaPanel)
            } header: {
                Text("Rasten & Tanken")
            } footer: {
                Text("Links über dem Tempo stehen kleine Symbole, darunter die Entfernung: auf der Autobahn eine Bank für die nächsten Raststätten und Parkplätze, auf allen anderen Straßen eine Zapfsäule für die nächste Tankstelle an der Route (OpenStreetMap, nur online berechnete Auto-Routen). Die Autobahn-Leiste oben zeigt dann nur Ausfahrten und Kreuze.")
            }
            Section {
                SettingToggle("Head-up-Anzeige spiegeln", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down", color: .indigo, isOn: $settings.headUpMirror)
            } header: {
                Text("Head-up-Anzeige")
            } footer: {
                Text("Während der Navigation öffnet der Knopf rechts eine schwarze Anzeige mit Pfeil, Entfernung und Tempo. Nachts das iPhone flach aufs Armaturenbrett legen (Oberkante zur Scheibe): Gespiegelt ist die Spiegelung in der Windschutzscheibe richtig herum lesbar. Antippen zeigt die Knöpfe.")
            }
        }
        .navigationTitle("Anzeige")
    }
}

private struct NavGuidanceSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Fahrstreifen-Empfehlung", symbol: "arrow.up.and.down.and.arrow.left.and.right", color: .blue, isOn: $settings.laneGuidance)
                SettingToggle("Automatisch neu berechnen", symbol: "arrow.clockwise", color: .orange, isOn: $settings.autoReroute)
                SettingToggle("Kreuzungsansicht", symbol: "arrow.triangle.branch", color: .indigo, isOn: $settings.junctionView)
                SettingToggle("Tunnel-Modus", symbol: "location.slash.fill", color: .brown, isOn: $settings.tunnelMode)
            } header: {
                Text("Führung")
            } footer: {
                Text("Neu berechnen: Weicht man mehr als 50 m von der Route ab, wird automatisch eine neue Route gesucht. Kreuzungsansicht: vor Ausfahrten, Gabelungen, Kreisverkehren und Stellen mit Fahrstreifen-Wahl zoomt die Karte heran, die Fahrstreifen werden groß gezeigt, ein Balken zählt bis zum Abbiegen herunter. Tunnel-Modus: Fällt das GPS aus (Tunnel), läuft der Pfeil mit dem letzten Tempo auf der Route weiter, bis wieder Empfang da ist.")
            }
            Section {
                SettingToggle("Spur vor der Ausfahrt ansagen", symbol: "arrow.up.right.circle.fill", color: .blue, isOn: $settings.exitLaneHint)
            } header: {
                Text("Autobahn")
            } footer: {
                Text("Vor deiner Ausfahrt sagt die App einmal etwa 1,5 km vorher und einmal kurz davor, auf welche Seite du dich einordnen sollst („Bald Ausfahrt 78 – bitte rechts einordnen“). Nur mit online berechneten Auto-Routen.")
            }
            Section {
                SettingToggle("Kehrtwende erlauben", symbol: "arrow.uturn.left", color: .red, isOn: $settings.rerouteUTurn)
            } header: {
                Text("Neuberechnung")
            } footer: {
                Text("Kehrtwende erlauben: Aus = nach dem Abweichen führt die neue Route in Fahrtrichtung weiter, ohne gleich zu wenden. Das gilt nur bei verlässlichem GPS-Kurs; ist wirklich nur ein Wenden möglich, wird trotzdem gewendet.")
            }
        }
        .navigationTitle("Führung")
    }
}

private struct NavWarningsSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Gefahrenstellen", symbol: "exclamationmark.triangle.fill", color: .yellow, isOn: $settings.hazardWarnings)
                SettingToggle("Blitzer-Warnung", symbol: "camera.fill", color: .gray, isOn: $settings.speedCameraWarnings)
                SettingToggle("Scharfe Kurven ansagen", symbol: "arrow.turn.up.right", color: .red, isOn: $settings.curveWarnings)
            } header: {
                Text("Warnungen")
            } footer: {
                Text("Gefahrenstellen: Bahnübergänge, Bodenschwellen, Gefahrzeichen (Wildwechsel, Steinschlag …) und Schulen/Kindergärten (werktags 6–18 Uhr) aus OpenStreetMap — gelbes Schild und Ansage vorher (nur online berechnete Auto-Routen). Blitzer-Warnung: feste Messstellen aus OpenStreetMap (nur wo eingetragen, nicht vollständig, keine mobilen) mit Symbol und Ansage — bitte die Rechtslage beachten: In Deutschland, der Schweiz und anderen Ländern ist die Warnung vor Messstellen für Fahrer verboten; deshalb standardmäßig aus. Scharfe Kurven: aus dem Routenverlauf erkannt, Ansage ab 50 km/h.")
            }
            Section {
                SettingToggle("Falschfahrer-Warnung", symbol: "minus.circle.fill", color: .red, isOn: $settings.wrongWayWarning)
            } footer: {
                Text("Fährst du auf einer Autobahn oder Einbahnstraße gegen die Richtung, warnt LumoGo groß und laut, auch ohne Navigation und bei ausgeschalteter Sprache. Braucht Internet und gutes GPS. Nur Profil Auto. Die Daten aus OpenStreetMap können falsch oder veraltet sein: Eine Warnung kann ausbleiben oder unnötig kommen.")
            }
            Section {
                Picker(selection: $settings.breakReminderMinutes) {
                    Text("Aus").tag(0)
                    ForEach([60, 90, 120, 150, 180, 240], id: \.self) { minutes in
                        Text(minutes % 60 == 0 ? String(localized: "\(minutes / 60) Std") : String(localized: "\(minutes / 60) Std \(minutes % 60) Min")).tag(minutes)
                    }
                } label: {
                    SettingsRow(title: "Pause empfehlen nach", symbol: "cup.and.saucer.fill", color: .brown)
                }
            } header: {
                Text("Pausen")
            } footer: {
                Text("Nach der eingestellten reinen Fahrzeit kommt eine Ansage mit der nächsten Rastmöglichkeit auf der Autobahn (falls bekannt). Steht das Auto länger als 15 Minuten, beginnt die Zählung neu.")
            }
            Section {
                SettingToggle("Blendung durch tiefe Sonne", symbol: "sun.max.fill", color: .orange, isOn: $settings.sunGlareWarning)
            } header: {
                Text("Sonne")
            } footer: {
                Text("Steht die Sonne tief (unter 15°) in Fahrtrichtung, erscheint ein Hinweis, und eine Ansage warnt (höchstens alle 20 Minuten). Berechnet aus Uhrzeit, Ort und Routenverlauf, geht auch offline; meldet das Routen-Wetter bedeckten Himmel oder Regen, kommt keine Warnung.")
            }
            RescueLaneSettingsSection()
            Section {
                NavigationLink { WeatherWarningSettingsPage() } label: {
                    SettingsRow(title: "Unwetter", symbol: "cloud.bolt.rain.fill", color: .indigo,
                                value: settings.weatherWarnings ? String(localized: "An") : String(localized: "Aus"))
                }
            }
        }
        .navigationTitle("Warnungen")
    }
}

/** Verkehrslage der Autobahn GmbH: jede Funktion einzeln schaltbar. */
private struct TrafficSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel

    /** Ändert sich einer der Schalter, lädt die App die Meldungen für die aktuelle Route neu. */
    private var signature: [Bool] {
        [settings.trafficJams, settings.trafficClosures, settings.trafficRoadworks, settings.trafficVoice, settings.trafficDelayEta,
         settings.trafficOnMap, settings.trafficRoutePanel, settings.trafficDetour, settings.trafficChargers, settings.trafficParking,
         settings.trafficJamDetour]
    }

    var body: some View {
        Form {
            Section {
                SettingToggle("Stau & Unfälle", symbol: "car.2.fill", color: .red, isOn: $settings.trafficJams)
                SettingToggle("Sperrungen", symbol: "nosign", color: Color(red: 0.45, green: 0.05, blue: 0.05), isOn: $settings.trafficClosures)
                SettingToggle("Baustellen", symbol: "hammer.fill", color: .orange, isOn: $settings.trafficRoadworks)
                SettingToggle("Meldungen ansagen", symbol: "speaker.wave.2.fill", color: .blue, isOn: $settings.trafficVoice)
            } header: {
                Text("Auf der Route")
            } footer: {
                Text("Liegt eine Meldung auf deiner Route, erscheint etwa 3 km vorher ein Hinweis in der Navi-Leiste, bei Staus mit dem gemeldeten Zeitverlust. Die Ansage kommt etwa eine Minute vorher. Gilt nur in der Fahrtrichtung, in der du unterwegs bist.")
            }
            Section {
                SettingToggle("Verzögerung in Ankunftszeit", symbol: "clock.badge.exclamationmark", color: .orange, isOn: $settings.trafficDelayEta)
                SettingToggle("Verkehrslage vor dem Start", symbol: "list.bullet.rectangle", color: .indigo, isOn: $settings.trafficRoutePanel)
                SettingToggle("„Sperrung umfahren“ anbieten", symbol: "arrow.triangle.turn.up.right.diamond.fill", color: .teal, isOn: $settings.trafficDetour)
            } header: {
                Text("Planung")
            } footer: {
                Text("Verzögerung: Der gemeldete Reisezeitverlust der Staus vor dir wird auf die Ankunftszeit aufgeschlagen. Verkehrslage vor dem Start: Im Routen-Panel steht, wie viele Staus, Sperrungen und Baustellen auf der Route liegen; antippen zeigt die Liste. Sperrung umfahren: Liegt eine Vollsperrung auf der Route, kann die Route darum herum neu berechnet werden.")
            }
            Section {
                SettingToggle("Stau-Umfahrung vorschlagen", symbol: "arrow.triangle.turn.up.right.diamond.fill", color: .red, isOn: $settings.trafficJamDetour)
                if settings.trafficJamDetour {
                    Picker(selection: $settings.trafficJamDetourMinutes) {
                        ForEach([3, 5, 10, 15, 20], id: \.self) { Text("\($0) min").tag($0) }
                    } label: {
                        SettingsRow(title: "Mindestens sparen", symbol: "timer", color: .orange)
                    }
                    SettingToggle("Ohne Nachfrage übernehmen", symbol: "bolt.fill", color: .yellow, isOn: $settings.trafficJamDetourAuto)
                }
            } header: {
                Text("Stau-Umfahrung")
            } footer: {
                Text("Liegt während der Fahrt ein Stau mit gemeldetem Zeitverlust vor dir, rechnet LumoGo eine Route an ihm vorbei. Spart sie mindestens die eingestellte Zeit, erscheint „Umfahrung spart … min“ mit Übernehmen/Nein und eine Ansage; der Vorschlag verschwindet nach 90 Sekunden. Ohne Nachfrage: Die Umfahrung wird gleich übernommen. Per Siri: „LumoGo Stau umfahren“.")
            }
            Section {
                SettingToggle("Meldungen auf der Karte", symbol: "map.fill", color: .green, isOn: $settings.trafficOnMap)
                SettingToggle("Ladesäulen an der Autobahn", symbol: "bolt.car.fill", color: .green, isOn: $settings.trafficChargers)
                SettingToggle("Rast- und Lkw-Parkplätze", symbol: "parkingsign", color: .blue, isOn: $settings.trafficParking)
            } header: {
                Text("Karte")
            } footer: {
                Text("Zeigt Staus (rot), stockenden Verkehr (orange), Sperrungen (dunkelrot) und Baustellen (gestrichelt) auf den Autobahnen deiner Route, in beiden Richtungen. Antippen zeigt die Meldung.\n\nDaten: Autobahn GmbH des Bundes (verkehr.autobahn.de), kostenlos und ohne Anmeldung. Nur deutsche Autobahnen, nur mit Profil Auto und Internet. Es gibt keine Live-Geschwindigkeit auf allen Straßen; die Route selbst wird weiterhin ohne Verkehr berechnet. Während der Fahrt wird alle 5 Minuten aktualisiert.")
            }
        }
        .navigationTitle("Verkehrslage")
        .onChange(of: signature) { _ in model.trafficSettingsChanged() }
    }
}

private struct DynamicIslandSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                HStack {
                    Label("Dein iPhone", systemImage: "iphone")
                    Spacer()
                    Text(verbatim: DeviceInfo.modelName).foregroundStyle(.secondary)
                }
                SettingToggle("Sperrbildschirm & Dynamic Island", symbol: "lock.iphone", color: .indigo, isOn: $settings.liveActivityEnabled)
            } footer: {
                Text("Während der Navigation zeigt die Dynamic Island (iPhone 14 Pro und neuer) links den Abbiege-Pfeil und rechts die Entfernung; lange drücken zieht sie auf. Ohne Dynamic Island erscheint dasselbe auf dem Sperrbildschirm. Braucht in den iPhone-Einstellungen → LumoGo „Live-Aktivitäten“.")
            }
            if settings.liveActivityEnabled {
                Section {
                    SettingToggle("Fortschrittsbalken der Strecke", symbol: "chart.bar.fill", color: .cyan, isOn: $settings.islandProgress)
                    SettingToggle("Tempolimit", symbol: "gauge.medium", color: .red, isOn: $settings.islandSpeedLimit)
                    SettingToggle("Ausfahrt im Kreisverkehr", symbol: "arrow.triangle.2.circlepath", color: .orange, isOn: $settings.islandRoundaboutExit)
                } header: {
                    Text("Aufgezogene Dynamic Island")
                } footer: {
                    Text("Änderungen gelten ab der nächsten Aktualisierung während der Fahrt.")
                }
            }
        }
        .navigationTitle("Dynamic Island")
    }
}

private struct LockScreenSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Sperrbildschirm & Dynamic Island", symbol: "lock.iphone", color: .indigo, isOn: $settings.liveActivityEnabled)
                SettingToggle("Navigations-Widget", symbol: "rectangle.3.group.fill", color: .purple, isOn: $settings.navWidgetEnabled)
                SettingToggle("Erinnern, wenn sich die geteilte Ankunft verschiebt", symbol: "clock.badge.exclamationmark", color: .teal, isOn: $settings.etaSharePrompt)
            } header: {
                Text("Sperrbildschirm & Widget")
            } footer: {
                Text("Sperrbildschirm: nächstes Abbiegen, Entfernung und Ankunft ohne Entsperren — braucht in den iPhone-Einstellungen → LumoGo „Live-Aktivitäten“. Navigations-Widget (Ersatz für Bild-im-Bild): Homescreen lange drücken → „+“ → LumoGo → „LumoGo Navigation“ (klein, mittel, groß); zeigt Abbiegen, Ankunft und eine schematische Route, iOS aktualisiert es etwa alle 10 Sekunden. Ankunft teilen: Knopf in der unteren Navi-Leiste; verschiebt sich die Ankunft danach um mehr als 5 Minuten, erscheint „Neu teilen“.")
            }
            Section {
                Picker(selection: $settings.lockScreenMode) {
                    ForEach(LockScreenMode.allCases, id: \.self) { Text($0.label).tag($0) }
                } label: {
                    SettingsRow(title: "Zusätzlich auf dem Sperrbildschirm", symbol: "bell.badge.fill", color: .red)
                }
            } footer: {
                Text("Mitteilung: kommt nur, wenn eine Abbiegung bevorsteht (ab 1 km), und wird bei jedem neuen Hinweis ersetzt; auf langen Geraden kommt nichts. Der Bildschirm geht dabei kurz an. Wie Musik-Player: Pfeil und Entfernung im Player-Feld, weckt den Bildschirm nicht — läuft beim Losfahren schon Musik, kommt stattdessen die Mitteilung (sonst würde die Musik angehalten).")
            }
            Section {
                Picker(selection: $settings.restScreenSeconds) {
                    Text("Aus").tag(0)
                    ForEach([10, 20, 30, 60], id: \.self) { Text(L("%lld s", $0)).tag($0) }
                } label: {
                    SettingsRow(title: "Ruhe-Bildschirm nach", symbol: "moon.fill", color: .indigo)
                }
                SettingToggle("Nach dem Entsperren zeigen", symbol: "lock.open.fill", color: .gray, isOn: $settings.restScreenOnUnlock)
            } header: {
                Text("Ruhe-Bildschirm")
            } footer: {
                Text("Vollbild-Navi wie bei Apple Karten: schwarzer Bildschirm mit großem Pfeil, Entfernung, Straße und Tempo, gedimmt; kurz vor dem Abbiegen wird er hell. Erscheint, wenn du während der Navigation eine Weile nichts antippst, und nach dem Entsperren. Antippen bringt die Karte zurück.")
            }
            Section {
                Label("„Hey Siri, mit LumoGo nach Hause“", systemImage: "house.fill")
                Label("„Navigiere mit LumoGo zu <Favorit>“", systemImage: "star.fill")
                Label("„Tankstellen in der Nähe mit LumoGo“", systemImage: "fuelpump.fill")
                Label("„Markiere mit LumoGo Blitzer“", systemImage: "mappin.and.ellipse")
                Label("„Wie geht es weiter mit LumoGo“", systemImage: "arrow.turn.up.right")
                Label("„Beende die Navigation mit LumoGo“", systemImage: "xmark.circle.fill")
            } header: {
                Text("Siri & Widget")
            } footer: {
                Text("Funktioniert ohne Einrichtung, auch in der Kurzbefehle-App. Widget: Homescreen lange drücken → „+“ → LumoGo (auch für den Sperrbildschirm). „Nach Hause“ braucht ein gespeichertes Zuhause in den Favoriten.")
            }
        }
        .navigationTitle("Sperrbildschirm & Siri")
    }
}

private struct ParkingTripsSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Parkplatz merken", symbol: "car.fill", color: .blue, isOn: $settings.parkingMemory)
            } header: {
                Text("Parken")
            } footer: {
                Text("Kommst du mit dem Auto am Ziel an (oder beendest die Navigation kurz davor), merkt sich LumoGo, wo es steht: Auto-Symbol auf der Karte und Auto-Knopf links — mit Adresse, Notiz, Parkzeit-Erinnerung und „Zu Fuß hinführen“.")
            }
            Section {
                SettingToggle("Fußweg zum Auto einrechnen", symbol: "figure.walk", color: .green, isOn: $settings.parkingTimerWalk)
                SettingToggle("Restzeit auf der Karte", symbol: "timer", color: .orange, isOn: $settings.parkingTimerOnMap)
            } header: {
                Text("Parkuhr")
            } footer: {
                Text("Die Parkuhr stellst du im Blatt „Mein Auto“: mit Parkschein oder Parkscheibe. Mit Fußweg erinnert LumoGo umso früher, je weiter du vom Auto weg bist.")
            }
            Section {
                SettingToggle("Parken am Ziel vorschlagen", symbol: "parkingsign.circle.fill", color: .blue, isOn: $settings.destinationParking)
            } footer: {
                Text("Etwa 1,5 km vor dem Ziel schlägt LumoGo Parkplätze und Parkhäuser in Laufweite vor. Nimmst du einen an, führt die Navigation dorthin und danach zu Fuß weiter. Freie Plätze und Preise sind nicht bekannt (OpenStreetMap, nur online).")
            }
            Section {
                SettingToggle("Strecke aufzeichnen", symbol: "point.topleft.down.curvedto.point.bottomright.up", color: .brown, isOn: $settings.recordTracks)
                SettingToggle("Tempo-Verlauf", symbol: "chart.xyaxis.line", color: .red, isOn: $settings.tripSpeedChart)
                SettingToggle("Jahresrückblick", symbol: "sparkles", color: .purple, isOn: $settings.yearReview)
            } header: {
                Text("Fahrtenbuch")
            } footer: {
                Text("Speichert bei Ankunft die gefahrene Strecke mit Ø- und Höchstgeschwindigkeit — im Fahrtenbuch mit Karte und als GPX-Datei teilbar.")
            }
            DrivingStyleSettingsSection()
        }
        .navigationTitle("Parken & Fahrtenbuch")
    }
}

/** Früher eigene Seite unter Navigation → Mehr; jetzt dieselbe Offline-Seite wie unter Karte. */
private struct OfflineRoutingSettingsPage: View {
    var body: some View { MapOfflineSettingsPage() }
}


// MARK: - Sprachausgabe

private struct VoiceSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel
    @State private var voices = SpeechService.voices()
    @State private var showVoiceHelp = false

    var body: some View {
        Form {
            Section {
                SettingToggle("Sprachansagen", symbol: "speaker.wave.2.fill", color: .orange, isOn: $settings.voiceEnabled)
            }
            Section {
                Picker(selection: $settings.voiceIdentifier) {
                    Text("Automatisch (beste verfügbare)").tag("")
                    ForEach(voices) { voice in
                        Text("\(voice.name) · \(voice.qualityLabel)").tag(voice.id)
                    }
                } label: {
                    SettingsRow(title: "Stimme", symbol: "person.wave.2.fill", color: .pink)
                }
                SliderRow(title: "Tempo", symbol: "speedometer", color: .blue, minIcon: "tortoise", maxIcon: "hare") {
                    Slider(value: $settings.speechRate, in: 0.4...0.62)
                }
                SliderRow(title: "Lautstärke", symbol: "speaker.fill", color: .gray, minIcon: "speaker.fill", maxIcon: "speaker.wave.3.fill") {
                    Slider(value: $settings.speechVolume, in: 0.2...1)
                }
                Button {
                    model.previewVoice()
                } label: {
                    Label("Probe anhören", systemImage: "play.circle.fill")
                }
                if settings.speechRate != SpeechService.defaultRate {
                    Button("Tempo zurücksetzen") { settings.speechRate = SpeechService.defaultRate }
                }
            } header: {
                Text("Stimme für die Navigation")
            } footer: {
                Text(voices.contains { $0.quality == .premium }
                     ? "Tipp: Premium-Stimmen klingen am natürlichsten."
                     : "Viel bessere Stimmen gibt es kostenlos: iPhone-Einstellungen → Bedienungshilfen → Gesprochene Inhalte → Stimmen → Deutsch → z.B. „Anna (Premium)“ oder „Helena (Premium)“ laden. Danach erscheinen sie hier.")
            }
            .disabled(!settings.voiceEnabled)
            Section {
                Picker(selection: $settings.storyVoiceIdentifier) {
                    Text("Wie Navigation").tag("")
                    ForEach(voices) { voice in
                        Text("\(voice.name) · \(voice.qualityLabel)").tag(voice.id)
                    }
                } label: {
                    SettingsRow(title: "Stimme", symbol: "headphones", color: .orange)
                }
                SliderRow(title: "Tempo", symbol: "speedometer", color: .blue, minIcon: "tortoise", maxIcon: "hare") {
                    Slider(value: $settings.storyRate, in: 0.4...0.62)
                }
                Button {
                    model.previewStoryVoice()
                } label: {
                    Label("Probe anhören", systemImage: "play.circle.fill")
                }
                if settings.storyRate != SpeechService.defaultStoryRate {
                    Button("Tempo zurücksetzen") { settings.storyRate = SpeechService.defaultStoryRate }
                }
            } header: {
                Text("Stimme für Geschichten")
            } footer: {
                Text("Geschichten aus dem Reiseführer können eine eigene Stimme und ein eigenes Tempo haben. Kommt eine Navi-Ansage, macht die Geschichte Pause und erzählt danach weiter.")
            }
            .disabled(!settings.voiceEnabled)
            Section {
                SettingToggle("Kurze Ansagen", symbol: "text.badge.minus", color: .green, isOn: $settings.shortAnnouncements)
                SettingToggle("Vorankündigungen", symbol: "megaphone.fill", color: .orange, isOn: $settings.preAnnouncements)
                SettingToggle("„Danach …“-Hinweise", symbol: "arrow.turn.down.right", color: .teal, isOn: $settings.chainAnnouncements)
                SettingToggle("Lautstärke passt sich dem Tempo an", symbol: "speaker.wave.3.fill", color: .blue, isOn: $settings.speedAdaptiveVolume)
            } header: {
                Text("Ansagen")
            } footer: {
                Text("Kurze Ansagen: „Jetzt links abbiegen“ statt ganzer Sätze mit Straßennamen. Vorankündigungen: in 1 km, 500 m und 200 m (auf der Autobahn 2 km, 1 km, 500 m). Lautstärke nach Tempo: in der Stadt etwas leiser, ab 100 km/h volle eingestellte Lautstärke — lauter als die iPhone-Lautstärke geht nicht.")
            }
            .disabled(!settings.voiceEnabled)
            Section {
                NavigationLink { CustomVoicePage() } label: {
                    SettingsRow(title: "Eigene Stimme aufnehmen", symbol: "mic.fill", color: .red,
                                value: settings.customVoice ? String(localized: "An") : String(localized: "Aus"))
                }
            } header: {
                Text("Eigene Stimme")
            } footer: {
                Text("Sprich die Ansagen selbst ein. Die Aufnahmen bleiben nur in der App gespeichert.")
            }
            Section {
                Button { showVoiceHelp = true } label: {
                    SettingsRow(title: "Weitere Stimmen hinzufügen", symbol: "plus.circle.fill", color: .green)
                }
                .foregroundStyle(.primary)
            } header: {
                Text("Weitere Stimmen")
            } footer: {
                Text("Apple erlaubt Apps nicht, Stimmen selbst zu installieren — aber jede Stimme, die du in den iPhone-Einstellungen lädst, erscheint hier in der Liste „Stimme“.")
            }
        }
        .alert("Weitere Stimmen hinzufügen", isPresented: $showVoiceHelp) {
            Button("Einstellungen öffnen") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Schließen", role: .cancel) {}
        } message: {
            Text("1. iPhone-Einstellungen öffnen\n2. Bedienungshilfen → Gesprochene Inhalte → Stimmen\n3. Deutsch wählen und eine Stimme laden, z. B. „Anna (Premium)“ oder „Helena (Premium)“\n4. Zurück zu LumoGo: Die Stimme steht dann unter „Stimme“.")
        }
        .onAppear { voices = SpeechService.voices() }
        .navigationTitle("Sprachausgabe")
    }
}

// MARK: - Musik

private struct MusicSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Musik-Knopf auf der Karte", symbol: "music.note", color: .pink, isOn: $settings.musicButton)
                Picker(selection: $settings.musicSkipSeconds) {
                    ForEach(MusicSkip.options, id: \.self) { Text(L("%lld s", $0)).tag($0) }
                } label: {
                    SettingsRow(title: "Spulen um", symbol: "goforward", color: .orange)
                }
                SettingToggle("„Als Nächstes“ anzeigen", symbol: "music.note.list", color: .purple, isOn: $settings.musicShowNext)
                SettingToggle("Alben/Playlists zufällig abspielen", symbol: "shuffle", color: .orange, isOn: $settings.musicShuffle)
            } header: {
                Text("Musik-Knopf")
            } footer: {
                Text("Der Knopf rechts auf der Karte blendet den Mini-Player unter der Navigationsleiste ein: Cover, Titel, Play/Pause, Lied vor/zurück und Spulen; Tippen auf Cover oder Titel öffnet den großen Player. Gesteuert wird die Musik-App von Apple (Apple Music und Lieder auf dem iPhone) — Spotify & Co. lassen sich unter iOS von anderen Apps aus nicht steuern. „Als Nächstes“ kennt LumoGo nur bei Alben/Playlists, die im großen Player gestartet wurden.")
            }
            Section {
                SettingToggle("Musik während Ansagen leiser", symbol: "speaker.wave.2.fill", color: .red, isOn: $settings.duckMusic)
            } header: {
                Text("Navi hat Vorrang")
            } footer: {
                Text("Während einer Ansage wird die Musik leiser und danach wieder laut.")
            }
        }
        .navigationTitle("Musik")
    }
}

/** Schieberegler-Zeile mit Symbol-Kästchen und Symbolen an den Enden. */
private struct SliderRow<S: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    let minIcon: String
    let maxIcon: String
    @ViewBuilder let slider: S

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                SettingsIcon(symbol: symbol, color: color)
                Text(title)
            }
            HStack {
                Image(systemName: minIcon).foregroundStyle(.secondary)
                slider
                Image(systemName: maxIcon).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Tempolimit

private struct SpeedSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    SpeedLimitSign(limit: .kmh(50), size: 50)
                    SpeedLimitSign(limit: .kmh(100), size: 50)
                    SpeedLimitSign(limit: .unlimited, size: 50)
                    // So sieht die eigene Geschwindigkeit aus, wenn man zu schnell ist.
                    VStack(spacing: -2) {
                        Text("57").font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("km/h").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Color(hex: HexColor.contrastText(on: settings.speedingHex)))
                    .frame(width: 54, height: 50)
                    .background(Color(hex: settings.speedingHex), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section {
                SettingToggle("Tempolimit-Schild anzeigen", symbol: "exclamationmark.octagon.fill", color: .red, isOn: $settings.showSpeedLimit)
                SettingToggle("Eigene Geschwindigkeit anzeigen", symbol: "speedometer", color: .blue, isOn: $settings.showCurrentSpeed)
                if settings.showCurrentSpeed {
                    SettingToggle("Auch ohne Navigation", symbol: "car.fill", color: .gray, isOn: $settings.speedInFreeMode)
                }
            } footer: {
                Text("Unten links. Das Tempolimit-Schild gibt es während der Navigation mit dem Auto. Das Limit stammt aus OpenStreetMap — fehlt es dort, bleibt das Schild weg. Ohne Gewähr, Verkehrszeichen gehen immer vor.")
            }
            Section {
                ColorSettingRow(title: "Rand des Schilds", symbol: "circle.circle", hex: $settings.speedSignHex.asOptional)
                ColorSettingRow(title: "Anzeige bei „zu schnell“", symbol: "gauge.high", hex: $settings.speedingHex.asOptional)
            } header: {
                Text("Farben")
            }
            Section {
                SettingToggle("Ansage bei Überschreitung", symbol: "speaker.badge.exclamationmark.fill", color: .orange, isOn: $settings.speedWarning)
                SettingToggle("Toleranz nach Straßenart", symbol: "road.lanes", color: .teal, isOn: $settings.speedToleranceByRoad)
                if settings.speedToleranceByRoad {
                    Stepper(value: $settings.speedToleranceCity, in: 0...15) {
                        SettingsRow(title: "Ortschaft (bis 50)", symbol: "building.2.fill", color: .gray, value: "\(settings.speedToleranceCity) km/h")
                    }
                    Stepper(value: $settings.speedToleranceRural, in: 0...20) {
                        SettingsRow(title: "Landstraße", symbol: "tree.fill", color: .green, value: "\(settings.speedToleranceRural) km/h")
                    }
                    Stepper(value: $settings.speedToleranceMotorway, in: 0...30) {
                        SettingsRow(title: "Autobahn", symbol: "car.side.fill", color: .blue, value: "\(settings.speedToleranceMotorway) km/h")
                    }
                } else {
                    Stepper(value: $settings.speedTolerance, in: 0...15) {
                        SettingsRow(title: "Toleranz", symbol: "plusminus", color: .gray, value: "\(settings.speedTolerance) km/h")
                    }
                }
            } header: {
                Text("Warnung")
            } footer: {
                Text("Erst ab Limit + Toleranz wird die Geschwindigkeit eingefärbt und es kommt „Achtung, Tempolimit …“. GPS misst die echte Geschwindigkeit — der Tacho zeigt meist ein paar km/h mehr.")
            }
            .disabled(!settings.showSpeedLimit)
        }
        .navigationTitle("Tempolimit")
    }
}

// MARK: - Suche & Orte

private struct SearchSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                NavigationLink { PlacesSearchSettingsPage() } label: {
                    SettingsRow(title: "Orte & Suche", symbol: "magnifyingglass", color: .purple)
                }
                NavigationLink { SharedPlacesSettingsPage() } label: {
                    SettingsRow(title: "Aus anderen Apps teilen", symbol: "square.and.arrow.down.fill", color: .blue,
                                value: settings.sharedPlaces ? String(localized: "An") : String(localized: "Aus"))
                }
            }
        }
        .navigationTitle("Suche & Orte")
    }
}

private struct PlacesSearchSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var cleared = false
    @State private var contactsDenied = false

    var body: some View {
        Form {
            Section {
                SettingToggle("Orte auf der Karte antippbar", symbol: "hand.tap.fill", color: .purple, isOn: $settings.poiTapEnabled)
                SettingToggle("„Geöffnet/Geschlossen“ in Listen", symbol: "clock.fill", color: .green, isOn: $settings.showOpenStatus)
                SettingToggle("Favoriten auf der Karte", symbol: "star.circle.fill", color: .orange, isOn: $settings.favoritesOnMap)
                SettingToggle("Listen", symbol: "list.bullet.rectangle.fill", color: .teal, isOn: $settings.placeListsEnabled)
            } header: {
                Text("Orte")
            } footer: {
                Text("Antippen zeigt Öffnungszeiten, Adresse, Telefon und Website aus OpenStreetMap. Favoriten erscheinen mit ihrem Symbol und ihrer Farbe auf der Karte (Name ab mittlerem Zoom); Symbol, Farbe und Gruppe lassen sich beim Speichern und in der Favoritenliste (nach rechts wischen → Bearbeiten) ändern.")
            }
            Section {
                SettingToggle("Kontakte in der Suche", symbol: "person.crop.circle.fill", color: .blue, isOn: $settings.contactSearch)
                    .onChange(of: settings.contactSearch) { on in
                        guard on, !ContactSearch.isAllowed else { return }
                        ContactSearch.requestAccess { granted in
                            if !granted {
                                settings.contactSearch = false
                                contactsDenied = true
                            }
                        }
                    }
            } footer: {
                Text("Namen wie „Oma“ in die Suche tippen und losfahren. Dein Adressbuch bleibt auf dem iPhone; erst wenn du einen Kontakt antippst, geht seine Adresse (ohne Namen) an die Ortssuche. Kontakte ohne Adresse erscheinen nicht.")
            }
            .alert("Kein Zugriff auf Kontakte", isPresented: $contactsDenied) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Erlaube LumoGo den Zugriff in den iPhone-Einstellungen unter Datenschutz → Kontakte.")
            }
            Section {
                SettingToggle("Suchverlauf anzeigen", symbol: "clock.arrow.circlepath", color: .blue, isOn: $settings.recentSearchesEnabled)
                Button(role: .destructive) {
                    RecentSearchesStore.clear()
                    cleared = true
                } label: {
                    SettingsRow(title: cleared ? "Suchverlauf gelöscht" : "Suchverlauf löschen", symbol: "trash.fill", color: .red)
                        .foregroundStyle(cleared ? Color.secondary : Color.red)
                }
                .disabled(cleared)
            } header: {
                Text("Suche")
            }
        }
        .navigationTitle("Orte & Suche")
    }
}

private struct SharedPlacesSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Geteilte Orte übernehmen", symbol: "square.and.arrow.down.fill", color: .blue, isOn: $settings.sharedPlaces)
                if settings.sharedPlaces {
                    SettingToggle("Gleich Route berechnen", symbol: "arrow.triangle.turn.up.right.diamond.fill", color: .green, isOn: $settings.sharedPlaceRoute)
                }
            } header: {
                Text("Aus anderen Apps teilen")
            } footer: {
                Text("In Apple Karten, Google Maps, WhatsApp, Safari & Co. auf „Teilen“ tippen und „LumoGo“ wählen (ggf. unter „Mehr“ aktivieren): Der Ort wird als Ziel gesetzt. Klappt das automatische Öffnen nicht, übernimmt LumoGo ihn beim nächsten Öffnen. Geteilte Adressen ohne Koordinaten landen in der Suche.")
            }
        }
        .navigationTitle("Aus anderen Apps teilen")
    }
}

/** Spritpreise über Tankerkönig: eigener Schlüssel, Sorte, Sortierung. */
private struct FuelPriceSection: View {
    @EnvironmentObject private var settings: AppSettings

    private var hasKey: Bool { !settings.tankerkoenigKey.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        Section {
            HStack(spacing: 12) {
                SettingsIcon(symbol: "key.fill", color: .orange)
                TextField("API-Schlüssel (kostenlos)", text: $settings.tankerkoenigKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.footnote.monospaced())
                if hasKey {
                    Button { settings.tankerkoenigKey = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            if !hasKey {
                Link(destination: TankerkoenigClient.signupURL) {
                    Label("Kostenlosen Schlüssel holen", systemImage: "arrow.up.right.square")
                }
            }
            Picker(selection: $settings.fuelType) {
                ForEach(FuelType.allCases) { Text($0.label).tag($0) }
            } label: {
                SettingsRow(title: "Sorte", symbol: "fuelpump.fill", color: .green)
            }
            .disabled(!hasKey)
            SettingToggle("Günstigste zuerst", symbol: "eurosign.circle.fill", color: .blue, isOn: $settings.fuelSortByPrice)
                .disabled(!hasKey)
            SettingToggle("Preis als Preistafel", symbol: "signpost.right.fill", color: .orange, isOn: $settings.fuelPriceSign)
                .disabled(!hasKey)
            if hasKey {
                HStack {
                    Text("Vorschau").foregroundStyle(.secondary)
                    Spacer()
                    FuelPriceView(type: settings.fuelType, price: 1.739)
                }
            }
        } header: {
            Text("Spritpreise")
        } footer: {
            Text("„In der Nähe“ → Tankstelle zeigt dann die aktuellen Preise (10 km, nur Deutschland). Ohne Schlüssel: Tankstellen aus OpenStreetMap ohne Preise. Daten: Tankerkönig / MTS-K, Lizenz CC BY 4.0.")
        }
    }
}

private extension Binding where Value == UInt32 {
    /** Pflichtfarbe als optionale Bindung (die Zeile bietet dann kein „Automatisch“ an). */
    var asOptional: Binding<UInt32?> {
        Binding<UInt32?>(get: { wrappedValue }, set: { if let value = $0 { wrappedValue = value } })
    }
}


// MARK: - Datensicherung

private struct BackupSettingsPage: View {
    @State private var backupFile: URL?
    @State private var importing = false
    @State private var message: String?
    @State private var failed = false

    var body: some View {
        Form {
            Section {
                if let backupFile {
                    ShareLink(item: backupFile) {
                        SettingsRow(title: "Sicherung speichern oder teilen", symbol: "square.and.arrow.up.fill", color: .blue)
                    }
                }
                Button { importing = true } label: {
                    SettingsRow(title: "Sicherung wiederherstellen", symbol: "square.and.arrow.down.fill", color: .green)
                }
                .foregroundStyle(.primary)
            } header: {
                Text("Sichern & wiederherstellen")
            } footer: {
                Text("Eine Datei mit Favoriten, gespeicherten Routen, Fahrtenbuch (ohne aufgezeichnete Strecken), eigenen Markierungen, gesammelten Kennzeichen und dem Parkplatz — z. B. in „Dateien“, per AirDrop oder Mail an dich selbst. Beim Wiederherstellen wird zusammengeführt: Vorhandenes bleibt, Fehlendes kommt dazu. GPX-Touren und Einstellungen sind nicht enthalten.")
            }
        }
        .navigationTitle("Datensicherung")
        .task { backupFile = try? BackupManager.export() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let summary = try BackupManager.restore(try Data(contentsOf: url))
                failed = false
                message = summary.isEmpty ? String(localized: "Nichts Neues – alles war schon vorhanden.")
                                          : String(localized: "Übernommen: \(summary.text).")
                backupFile = try? BackupManager.export()
            } catch {
                failed = true
                message = String(localized: "Das ist keine LumoGo-Sicherung.")
            }
        }
        .alert(failed ? "Fehler" : "Wiederhergestellt", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }
}
