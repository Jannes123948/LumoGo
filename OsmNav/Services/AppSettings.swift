import SwiftUI

/**
 * Karten-Engine wie auf Android: Vektorkarte (MapLibre/OpenFreeMap, 3D) oder klassische
 * OpenStreetMap-Rasterkacheln (2D, immer nordausgerichtet — dort mit osmdroid umgesetzt; auf iOS
 * zeigt MapLibre dieselben tile.openstreetmap.org-Kacheln, damit Route/Navigation nicht doppelt
 * implementiert werden müssen).
 */
enum MapEngine: String, CaseIterable, Identifiable {
    case vector, osm
    var id: String { rawValue }

    var label: String {
        switch self {
        case .vector: return String(localized: "MapLibre (3D, Vektor)")
        case .osm: return String(localized: "OpenStreetMap (klassisch)")
        }
    }

    /** Klassische OSM-Karte ist bewusst nur 2D und nordausgerichtet (wie osmdroid auf Android). */
    var supports3D: Bool { self == .vector }
}

enum MapTheme: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }

    var label: String {
        switch self {
        case .light: return String(localized: "Hell")
        case .dark: return String(localized: "Dunkel")
        case .system: return String(localized: "Systemeinstellung")
        }
    }

    /** Erzwingt das passende Farbschema für die gesamte UI — damit Suchleiste & Co. immer zum
     *  gewählten Kartendesign passen (auf Android war das ein eigener Bug, siehe CLAUDE.md). */
    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
}

/**
 * Farbpalette für ALLE Farbeinstellungen (Oberfläche, Navigationsleisten, Schrift, Route, Pfeil) —
 * inkl. Weiß und Schwarz; dazu ist jede Farbe über das Farbrad frei wählbar.
 */
enum ColorPalette {
    struct Swatch: Identifiable {
        let name: String
        let hex: UInt32
        var id: UInt32 { hex }
    }

    static let swatches: [Swatch] = [
        Swatch(name: String(localized: "Weiß"), hex: 0xFFFFFF),
        Swatch(name: String(localized: "Grau"), hex: 0x8E8E93),
        Swatch(name: String(localized: "Schwarz"), hex: 0x1C1C1E),
        Swatch(name: String(localized: "Rot"), hex: 0xD32F2F),
        Swatch(name: String(localized: "Orange"), hex: 0xF57C00),
        Swatch(name: String(localized: "Gelb"), hex: 0xFBC02D),
        Swatch(name: String(localized: "Grün"), hex: 0x2E7D32),
        Swatch(name: String(localized: "Mint"), hex: 0x00BFA5),
        Swatch(name: String(localized: "Türkis"), hex: 0x00838F),
        Swatch(name: String(localized: "Hellblau"), hex: 0x29B6F6),
        Swatch(name: String(localized: "Blau"), hex: 0x2962FF),
        Swatch(name: String(localized: "Indigo"), hex: 0x3949AB),
        Swatch(name: String(localized: "Lila"), hex: 0x7B3FE4),
        Swatch(name: String(localized: "Pink"), hex: 0xE91E8C),
        Swatch(name: String(localized: "Braun"), hex: 0x795548),
    ]

    /** Name der Farbe, falls sie in der Palette ist (sonst „Eigene Farbe“). */
    static func name(of hex: UInt32) -> String {
        swatches.first { $0.hex == hex }?.name ?? String(localized: "Eigene Farbe")
    }
}

/** Farbwert-Helfer (0xRRGGBB). */
enum HexColor {
    /** Relative Helligkeit 0…1 (WCAG). */
    static func luminance(_ hex: UInt32) -> Double {
        func channel(_ v: UInt32) -> Double {
            let c = Double(v & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(hex >> 16) + 0.7152 * channel(hex >> 8) + 0.0722 * channel(hex)
    }

    static func isLight(_ hex: UInt32) -> Bool { luminance(hex) > 0.45 }

    /** Gut lesbare Schrift auf dieser Farbe: Schwarz auf hellen, Weiß auf dunklen Flächen. */
    static func contrastText(on hex: UInt32) -> UInt32 { isLight(hex) ? 0x1C1C1E : 0xFFFFFF }

    /** Kontrastverhältnis nach WCAG (1…21). */
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /** Hellere Variante (Richtung Weiß gemischt). */
    static func lighter(_ hex: UInt32, by amount: Double = 0.2) -> UInt32 {
        func mix(_ v: UInt32) -> UInt32 { UInt32((Double(v & 0xFF) + (255 - Double(v & 0xFF)) * amount).rounded()) }
        return mix(hex >> 16) << 16 | mix(hex >> 8) << 8 | mix(hex)
    }

    /**
     * [hex] als Schrift-/Linkfarbe auf dem Systemhintergrund (hell: Weiß, dunkel: fast Schwarz) gut
     * lesbar gemacht: so lange abdunkeln bzw. aufhellen, bis der Kontrast ≥ 3 ist. Sonst wurden bei
     * weißer/gelber Oberflächenfarbe „Fertig“, „Abbrechen“ & Co. unsichtbar (Nutzermeldung).
     */
    static func readable(_ hex: UInt32, dark: Bool) -> UInt32 {
        let background: UInt32 = dark ? 0x1C1C1E : 0xFFFFFF
        var color = hex
        for _ in 0..<20 where contrast(color, background) < 3 {
            color = dark ? lighter(color) : darker(color, by: 0.85)
        }
        return color
    }

    /** Dunklere Variante (Navigationsleisten im Automatik-Modus). */
    static func darker(_ hex: UInt32, by factor: Double = 0.65) -> UInt32 {
        let r = UInt32(Double((hex >> 16) & 0xFF) * factor), g = UInt32(Double((hex >> 8) & 0xFF) * factor), b = UInt32(Double(hex & 0xFF) * factor)
        return r << 16 | g << 8 | b
    }
}

/** UserDefaults-Schlüssel der Farben (auch von `@AppStorage` in Glass.swift gelesen). */
enum ColorKeys {
    static let accent = "ui_accent_hex"
    static let hudBackground = "hud_background_hex"
    static let hudText = "hud_text_hex"
    static let buttonText = "button_text_hex"
    /** Text-Knöpfe, Links, Schalter (Systemfarbe `tint`); -1 = automatisch lesbar gemachte Oberflächenfarbe. */
    static let textTint = "text_tint_hex"
    static let route = "route_hex"
    static let puck = "puck_hex"
    static let speedSign = "speed_sign_hex"
    static let speeding = "speeding_hex"
    /** Wert für „Automatisch“ bei den optionalen Farben. */
    static let auto = -1

    static let defaultAccent: UInt32 = 0x2E7D32
    static let defaultRoute: UInt32 = 0x2962FF
    static let defaultPuck: UInt32 = 0x2962FF
    /** Rand des Tempolimit-Schilds (Verkehrszeichen-Rot). */
    static let defaultSpeedSign: UInt32 = 0xCC0D0D
    /** Geschwindigkeits-Anzeige bei Überschreitung. */
    static let defaultSpeeding: UInt32 = 0xD32F2F

    /** Schrift auf Knöpfen in Oberflächenfarbe — gewählt oder automatisch passend zur Oberflächenfarbe. */
    static func buttonText(accent: Int, buttonText: Int) -> UInt32 {
        buttonText >= 0 ? UInt32(buttonText) : HexColor.contrastText(on: UInt32(accent))
    }

    /** Alte Einstellungen (feste Farbnamen bis 0.0.1) → Farbwert. */
    static func migrateAccent(_ name: String?) -> UInt32? {
        ["green": 0x2E7D32, "blue": 0x1565C0, "teal": 0x00796B, "purple": 0x6A1B9A, "red": 0xC62828, "orange": 0xE65100][name ?? ""]
    }

    static func migrateMapColor(_ name: String?) -> UInt32? {
        ["blue": 0x2962FF, "green": 0x2E9E3E, "teal": 0x00A3A3, "purple": 0x7B3FE4, "orange": 0xF57C00,
         "red": 0xD32F2F, "pink": 0xE91E8C, "black": 0x263238][name ?? ""]
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /** Farbwert 0xRRGGBB (sRGB, auf 0…1 begrenzt — das Farbrad kann P3-Farben liefern). */
    var hexValue: UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
}

/** Alle Einstellungen der App, persistiert in UserDefaults. */
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var mapEngine: MapEngine { didSet { defaults.set(mapEngine.rawValue, forKey: "map_engine") } }
    @Published var mapTheme: MapTheme { didSet { defaults.set(mapTheme.rawValue, forKey: "map_theme") } }
    /** Oberflächenfarbe (Knöpfe, Schalter, Auswahl). */
    @Published var accentHex: UInt32 { didSet { defaults.set(Int(accentHex), forKey: ColorKeys.accent) } }
    @Published var routePreviewEnabled: Bool { didSet { defaults.set(routePreviewEnabled, forKey: "route_preview") } }
    @Published var recentSearchesEnabled: Bool { didSet { defaults.set(recentSearchesEnabled, forKey: "recent_searches") } }
    @Published var routingProfile: RoutingProfile { didSet { defaults.set(routingProfile.rawValue, forKey: "routing_profile") } }
    @Published var emphasizeStreetNames: Bool { didSet { defaults.set(emphasizeStreetNames, forKey: "emphasize_street_names") } }
    /** Gewählte Navigationsstimme; leer = automatisch die beste installierte deutsche Stimme. */
    @Published var voiceIdentifier: String { didSet { defaults.set(voiceIdentifier, forKey: "voice_identifier") } }
    @Published var speechRate: Float { didSet { defaults.set(speechRate, forKey: "speech_rate") } }
    /** Geschichten des Reiseführers: eigene Stimme ("" = wie die Navigation) und eigenes Tempo. */
    @Published var storyVoiceIdentifier: String { didSet { defaults.set(storyVoiceIdentifier, forKey: "story_voice_identifier") } }
    @Published var storyRate: Float { didSet { defaults.set(storyRate, forKey: "story_rate") } }
    /** Tempolimit-Schild + aktuelle Geschwindigkeit während der Navigation. */
    @Published var showSpeedLimit: Bool { didSet { defaults.set(showSpeedLimit, forKey: "show_speed_limit") } }
    /** Ansage „Tempolimit 50“ bei Überschreitung. */
    @Published var speedWarning: Bool { didSet { defaults.set(speedWarning, forKey: "speed_warning") } }
    @Published var showCurrentSpeed: Bool { didSet { defaults.set(showCurrentSpeed, forKey: "show_current_speed") } }
    /** Geschwindigkeit auch ohne laufende Navigation anzeigen. */
    @Published var speedInFreeMode: Bool { didSet { defaults.set(speedInFreeMode, forKey: "speed_free_mode") } }
    /** Erst ab Limit + Toleranz gilt man als zu schnell (km/h). */
    @Published var speedTolerance: Int { didSet { defaults.set(speedTolerance, forKey: "speed_tolerance") } }

    // Karte
    @Published var start3D: Bool { didSet { defaults.set(start3D, forKey: "start_3d") } }
    @Published var buildings3D: Bool { didSet { defaults.set(buildings3D, forKey: "buildings_3d") } }
    @Published var busStops: Bool { didSet { defaults.set(busStops, forKey: "bus_stops") } }
    @Published var railStops: Bool { didSet { defaults.set(railStops, forKey: "rail_stops") } }
    /** Falschfahrer-Warnung (gegen die Einbahnrichtung, OpenStreetMap). */
    @Published var wrongWayWarning: Bool { didSet { defaults.set(wrongWayWarning, forKey: "wrong_way_warning") } }
    /** Kurz vor dem Ziel Parkplätze vorschlagen, danach zu Fuß weiterführen. */
    @Published var destinationParking: Bool { didSet { defaults.set(destinationParking, forKey: "destination_parking") } }
    /** Fahrzeugmaße (Wohnmobil, Anhänger) bei der Route beachten. */
    @Published var vehicleProfile: Bool { didSet { defaults.set(vehicleProfile, forKey: "vehicle_profile") } }
    /** Maße in Metern, Gewicht in Tonnen. */
    @Published var vehicleHeight: Double { didSet { defaults.set(vehicleHeight, forKey: "vehicle_height") } }
    @Published var vehicleWidth: Double { didSet { defaults.set(vehicleWidth, forKey: "vehicle_width") } }
    @Published var vehicleLength: Double { didSet { defaults.set(vehicleLength, forKey: "vehicle_length") } }
    @Published var vehicleWeight: Double { didSet { defaults.set(vehicleWeight, forKey: "vehicle_weight") } }
    /** Regenradar (Deutscher Wetterdienst) auf der Karte. */
    @Published var rainRadar: Bool { didSet { defaults.set(rainRadar, forKey: "rain_radar") } }
    /** Radar für ganz Deutschland statt nur im Umkreis [rainRadarRadius] (km) um den Standort. */
    @Published var rainRadarGermany: Bool { didSet { defaults.set(rainRadarGermany, forKey: "rain_radar_germany") } }
    @Published var rainRadarRadius: Double { didSet { defaults.set(rainRadarRadius, forKey: "rain_radar_radius") } }
    /** Kontakte mit Adresse in der Suche (fragt beim Einschalten nach der Erlaubnis). */
    @Published var contactSearch: Bool { didSet { defaults.set(contactSearch, forKey: "contact_search") } }
    /** Eigene Listen („Urlaub 2027“) mit Route durch alle Orte. */
    @Published var placeListsEnabled: Bool { didSet { defaults.set(placeListsEnabled, forKey: "place_lists") } }
    /** Tempo-Verlauf in den Fahrtdetails. */
    @Published var tripSpeedChart: Bool { didSet { defaults.set(tripSpeedChart, forKey: "trip_speed_chart") } }
    /** Jahresrückblick im Fahrtenbuch. */
    @Published var yearReview: Bool { didSet { defaults.set(yearReview, forKey: "year_review") } }

    // 0.21.0: Probefahrt, Rettungsgasse, Unwetter, Kennzeichen-Spiel, Fahrstil
    /** Spritkosten: Tankerkönig-Preis der nächsten offenen Tankstelle (aus = Durchschnitt im Umkreis). */
    @Published var fuelPriceNearest: Bool { didSet { defaults.set(fuelPriceNearest, forKey: "fuel_price_nearest") } }
    /** Probefahrt: Route zu Hause abspielen, mit Ansagen. */
    @Published var demoDrive: Bool { didSet { defaults.set(demoDrive, forKey: "demo_drive") } }
    @Published var demoDriveVoice: Bool { didSet { defaults.set(demoDriveVoice, forKey: "demo_drive_voice") } }
    /** Rettungsgasse: Erinnerung vor gemeldetem Stau, mit Ansage, auch bei zähem Verkehr ohne Meldung. */
    @Published var rescueLane: Bool { didSet { defaults.set(rescueLane, forKey: "rescue_lane") } }
    @Published var rescueLaneVoice: Bool { didSet { defaults.set(rescueLaneVoice, forKey: "rescue_lane_voice") } }
    @Published var rescueLaneSlow: Bool { didSet { defaults.set(rescueLaneSlow, forKey: "rescue_lane_slow") } }
    /** Unwetterwarnungen des DWD auf der Route: Ansage, Hinweis in der Navigation, Zeile vor dem Start. */
    @Published var weatherWarnings: Bool { didSet { defaults.set(weatherWarnings, forKey: "weather_warnings") } }
    @Published var weatherWarningsVoice: Bool { didSet { defaults.set(weatherWarningsVoice, forKey: "weather_warnings_voice") } }
    @Published var weatherWarningsBanner: Bool { didSet { defaults.set(weatherWarningsBanner, forKey: "weather_warnings_banner") } }
    @Published var weatherWarningsPanel: Bool { didSet { defaults.set(weatherWarningsPanel, forKey: "weather_warnings_panel") } }
    /** Ab dieser Stufe (1–4); Glätte, Schnee und Nebel zählen immer. */
    @Published var weatherWarningLevel: Int { didSet { defaults.set(weatherWarningLevel, forKey: "weather_warning_level") } }
    /** Kennzeichen-Spiel, mit ausländischen Kennzeichen, mit Vorlesen. */
    @Published var plateGame: Bool { didSet { defaults.set(plateGame, forKey: "plate_game") } }
    @Published var plateForeign: Bool { didSet { defaults.set(plateForeign, forKey: "plate_foreign") } }
    @Published var plateVoice: Bool { didSet { defaults.set(plateVoice, forKey: "plate_voice") } }
    /** Eigene Stimme fürs Kennzeichen-Spiel; leer = dieselbe wie bei den Navi-Ansagen. */
    @Published var plateVoiceIdentifier: String { didSet { defaults.set(plateVoiceIdentifier, forKey: "plate_voice_identifier") } }
    /** Fahrstil-Auswertung je Fahrt, auf der Karte der Fahrt, als Wochenübersicht. */
    @Published var drivingStyle: Bool { didSet { defaults.set(drivingStyle, forKey: "driving_style") } }
    @Published var drivingStyleMap: Bool { didSet { defaults.set(drivingStyleMap, forKey: "driving_style_map") } }
    @Published var drivingStyleWeeks: Bool { didSet { defaults.set(drivingStyleWeeks, forKey: "driving_style_weeks") } }
    /** Ausgeschaltete Arten (`WeatherWarningKind`). */
    @Published var weatherWarningsDisabled: [String] { didSet { defaults.set(weatherWarningsDisabled, forKey: "weather_warnings_disabled") } }

    func weatherWarningEnabled(_ kind: WeatherWarningKind) -> Bool { !weatherWarningsDisabled.contains(kind.rawValue) }
    func setWeatherWarning(_ kind: WeatherWarningKind, _ on: Bool) {
        weatherWarningsDisabled = weatherWarningsDisabled.filter { $0 != kind.rawValue } + (on ? [] : [kind.rawValue])
    }

    // Lange Fahrt (0.20.0)
    /** Reiseführer: Geschichten zu Orten unterwegs (lädt Umgebung und Texte aus dem Internet). */
    @Published var travelGuide: Bool { didSet { defaults.set(travelGuide, forKey: "travel_guide") } }
    /** Schon erzählte Orte weglassen. */
    @Published var guideSkipHeard: Bool { didSet { defaults.set(guideSkipHeard, forKey: "guide_skip_heard") } }
    /** Reiseführer auch ohne Navigation. */
    @Published var guideFreeDrive: Bool { didSet { defaults.set(guideFreeDrive, forKey: "guide_free_drive") } }
    /** Begrüßung an der Landesgrenze, am Bundesland, mit Regeln, mit Ansage. */
    @Published var borderCountries: Bool { didSet { defaults.set(borderCountries, forKey: "border_countries") } }
    @Published var borderStates: Bool { didSet { defaults.set(borderStates, forKey: "border_states") } }
    @Published var borderRules: Bool { didSet { defaults.set(borderRules, forKey: "border_rules") } }
    @Published var borderVoice: Bool { didSet { defaults.set(borderVoice, forKey: "border_voice") } }
    /** Tank- und Pausenplaner im Routen-Menü. */
    @Published var fuelPlanner: Bool { didSet { defaults.set(fuelPlanner, forKey: "fuel_planner") } }
    @Published var breakPlanner: Bool { didSet { defaults.set(breakPlanner, forKey: "break_planner") } }
    /** „Halbzeit!“, „Noch 100 Kilometer“ auf langen Fahrten. */
    @Published var journeyMilestones: Bool { didSet { defaults.set(journeyMilestones, forKey: "journey_milestones") } }
    /** Kinder-Ansicht „Wann sind wir da?“ in der Navigation. */
    @Published var kidsView: Bool { didSet { defaults.set(kidsView, forKey: "kids_view") } }
    /** Reise-Abzeichen im Fahrtenbuch. */
    @Published var badges: Bool { didSet { defaults.set(badges, forKey: "journey_badges") } }
    /** Reise-Poster nach der Ankunft und im Fahrtenbuch. */
    @Published var tripPoster: Bool { didSet { defaults.set(tripPoster, forKey: "trip_poster") } }
    /** Tankplaner (km bzw. Liter). */
    @Published var fuelRangeKm: Double { didSet { defaults.set(fuelRangeKm, forKey: "fuel_range_km") } }
    @Published var fuelReserveKm: Double { didSet { defaults.set(fuelReserveKm, forKey: "fuel_reserve_km") } }
    @Published var fuelTankLiters: Double { didSet { defaults.set(fuelTankLiters, forKey: "fuel_tank_liters") } }
    /** Pausenplaner: Abstand und Wünsche (`RestAmenity`). */
    @Published var breakPlanMinutes: Int { didSet { defaults.set(breakPlanMinutes, forKey: "break_plan_minutes") } }
    @Published var breakWishes: [String] { didSet { defaults.set(breakWishes, forKey: "break_wishes") } }
    /** Figur der Kinder-Ansicht. */
    @Published var kidsFigure: String { didSet { defaults.set(kidsFigure, forKey: "kids_figure") } }
    @Published var guideFrequency: GuideFrequency { didSet { defaults.set(guideFrequency.rawValue, forKey: "guide_frequency") } }
    @Published var guideLength: GuideLength { didSet { defaults.set(guideLength.rawValue, forKey: "guide_length") } }
    /** Abgeschaltete Themen des Reiseführers (`GuideCategory`). */
    @Published var guideDisabled: [String] { didSet { defaults.set(guideDisabled, forKey: "guide_disabled") } }

    func guideEnabled(_ category: GuideCategory) -> Bool { !guideDisabled.contains(category.rawValue) }
    func setGuide(_ category: GuideCategory, _ on: Bool) {
        guideDisabled = guideDisabled.filter { $0 != category.rawValue } + (on ? [] : [category.rawValue])
    }
    @Published var widerMotorways: Bool { didSet { defaults.set(widerMotorways, forKey: "wider_motorways") } }
    @Published var poiTapEnabled: Bool { didSet { defaults.set(poiTapEnabled, forKey: "poi_tap") } }
    /** Favoriten mit ihrem Symbol auf der Karte zeigen. */
    @Published var favoritesOnMap: Bool { didSet { defaults.set(favoritesOnMap, forKey: "favorites_on_map") } }
    @Published var snapToRoad: Bool { didSet { defaults.set(snapToRoad, forKey: "snap_to_road") } }
    @Published var compassWhenIdle: Bool { didSet { defaults.set(compassWhenIdle, forKey: "compass_idle") } }
    @Published var showCompassButton: Bool { didSet { defaults.set(showCompassButton, forKey: "show_compass_button") } }
    @Published var osmRotatable: Bool { didSet { defaults.set(osmRotatable, forKey: "osm_rotatable") } }

    // Design
    @Published var routeHex: UInt32 { didSet { defaults.set(Int(routeHex), forKey: ColorKeys.route) } }
    @Published var puckHex: UInt32 { didSet { defaults.set(Int(puckHex), forKey: ColorKeys.puck) } }
    /** Rand des Tempolimit-Schilds (von `SpeedLimitSign` per `@AppStorage` gelesen). */
    @Published var speedSignHex: UInt32 { didSet { defaults.set(Int(speedSignHex), forKey: ColorKeys.speedSign) } }
    /** Farbe der Geschwindigkeits-Anzeige, wenn man zu schnell ist. */
    @Published var speedingHex: UInt32 { didSet { defaults.set(Int(speedingHex), forKey: ColorKeys.speeding) } }
    /** Hintergrund der Navigationsleisten; nil = automatisch (dunklere Oberflächenfarbe). */
    @Published var hudBackgroundHex: UInt32? { didSet { defaults.set(hudBackgroundHex.map(Int.init) ?? ColorKeys.auto, forKey: ColorKeys.hudBackground) } }
    /** Schrift in den Navigationsleisten; nil = automatisch (Kontrast zum Hintergrund). */
    @Published var hudTextHex: UInt32? { didSet { defaults.set(hudTextHex.map(Int.init) ?? ColorKeys.auto, forKey: ColorKeys.hudText) } }
    /** Text-Knöpfe („Fertig“), Links und Schalter; nil = automatisch (Oberflächenfarbe, lesbar gemacht). */
    @Published var textTintHex: UInt32? { didSet { defaults.set(textTintHex.map(Int.init) ?? ColorKeys.auto, forKey: ColorKeys.textTint) } }
    /** Schrift auf Knöpfen in Oberflächenfarbe; nil = automatisch. */
    @Published var buttonTextHex: UInt32? { didSet { defaults.set(buttonTextHex.map(Int.init) ?? ColorKeys.auto, forKey: ColorKeys.buttonText) } }
    /** Deckkraft der Navigationsleisten (0,6–1). */
    @Published var hudOpacity: Double { didSet { defaults.set(hudOpacity, forKey: "hud_opacity") } }
    @Published var largeHud: Bool { didSet { defaults.set(largeHud, forKey: "large_hud") } }
    /** Nur wirksam ab iOS 26 (und mit Xcode 26 gebaut), siehe `LiquidGlass`. */
    @Published var liquidGlass: Bool { didSet { defaults.set(liquidGlass, forKey: LiquidGlass.settingsKey) } }
    /** „Neues Design (Beta)“: aufgeräumter Hauptbildschirm (`Views/NewDesign.swift`). */
    @Published var newDesign: Bool { didSet { defaults.set(newDesign, forKey: "new_design") } }
    /** „Neues Widget-Design (Beta)“: Musik und Wetter während der Navigation in der unteren Leiste statt oben. */
    @Published var barWidgets: Bool { didSet { defaults.set(barWidgets, forKey: "bar_widgets") } }
    /** Musikzeile und Wetter in der Leiste, mit den Knöpfen rechts auf der Karte ein- und ausgeblendet. */
    @Published var barMusicShown: Bool { didSet { defaults.set(barMusicShown, forKey: "bar_music_shown") } }
    @Published var barWeatherShown: Bool { didSet { defaults.set(barWeatherShown, forKey: "bar_weather_shown") } }
    /** Jahreszeiten-Deko über der Karte (`Map/SeasonalDecor.swift`). */
    @Published var seasonalDecor: Bool { didSet { defaults.set(seasonalDecor, forKey: "seasonal_decor") } }
    /** Teile der Jahreszeiten-Deko: fallender Schnee & Co., Figur auf der Navi-Leiste, Logo im Jahreszeiten-Look. */
    @Published var seasonalParticles: Bool { didSet { defaults.set(seasonalParticles, forKey: "seasonal_particles") } }
    /** Flocken & Co. über der Karte (getrennt vom Banner der Einstellungen). */
    @Published var seasonalMapParticles: Bool { didSet { defaults.set(seasonalMapParticles, forKey: "seasonal_map_particles") } }
    /** Homescreen-Symbol im Jahreszeiten-Look (`SeasonalAppIcon`). */
    @Published var seasonalAppIcon: Bool { didSet { defaults.set(seasonalAppIcon, forKey: "seasonal_app_icon") } }
    @Published var seasonalNavMascot: Bool { didSet { defaults.set(seasonalNavMascot, forKey: "seasonal_nav_mascot") } }
    @Published var seasonalLogo: Bool { didSet { defaults.set(seasonalLogo, forKey: "seasonal_logo") } }
    /** OpenStreetMap: „Kartenfehler melden“, Hinweise auf der Karte, Tempolimit korrigieren (`Views/OsmViews.swift`). */
    @Published var osmReport: Bool { didSet { defaults.set(osmReport, forKey: "osm_report") } }
    @Published var osmNotesOnMap: Bool { didSet { defaults.set(osmNotesOnMap, forKey: "osm_notes_map") } }
    @Published var osmSpeedFix: Bool { didSet { defaults.set(osmSpeedFix, forKey: "osm_speed_fix") } }

    // Navigation
    @Published var keepScreenOn: Bool { didSet { defaults.set(keepScreenOn, forKey: "keep_screen_on") } }
    @Published var autoZoom: Bool { didSet { defaults.set(autoZoom, forKey: "auto_zoom") } }
    @Published var laneGuidance: Bool { didSet { defaults.set(laneGuidance, forKey: "lane_guidance") } }
    /** Pfeil gleitet zwischen den GPS-Fixes, Kamera fährt Bild für Bild mit. */
    @Published var smoothPuck: Bool { didSet { defaults.set(smoothPuck, forKey: "smooth_puck") } }
    /** Pfeil in der Navigation weiter unten im Bild (wie Google Maps). */
    @Published var navPuckLow: Bool { didSet { defaults.set(navPuckLow, forKey: "nav_puck_low") } }
    /** Namensleiste der aktuellen Straße unten in der Navigation. */
    @Published var showRoadName: Bool { didSet { defaults.set(showRoadName, forKey: "show_road_name") } }
    /** Namensleiste auch ohne Navigation (unten zwischen den Knöpfen, solange die Karte folgt). */
    @Published var roadNameFreeMode: Bool { didSet { defaults.set(roadNameFreeMode, forKey: "road_name_free") } }
    @Published var autoReroute: Bool { didSet { defaults.set(autoReroute, forKey: "auto_reroute") } }
    /** Kehrtwende bei der Neuberechnung erlaubt; aus = die neue Route führt in Fahrtrichtung weiter. */
    @Published var rerouteUTurn: Bool { didSet { defaults.set(rerouteUTurn, forKey: "reroute_uturn") } }
    /** Gewohnte Strecken lernen: wer ein Ziel mehrfach gleich fährt, bekommt diese Strecke zuerst. */
    @Published var learnRoutes: Bool { didSet { defaults.set(learnRoutes, forKey: "learn_routes") } }
    /** Kürzere Strecke vorziehen, wenn sie kaum länger dauert (nur bei Alternativrouten). */
    @Published var preferShorterRoute: Bool { didSet { defaults.set(preferShorterRoute, forKey: "prefer_shorter_route") } }
    /** Vor kniffligen Kreuzungen/Ausfahrten heranzoomen + große Fahrstreifen-Pfeile. */
    @Published var junctionView: Bool { didSet { defaults.set(junctionView, forKey: "junction_view") } }
    /** Weißer Abbiegepfeil auf der Karte am nächsten Manöver. */
    @Published var maneuverArrow: Bool { didSet { defaults.set(maneuverArrow, forKey: "maneuver_arrow") } }
    /** Auf der Autobahn: nächste Ausfahrten und Rastanlagen. */
    @Published var motorwayBar: Bool { didSet { defaults.set(motorwayBar, forKey: "motorway_bar") } }
    /** Schilder links über dem Tempo: Rastanlagen (Autobahn) bzw. nächste Tankstelle (übrige Straßen). */
    @Published var restAreaPanel: Bool { didSet { defaults.set(restAreaPanel, forKey: "rest_area_panel") } }
    /** Head-up-Anzeige gespiegelt (Spiegelung in der Windschutzscheibe). */
    @Published var headUpMirror: Bool { didSet { defaults.set(headUpMirror, forKey: "head_up_mirror") } }
    /** Ruhe-Bildschirm (Vollbild-Navi, gedimmt) nach so vielen Sekunden ohne Tippen; 0 = aus. */
    @Published var restScreenSeconds: Int { didSet { defaults.set(restScreenSeconds, forKey: "rest_screen_seconds") } }
    /** Ruhe-Bildschirm gleich nach dem Entsperren / Zurückkehren in die App zeigen. */
    @Published var restScreenOnUnlock: Bool { didSet { defaults.set(restScreenOnUnlock, forKey: "rest_screen_on_unlock") } }
    /** Musik-Knopf auf der Karte (steuert die Musik-App). */
    @Published var musicButton: Bool { didSet { defaults.set(musicButton, forKey: "music_button") } }
    /** Sekunden je Tipp auf Vor-/Zurückspulen. */
    @Published var musicSkipSeconds: Int { didSet { defaults.set(musicSkipSeconds, forKey: "music_skip_seconds") } }
    /** Album/Playlist aus LumoGo in zufälliger Reihenfolge starten. */
    @Published var musicShuffle: Bool { didSet { defaults.set(musicShuffle, forKey: "music_shuffle") } }
    /** „Als Nächstes“ im Musik-Blatt zeigen. */
    @Published var musicShowNext: Bool { didSet { defaults.set(musicShowNext, forKey: "music_show_next") } }
    /** Ohne GPS (Tunnel) Position entlang der Route weiterrechnen. */
    @Published var tunnelMode: Bool { didSet { defaults.set(tunnelMode, forKey: "tunnel_mode") } }
    /** Parkplatz bei Ankunft merken, Auto-Symbol auf der Karte. */
    @Published var parkingMemory: Bool { didSet { defaults.set(parkingMemory, forKey: "parking_memory") } }
    /** Parkuhr: Fußweg zum Auto einrechnen, Restzeit unter der Suchleiste. */
    @Published var parkingTimerWalk: Bool { didSet { defaults.set(parkingTimerWalk, forKey: "parking_timer_walk") } }
    @Published var parkingTimerOnMap: Bool { didSet { defaults.set(parkingTimerOnMap, forKey: "parking_timer_on_map") } }
    /** Aus anderen Apps geteilte Orte übernehmen; [sharedPlaceRoute] = gleich Route berechnen. */
    @Published var sharedPlaces: Bool { didSet { defaults.set(sharedPlaces, forKey: "shared_places") } }
    @Published var sharedPlaceRoute: Bool { didSet { defaults.set(sharedPlaceRoute, forKey: "shared_place_route") } }
    @Published var alternativeRoutes: Bool { didSet { defaults.set(alternativeRoutes, forKey: "alternative_routes") } }
    /** Offline-Straßennetz inkl. reiner Rad-/Fußwege (≈2,7× Daten, deutlich langsamer). */
    @Published var offlinePaths: Bool { didSet { defaults.set(offlinePaths, forKey: "offline_paths") } }
    /** Quelle des Offline-Straßennetzes (Kartenkacheln oder Overpass). */
    @Published var offlineRoadSource: OfflineRoadSource { didSet { defaults.set(offlineRoadSource.rawValue, forKey: OfflineRoadSource.settingsKey) } }
    /** Karte nur aus Offline-Paketen (siehe NetworkPolicy). */
    @Published var offlineMapsOnly: Bool { didSet { defaults.set(offlineMapsOnly, forKey: NetworkPolicy.offlineMapsKey) } }
    /** Gar keine Internetanfragen (Routing/Suche nur offline). */
    @Published var fullyOffline: Bool { didSet { defaults.set(fullyOffline, forKey: NetworkPolicy.fullyOfflineKey) } }
    /** Neues Design der Offline-Karten (Beta). */
    @Published var offlineNewDesign: Bool { didSet { defaults.set(offlineNewDesign, forKey: "offline_new_design") } }
    /** Beim Bau von Straßennetz/Suchdaten Laden- und Bauen-Zeiten zeigen. */
    @Published var offlineBuildDetails: Bool { didSet { defaults.set(offlineBuildDetails, forKey: "offline_build_details") } }

    // Sprachausgabe
    @Published var voiceEnabled: Bool { didSet { defaults.set(voiceEnabled, forKey: "voice_enabled") } }
    @Published var speechVolume: Float { didSet { defaults.set(speechVolume, forKey: "speech_volume") } }
    @Published var preAnnouncements: Bool { didSet { defaults.set(preAnnouncements, forKey: "pre_announcements") } }
    @Published var chainAnnouncements: Bool { didSet { defaults.set(chainAnnouncements, forKey: "chain_announcements") } }
    @Published var duckMusic: Bool { didSet { defaults.set(duckMusic, forKey: "duck_music") } }
    /** Mit der eigenen, aufgenommenen Stimme ansagen (Bausteine aus dem App-Ordner). */
    @Published var customVoice: Bool { didSet { defaults.set(customVoice, forKey: "custom_voice") } }
    /** Kurze Ansagen: „Jetzt links abbiegen“ statt ganzer Sätze, ohne Straßennamen. */
    @Published var shortAnnouncements: Bool { didSet { defaults.set(shortAnnouncements, forKey: "short_announcements") } }

    /** Navigation auf Sperrbildschirm + Dynamic Island (Live-Aktivität). */
    @Published var liveActivityEnabled: Bool { didSet { defaults.set(liveActivityEnabled, forKey: "live_activity") } }
    /** Dynamic Island (aufgezogen): Fortschrittsbalken, Tempolimit-Schild, Ausfahrtsnummer im Kreisverkehr. */
    @Published var islandProgress: Bool { didSet { defaults.set(islandProgress, forKey: "island_progress") } }
    @Published var islandSpeedLimit: Bool { didSet { defaults.set(islandSpeedLimit, forKey: "island_speed_limit") } }
    @Published var islandRoundaboutExit: Bool { didSet { defaults.set(islandRoundaboutExit, forKey: "island_roundabout_exit") } }
    /** Nach dem Teilen der Ankunftszeit erinnern, wenn sie sich um > 5 min verschiebt. */
    @Published var etaSharePrompt: Bool { didSet { defaults.set(etaSharePrompt, forKey: "eta_share_prompt") } }
    /** „Auf der Route suchen“: wie weit voraus (km) und wie weit neben der Route (m). */
    @Published var alongRouteKm: Int { didSet { defaults.set(alongRouteKm, forKey: "along_route_km") } }
    @Published var alongRouteCorridor: Int { didSet { defaults.set(alongRouteCorridor, forKey: "along_route_corridor") } }
    /** Favoriten, Routen, Fahrtenbuch und Parkplatz über iCloud abgleichen (siehe `CloudSync`). */
    @Published var iCloudSync: Bool { didSet { defaults.set(iCloudSync, forKey: CloudSync.settingsKey); CloudSync.setEnabled(iCloudSync) } }
    /** Route meiden (nur Auto, online): Maut, Autobahn, Fähren. */
    @Published var avoidTolls: Bool { didSet { defaults.set(avoidTolls, forKey: "avoid_tolls") } }
    @Published var avoidMotorways: Bool { didSet { defaults.set(avoidMotorways, forKey: "avoid_motorways") } }
    @Published var avoidFerries: Bool { didSet { defaults.set(avoidFerries, forKey: "avoid_ferries") } }
    /** Navigation auf dem Sperrbildschirm: Mitteilung oder wie ein Musik-Player (LockScreenNav). */
    @Published var lockScreenMode: LockScreenMode { didSet { defaults.set(lockScreenMode.rawValue, forKey: "lock_screen_mode") } }
    /** Eigener OpenRouteService-Schlüssel für „Meiden“ (siehe RouteAvoid.swift). */
    @Published var orsKey: String { didSet { defaults.set(orsKey, forKey: OpenRouteServiceClient.keyDefaultsKey) } }
    var avoidOptions: RouteAvoidOptions {
        RouteAvoidOptions(tolls: avoidTolls, motorways: avoidMotorways, ferries: avoidFerries,
                          vehicle: vehicleProfile ? VehicleDimensions(height: vehicleHeight, width: vehicleWidth, length: vehicleLength, weight: vehicleWeight) : nil)
    }
    /** Wetter entlang der Route im Routen-Panel (Open-Meteo). */
    @Published var routeWeather: Bool { didSet { defaults.set(routeWeather, forKey: "route_weather") } }
    /** Wetter-Knopf rechts auf der Karte (hier jetzt/in 1 Stunde + auf der Strecke). */
    @Published var weatherButton: Bool { didSet { defaults.set(weatherButton, forKey: "weather_button") } }
    /** Originalspur einer GPX-Tour gestrichelt auf der Karte. */
    @Published var showTourTrack: Bool { didSet { defaults.set(showTourTrack, forKey: "show_tour_track") } }
    /** Navigations-Widget (Homescreen) mit Daten versorgen — Ersatz für Bild-im-Bild. */
    @Published var navWidgetEnabled: Bool { didSet { defaults.set(navWidgetEnabled, forKey: "nav_widget") } }
    /** Gefahrene Strecke + Tempo im Fahrtenbuch speichern (GPX-Export). */
    @Published var recordTracks: Bool { didSet { defaults.set(recordTracks, forKey: "record_tracks") } }
    /** Ansagen in der Stadt etwas leiser, auf der Autobahn voll laut. */
    @Published var speedAdaptiveVolume: Bool { didSet { defaults.set(speedAdaptiveVolume, forKey: "speed_volume") } }

    // Suche & Orte
    @Published var showOpenStatus: Bool { didSet { defaults.set(showOpenStatus, forKey: "show_open_status") } }
    /** Eigener Tankerkönig-API-Schlüssel; leer = Tankstellen ohne Preise (OpenStreetMap). */
    @Published var tankerkoenigKey: String { didSet { defaults.set(tankerkoenigKey, forKey: "tankerkoenig_key") } }
    @Published var fuelType: FuelType { didSet { defaults.set(fuelType.rawValue, forKey: "fuel_type") } }
    @Published var fuelSortByPrice: Bool { didSet { defaults.set(fuelSortByPrice, forKey: "fuel_sort_price") } }
    /** Preise als Tankstellen-Preistafel („1,73⁹“) statt als Text — von `FuelPriceView` per @AppStorage gelesen. */
    @Published var fuelPriceSign: Bool { didSet { defaults.set(fuelPriceSign, forKey: "fuel_price_sign") } }
    /** Gefahrenstellen aus OSM (Bahnübergang, Schule, Schwelle, Gefahrzeichen) anzeigen + ansagen. */
    @Published var hazardWarnings: Bool { didSet { defaults.set(hazardWarnings, forKey: "hazard_warnings") } }
    /** Blitzer (OSM `highway=speed_camera`) auf der Route anzeigen + ansagen. Standard aus: in
     *  Deutschland (§ 23 StVO) und einigen Ländern ist die Warnung vor Messstellen für Fahrer verboten. */
    @Published var speedCameraWarnings: Bool { didSet { defaults.set(speedCameraWarnings, forKey: "speed_camera_warnings") } }
    /** Auf der Autobahn vor der eigenen Ausfahrt ansagen, auf welche Spur man sich einordnen soll. */
    @Published var exitLaneHint: Bool { didSet { defaults.set(exitLaneHint, forKey: "exit_lane_hint") } }
    /** Pausen-Erinnerung nach so vielen Minuten reiner Fahrzeit; 0 = aus. */
    @Published var breakReminderMinutes: Int { didSet { defaults.set(breakReminderMinutes, forKey: "break_reminder_minutes") } }
    /** Toleranz der Tempo-Warnung je Straßenart (statt einer festen Toleranz). */
    @Published var speedToleranceByRoad: Bool { didSet { defaults.set(speedToleranceByRoad, forKey: "speed_tol_by_road") } }
    @Published var speedToleranceCity: Int { didSet { defaults.set(speedToleranceCity, forKey: "speed_tol_city") } }
    @Published var speedToleranceRural: Int { didSet { defaults.set(speedToleranceRural, forKey: "speed_tol_rural") } }
    @Published var speedToleranceMotorway: Int { didSet { defaults.set(speedToleranceMotorway, forKey: "speed_tol_motorway") } }

    /** Toleranz (km/h) für ein Limit: je Straßenart (Ort ≤ 50, Landstraße, Autobahn) oder die feste. */
    func tolerance(limit: Int, motorway: Bool) -> Int {
        guard speedToleranceByRoad else { return speedTolerance }
        if motorway || limit > 100 { return speedToleranceMotorway }
        return limit <= 50 ? speedToleranceCity : speedToleranceRural
    }
    /** Scharfe Kurven (aus der Routenlinie) außerorts ansagen. */
    @Published var curveWarnings: Bool { didSet { defaults.set(curveWarnings, forKey: "curve_warnings") } }
    // Verkehrslage (Autobahn GmbH, nur deutsche Autobahnen)
    /** Stau, stockender Verkehr, Unfall auf der Route: Hinweis in der Navi-Leiste. */
    @Published var trafficJams: Bool { didSet { defaults.set(trafficJams, forKey: "traffic_jams") } }
    /** Vollsperrungen und gesperrte Ausfahrten auf der Route. */
    @Published var trafficClosures: Bool { didSet { defaults.set(trafficClosures, forKey: "traffic_closures") } }
    /** Baustellen auf der Route (aktuell gültige). */
    @Published var trafficRoadworks: Bool { didSet { defaults.set(trafficRoadworks, forKey: "traffic_roadworks") } }
    /** Verkehrsmeldungen auch ansagen (sonst nur anzeigen). */
    @Published var trafficVoice: Bool { didSet { defaults.set(trafficVoice, forKey: "traffic_voice") } }
    /** Gemeldeten Reisezeitverlust in die Ankunftszeit einrechnen. */
    @Published var trafficDelayEta: Bool { didSet { defaults.set(trafficDelayEta, forKey: "traffic_delay_eta") } }
    /** Meldungen als farbige Linien auf der Karte. */
    @Published var trafficOnMap: Bool { didSet { defaults.set(trafficOnMap, forKey: "traffic_on_map") } }
    /** Verkehrslage im Routen-Panel vor dem Start (mit Liste). */
    @Published var trafficRoutePanel: Bool { didSet { defaults.set(trafficRoutePanel, forKey: "traffic_route_panel") } }
    /** „Sperrung umfahren“ anbieten, wenn eine Vollsperrung auf der Route liegt. */
    @Published var trafficDetour: Bool { didSet { defaults.set(trafficDetour, forKey: "traffic_detour") } }
    /** Ladesäulen an der Autobahn auf der Karte. */
    @Published var trafficChargers: Bool { didSet { defaults.set(trafficChargers, forKey: "traffic_chargers") } }
    /** Rast- und Lkw-Parkplätze an der Autobahn auf der Karte. */
    @Published var trafficParking: Bool { didSet { defaults.set(trafficParking, forKey: "traffic_parking") } }

    /** Während der Fahrt eine Umfahrung vorschlagen, wenn ein Stau voraus Zeit kostet. */
    @Published var trafficJamDetour: Bool { didSet { defaults.set(trafficJamDetour, forKey: "traffic_jam_detour") } }
    /** Umfahrung ohne Nachfrage übernehmen. */
    @Published var trafficJamDetourAuto: Bool { didSet { defaults.set(trafficJamDetourAuto, forKey: "traffic_jam_detour_auto") } }
    /** So viele Minuten muss die Umfahrung mindestens sparen. */
    @Published var trafficJamDetourMinutes: Int { didSet { defaults.set(trafficJamDetourMinutes, forKey: "traffic_jam_detour_minutes") } }

    /** Irgendeine Funktion der Verkehrslage braucht Daten. */
    var trafficAnyEnabled: Bool {
        trafficJams || trafficClosures || trafficRoadworks || trafficDelayEta || trafficOnMap || trafficRoutePanel
            || trafficDetour || trafficChargers || trafficParking || trafficJamDetour
    }

    // Ziele
    /** „Zurück zum Start“ unter der Suchleiste anbieten (nach einer Fahrt, bis 24 h danach). */
    @Published var returnTripChip: Bool { didSet { defaults.set(returnTripChip, forKey: "return_trip_chip") } }
    /** „Reihenfolge optimieren“ in der Zielliste (ab zwei Zwischenstopps). */
    @Published var optimizeStopsButton: Bool { didSet { defaults.set(optimizeStopsButton, forKey: "optimize_stops") } }
    /** Nach dem Umsortieren der Ziele die Route gleich neu berechnen. */
    @Published var recalcAfterReorder: Bool { didSet { defaults.set(recalcAfterReorder, forKey: "recalc_after_reorder") } }

    /** Hinweis + Ansage, wenn tief stehende Sonne von vorn blendet. */
    @Published var sunGlareWarning: Bool { didSet { defaults.set(sunGlareWarning, forKey: "sun_glare_warning") } }
    /** „Route offline sichern“ im Routen-Panel (Korridor-Paket entlang der Route). */
    @Published var routeOffline: Bool { didSet { defaults.set(routeOffline, forKey: "route_offline") } }
    /** „Ankommen um …“ im Routen-Panel (Losfahrzeit + Erinnerung). */
    @Published var arrivalPlanner: Bool { didSet { defaults.set(arrivalPlanner, forKey: "arrival_planner") } }
    /** Termine mit Ort aus dem Kalender als Ziel anbieten. */
    @Published var calendarTrips: Bool { didSet { defaults.set(calendarTrips, forKey: "calendar_trips") } }
    /** Puffer auf die Fahrzeit (Minuten) — OSRM kennt keinen Verkehr. */
    @Published var departureBuffer: Int { didSet { defaults.set(departureBuffer, forKey: "departure_buffer") } }
    /** Spritkosten je Route + im Fahrtenbuch (nur Profil Auto). */
    @Published var fuelCostEnabled: Bool { didSet { defaults.set(fuelCostEnabled, forKey: "fuel_cost") } }
    /** Verbrauch in l/100 km. */
    @Published var fuelConsumption: Double { didSet { defaults.set(fuelConsumption, forKey: "fuel_consumption") } }
    /** Eigener Literpreis (ohne Tankerkönig-Schlüssel bzw. wenn keine Preise kommen). */
    @Published var fuelPriceManual: Double { didSet { defaults.set(fuelPriceManual, forKey: "fuel_price_manual") } }

    /** Bildrate der Karte: 30 (sparsamer) oder 60 (flüssiger). */
    static let defaultFps = 60
    @Published var glassFps: Int { didSet { defaults.set(glassFps, forKey: "glass_fps") } }

    init() {
        mapEngine = MapEngine(rawValue: defaults.string(forKey: "map_engine") ?? "") ?? .vector
        mapTheme = MapTheme(rawValue: defaults.string(forKey: "map_theme") ?? "") ?? .system
        accentHex = Self.storedColor(ColorKeys.accent, legacy: ColorKeys.migrateAccent(defaults.string(forKey: "ui_accent_color")), default: ColorKeys.defaultAccent)
        routePreviewEnabled = defaults.object(forKey: "route_preview") as? Bool ?? true
        recentSearchesEnabled = defaults.object(forKey: "recent_searches") as? Bool ?? true
        routingProfile = RoutingProfile(rawValue: defaults.string(forKey: "routing_profile") ?? "") ?? .car
        emphasizeStreetNames = defaults.object(forKey: "emphasize_street_names") as? Bool ?? true
        voiceIdentifier = defaults.string(forKey: "voice_identifier") ?? ""
        speechRate = defaults.object(forKey: "speech_rate") as? Float ?? SpeechService.defaultRate
        storyVoiceIdentifier = defaults.string(forKey: "story_voice_identifier") ?? ""
        storyRate = defaults.object(forKey: "story_rate") as? Float ?? SpeechService.defaultStoryRate
        showSpeedLimit = defaults.object(forKey: "show_speed_limit") as? Bool ?? true
        speedWarning = defaults.object(forKey: "speed_warning") as? Bool ?? true
        showCurrentSpeed = defaults.object(forKey: "show_current_speed") as? Bool ?? true
        speedInFreeMode = defaults.object(forKey: "speed_free_mode") as? Bool ?? true
        speedTolerance = defaults.object(forKey: "speed_tolerance") as? Int ?? 3
        start3D = defaults.object(forKey: "start_3d") as? Bool ?? true
        buildings3D = defaults.object(forKey: "buildings_3d") as? Bool ?? true
        busStops = defaults.object(forKey: "bus_stops") as? Bool ?? false
        railStops = defaults.object(forKey: "rail_stops") as? Bool ?? true
        wrongWayWarning = defaults.object(forKey: "wrong_way_warning") as? Bool ?? true
        destinationParking = defaults.object(forKey: "destination_parking") as? Bool ?? true
        vehicleProfile = defaults.object(forKey: "vehicle_profile") as? Bool ?? false
        vehicleHeight = defaults.object(forKey: "vehicle_height") as? Double ?? 3.0
        vehicleWidth = defaults.object(forKey: "vehicle_width") as? Double ?? 2.3
        vehicleLength = defaults.object(forKey: "vehicle_length") as? Double ?? 7.0
        vehicleWeight = defaults.object(forKey: "vehicle_weight") as? Double ?? 3.5
        rainRadar = defaults.object(forKey: "rain_radar") as? Bool ?? false
        rainRadarGermany = defaults.object(forKey: "rain_radar_germany") as? Bool ?? false
        rainRadarRadius = defaults.object(forKey: "rain_radar_radius") as? Double ?? 75
        contactSearch = defaults.object(forKey: "contact_search") as? Bool ?? false
        placeListsEnabled = defaults.object(forKey: "place_lists") as? Bool ?? true
        tripSpeedChart = defaults.object(forKey: "trip_speed_chart") as? Bool ?? true
        yearReview = defaults.object(forKey: "year_review") as? Bool ?? true
        fuelPriceNearest = defaults.object(forKey: "fuel_price_nearest") as? Bool ?? true
        demoDrive = defaults.object(forKey: "demo_drive") as? Bool ?? true
        demoDriveVoice = defaults.object(forKey: "demo_drive_voice") as? Bool ?? true
        rescueLane = defaults.object(forKey: "rescue_lane") as? Bool ?? true
        rescueLaneVoice = defaults.object(forKey: "rescue_lane_voice") as? Bool ?? true
        rescueLaneSlow = defaults.object(forKey: "rescue_lane_slow") as? Bool ?? true
        weatherWarnings = defaults.object(forKey: "weather_warnings") as? Bool ?? true
        weatherWarningsVoice = defaults.object(forKey: "weather_warnings_voice") as? Bool ?? true
        weatherWarningsBanner = defaults.object(forKey: "weather_warnings_banner") as? Bool ?? true
        weatherWarningsPanel = defaults.object(forKey: "weather_warnings_panel") as? Bool ?? true
        weatherWarningLevel = defaults.object(forKey: "weather_warning_level") as? Int ?? 2
        plateGame = defaults.object(forKey: "plate_game") as? Bool ?? true
        plateForeign = defaults.object(forKey: "plate_foreign") as? Bool ?? true
        plateVoice = defaults.object(forKey: "plate_voice") as? Bool ?? true
        plateVoiceIdentifier = defaults.string(forKey: "plate_voice_identifier") ?? ""
        drivingStyle = defaults.object(forKey: "driving_style") as? Bool ?? true
        drivingStyleMap = defaults.object(forKey: "driving_style_map") as? Bool ?? true
        drivingStyleWeeks = defaults.object(forKey: "driving_style_weeks") as? Bool ?? true
        weatherWarningsDisabled = defaults.stringArray(forKey: "weather_warnings_disabled") ?? []
        travelGuide = defaults.object(forKey: "travel_guide") as? Bool ?? false
        guideSkipHeard = defaults.object(forKey: "guide_skip_heard") as? Bool ?? true
        guideFreeDrive = defaults.object(forKey: "guide_free_drive") as? Bool ?? true
        borderCountries = defaults.object(forKey: "border_countries") as? Bool ?? true
        borderStates = defaults.object(forKey: "border_states") as? Bool ?? true
        borderRules = defaults.object(forKey: "border_rules") as? Bool ?? true
        borderVoice = defaults.object(forKey: "border_voice") as? Bool ?? true
        fuelPlanner = defaults.object(forKey: "fuel_planner") as? Bool ?? true
        breakPlanner = defaults.object(forKey: "break_planner") as? Bool ?? true
        journeyMilestones = defaults.object(forKey: "journey_milestones") as? Bool ?? true
        kidsView = defaults.object(forKey: "kids_view") as? Bool ?? true
        badges = defaults.object(forKey: "journey_badges") as? Bool ?? true
        tripPoster = defaults.object(forKey: "trip_poster") as? Bool ?? true
        fuelRangeKm = defaults.object(forKey: "fuel_range_km") as? Double ?? 400
        fuelReserveKm = defaults.object(forKey: "fuel_reserve_km") as? Double ?? 50
        fuelTankLiters = defaults.object(forKey: "fuel_tank_liters") as? Double ?? 45
        breakPlanMinutes = defaults.object(forKey: "break_plan_minutes") as? Int ?? 120
        breakWishes = defaults.stringArray(forKey: "break_wishes") ?? ["toilets"]
        kidsFigure = defaults.string(forKey: "kids_figure") ?? "🦊"
        guideFrequency = GuideFrequency(rawValue: defaults.string(forKey: "guide_frequency") ?? "") ?? .normal
        guideLength = GuideLength(rawValue: defaults.string(forKey: "guide_length") ?? "") ?? .medium
        guideDisabled = defaults.stringArray(forKey: "guide_disabled") ?? []
        widerMotorways = defaults.object(forKey: "wider_motorways") as? Bool ?? true
        poiTapEnabled = defaults.object(forKey: "poi_tap") as? Bool ?? true
        favoritesOnMap = defaults.object(forKey: "favorites_on_map") as? Bool ?? true
        snapToRoad = defaults.object(forKey: "snap_to_road") as? Bool ?? true
        compassWhenIdle = defaults.object(forKey: "compass_idle") as? Bool ?? true
        showCompassButton = defaults.object(forKey: "show_compass_button") as? Bool ?? true
        osmRotatable = defaults.object(forKey: "osm_rotatable") as? Bool ?? true
        routeHex = Self.storedColor(ColorKeys.route, legacy: ColorKeys.migrateMapColor(defaults.string(forKey: "route_color")), default: ColorKeys.defaultRoute)
        puckHex = Self.storedColor(ColorKeys.puck, legacy: ColorKeys.migrateMapColor(defaults.string(forKey: "puck_color")), default: ColorKeys.defaultPuck)
        speedSignHex = Self.storedColor(ColorKeys.speedSign, legacy: nil, default: ColorKeys.defaultSpeedSign)
        speedingHex = Self.storedColor(ColorKeys.speeding, legacy: nil, default: ColorKeys.defaultSpeeding)
        hudBackgroundHex = Self.optionalColor(ColorKeys.hudBackground)
        hudTextHex = Self.optionalColor(ColorKeys.hudText)
        buttonTextHex = Self.optionalColor(ColorKeys.buttonText)
        textTintHex = Self.optionalColor(ColorKeys.textTint)
        hudOpacity = defaults.object(forKey: "hud_opacity") as? Double ?? 0.88
        largeHud = defaults.object(forKey: "large_hud") as? Bool ?? false
        liquidGlass = defaults.object(forKey: LiquidGlass.settingsKey) as? Bool ?? true
        newDesign = defaults.object(forKey: "new_design") as? Bool ?? false
        barWidgets = defaults.object(forKey: "bar_widgets") as? Bool ?? false
        barMusicShown = defaults.object(forKey: "bar_music_shown") as? Bool ?? true
        barWeatherShown = defaults.object(forKey: "bar_weather_shown") as? Bool ?? true
        seasonalDecor = defaults.object(forKey: "seasonal_decor") as? Bool ?? true
        seasonalParticles = defaults.object(forKey: "seasonal_particles") as? Bool ?? true
        seasonalMapParticles = defaults.object(forKey: "seasonal_map_particles") as? Bool ?? true
        seasonalAppIcon = defaults.object(forKey: "seasonal_app_icon") as? Bool ?? true
        seasonalNavMascot = defaults.object(forKey: "seasonal_nav_mascot") as? Bool ?? true
        seasonalLogo = defaults.object(forKey: "seasonal_logo") as? Bool ?? true
        osmReport = defaults.object(forKey: "osm_report") as? Bool ?? true
        osmNotesOnMap = defaults.object(forKey: "osm_notes_map") as? Bool ?? false
        osmSpeedFix = defaults.object(forKey: "osm_speed_fix") as? Bool ?? true
        keepScreenOn = defaults.object(forKey: "keep_screen_on") as? Bool ?? true
        autoZoom = defaults.object(forKey: "auto_zoom") as? Bool ?? true
        laneGuidance = defaults.object(forKey: "lane_guidance") as? Bool ?? true
        smoothPuck = defaults.object(forKey: "smooth_puck") as? Bool ?? true
        navPuckLow = defaults.object(forKey: "nav_puck_low") as? Bool ?? true
        showRoadName = defaults.object(forKey: "show_road_name") as? Bool ?? true
        roadNameFreeMode = defaults.object(forKey: "road_name_free") as? Bool ?? true
        autoReroute = defaults.object(forKey: "auto_reroute") as? Bool ?? true
        rerouteUTurn = defaults.object(forKey: "reroute_uturn") as? Bool ?? false
        learnRoutes = defaults.object(forKey: "learn_routes") as? Bool ?? true
        preferShorterRoute = defaults.object(forKey: "prefer_shorter_route") as? Bool ?? false
        shortAnnouncements = defaults.object(forKey: "short_announcements") as? Bool ?? false
        customVoice = defaults.object(forKey: "custom_voice") as? Bool ?? false
        junctionView = defaults.object(forKey: "junction_view") as? Bool ?? true
        maneuverArrow = defaults.object(forKey: "maneuver_arrow") as? Bool ?? true
        motorwayBar = defaults.object(forKey: "motorway_bar") as? Bool ?? true
        restAreaPanel = defaults.object(forKey: "rest_area_panel") as? Bool ?? true
        headUpMirror = defaults.object(forKey: "head_up_mirror") as? Bool ?? true
        restScreenSeconds = defaults.object(forKey: "rest_screen_seconds") as? Int ?? 20
        restScreenOnUnlock = defaults.object(forKey: "rest_screen_on_unlock") as? Bool ?? true
        musicButton = defaults.object(forKey: "music_button") as? Bool ?? true
        musicSkipSeconds = defaults.object(forKey: "music_skip_seconds") as? Int ?? 15
        musicShuffle = defaults.object(forKey: "music_shuffle") as? Bool ?? false
        musicShowNext = defaults.object(forKey: "music_show_next") as? Bool ?? true
        tunnelMode = defaults.object(forKey: "tunnel_mode") as? Bool ?? true
        parkingMemory = defaults.object(forKey: "parking_memory") as? Bool ?? true
        parkingTimerWalk = defaults.object(forKey: "parking_timer_walk") as? Bool ?? true
        parkingTimerOnMap = defaults.object(forKey: "parking_timer_on_map") as? Bool ?? true
        sharedPlaces = defaults.object(forKey: "shared_places") as? Bool ?? true
        sharedPlaceRoute = defaults.object(forKey: "shared_place_route") as? Bool ?? true
        alternativeRoutes = defaults.object(forKey: "alternative_routes") as? Bool ?? true
        offlinePaths = defaults.object(forKey: "offline_paths") as? Bool ?? false
        offlineRoadSource = OfflineRoadSource.current
        offlineMapsOnly = defaults.bool(forKey: NetworkPolicy.offlineMapsKey)
        fullyOffline = defaults.bool(forKey: NetworkPolicy.fullyOfflineKey)
        offlineNewDesign = defaults.bool(forKey: "offline_new_design")
        offlineBuildDetails = defaults.object(forKey: "offline_build_details") as? Bool ?? true
        voiceEnabled = defaults.object(forKey: "voice_enabled") as? Bool ?? true
        speechVolume = defaults.object(forKey: "speech_volume") as? Float ?? 1
        preAnnouncements = defaults.object(forKey: "pre_announcements") as? Bool ?? true
        chainAnnouncements = defaults.object(forKey: "chain_announcements") as? Bool ?? true
        duckMusic = defaults.object(forKey: "duck_music") as? Bool ?? true
        showOpenStatus = defaults.object(forKey: "show_open_status") as? Bool ?? true
        liveActivityEnabled = defaults.object(forKey: "live_activity") as? Bool ?? true
        islandProgress = defaults.object(forKey: "island_progress") as? Bool ?? true
        islandSpeedLimit = defaults.object(forKey: "island_speed_limit") as? Bool ?? true
        islandRoundaboutExit = defaults.object(forKey: "island_roundabout_exit") as? Bool ?? true
        etaSharePrompt = defaults.object(forKey: "eta_share_prompt") as? Bool ?? true
        recordTracks = defaults.object(forKey: "record_tracks") as? Bool ?? true
        navWidgetEnabled = defaults.object(forKey: "nav_widget") as? Bool ?? true
        alongRouteKm = defaults.object(forKey: "along_route_km") as? Int ?? 50
        alongRouteCorridor = defaults.object(forKey: "along_route_corridor") as? Int ?? 600
        iCloudSync = defaults.bool(forKey: CloudSync.settingsKey)
        avoidTolls = defaults.bool(forKey: "avoid_tolls")
        avoidMotorways = defaults.bool(forKey: "avoid_motorways")
        avoidFerries = defaults.bool(forKey: "avoid_ferries")
        orsKey = defaults.string(forKey: OpenRouteServiceClient.keyDefaultsKey) ?? ""
        lockScreenMode = LockScreenMode(rawValue: defaults.string(forKey: "lock_screen_mode") ?? "") ?? .off
        routeWeather = defaults.object(forKey: "route_weather") as? Bool ?? true
        weatherButton = defaults.object(forKey: "weather_button") as? Bool ?? true
        showTourTrack = defaults.object(forKey: "show_tour_track") as? Bool ?? true
        speedAdaptiveVolume = defaults.object(forKey: "speed_volume") as? Bool ?? true
        tankerkoenigKey = defaults.string(forKey: "tankerkoenig_key") ?? ""
        fuelType = FuelType(rawValue: defaults.string(forKey: "fuel_type") ?? "") ?? .e10
        fuelSortByPrice = defaults.object(forKey: "fuel_sort_price") as? Bool ?? true
        fuelPriceSign = defaults.object(forKey: "fuel_price_sign") as? Bool ?? true
        fuelCostEnabled = defaults.object(forKey: "fuel_cost") as? Bool ?? true
        arrivalPlanner = defaults.object(forKey: "arrival_planner") as? Bool ?? true
        routeOffline = defaults.object(forKey: "route_offline") as? Bool ?? true
        hazardWarnings = defaults.object(forKey: "hazard_warnings") as? Bool ?? true
        speedCameraWarnings = defaults.bool(forKey: "speed_camera_warnings")
        exitLaneHint = defaults.object(forKey: "exit_lane_hint") as? Bool ?? true
        breakReminderMinutes = defaults.object(forKey: "break_reminder_minutes") as? Int ?? 120
        speedToleranceByRoad = defaults.bool(forKey: "speed_tol_by_road")
        speedToleranceCity = defaults.object(forKey: "speed_tol_city") as? Int ?? 3
        speedToleranceRural = defaults.object(forKey: "speed_tol_rural") as? Int ?? 5
        speedToleranceMotorway = defaults.object(forKey: "speed_tol_motorway") as? Int ?? 8
        curveWarnings = defaults.object(forKey: "curve_warnings") as? Bool ?? true
        sunGlareWarning = defaults.object(forKey: "sun_glare_warning") as? Bool ?? true
        trafficJams = defaults.object(forKey: "traffic_jams") as? Bool ?? true
        trafficClosures = defaults.object(forKey: "traffic_closures") as? Bool ?? true
        trafficRoadworks = defaults.object(forKey: "traffic_roadworks") as? Bool ?? true
        trafficVoice = defaults.object(forKey: "traffic_voice") as? Bool ?? true
        trafficDelayEta = defaults.object(forKey: "traffic_delay_eta") as? Bool ?? true
        trafficOnMap = defaults.object(forKey: "traffic_on_map") as? Bool ?? true
        trafficRoutePanel = defaults.object(forKey: "traffic_route_panel") as? Bool ?? true
        trafficDetour = defaults.object(forKey: "traffic_detour") as? Bool ?? true
        trafficChargers = defaults.bool(forKey: "traffic_chargers")
        trafficParking = defaults.bool(forKey: "traffic_parking")
        trafficJamDetour = defaults.object(forKey: "traffic_jam_detour") as? Bool ?? true
        trafficJamDetourAuto = defaults.bool(forKey: "traffic_jam_detour_auto")
        trafficJamDetourMinutes = defaults.object(forKey: "traffic_jam_detour_minutes") as? Int ?? 5
        returnTripChip = defaults.object(forKey: "return_trip_chip") as? Bool ?? true
        optimizeStopsButton = defaults.object(forKey: "optimize_stops") as? Bool ?? true
        recalcAfterReorder = defaults.object(forKey: "recalc_after_reorder") as? Bool ?? true
        calendarTrips = defaults.object(forKey: "calendar_trips") as? Bool ?? true
        departureBuffer = defaults.object(forKey: "departure_buffer") as? Int ?? 10
        fuelConsumption = defaults.object(forKey: "fuel_consumption") as? Double ?? 6.5
        fuelPriceManual = defaults.object(forKey: "fuel_price_manual") as? Double ?? 1.75
        glassFps = (defaults.object(forKey: "glass_fps") as? Int).map { $0 >= 60 ? 60 : 30 } ?? Self.defaultFps
    }

    // MARK: - Farben

    var accent: Color { Color(hex: accentHex) }
    var resolvedHudBackgroundHex: UInt32 { hudBackgroundHex ?? HexColor.darker(accentHex) }
    var hudBackground: Color { Color(hex: resolvedHudBackgroundHex) }
    var hudText: Color { Color(hex: hudTextHex ?? HexColor.contrastText(on: resolvedHudBackgroundHex)) }
    /** Farbe für Text-Knöpfe/Links/Schalter im jeweiligen Farbschema. */
    func textTintHex(dark: Bool) -> UInt32 { textTintHex ?? HexColor.readable(accentHex, dark: dark) }
    var buttonText: Color { Color(hex: ColorKeys.buttonText(accent: Int(accentHex), buttonText: buttonTextHex.map(Int.init) ?? ColorKeys.auto)) }

    func resetColors() {
        accentHex = ColorKeys.defaultAccent
        routeHex = ColorKeys.defaultRoute
        puckHex = ColorKeys.defaultPuck
        speedSignHex = ColorKeys.defaultSpeedSign
        speedingHex = ColorKeys.defaultSpeeding
        hudBackgroundHex = nil
        hudTextHex = nil
        buttonTextHex = nil
        textTintHex = nil
    }

    /** Gespeicherte Farbe; beim ersten Start nach dem Update aus der alten Farbnamen-Einstellung
     *  übernommen und sofort gespeichert (damit `@AppStorage`-Leser denselben Wert sehen). */
    private static func storedColor(_ key: String, legacy: UInt32?, default fallback: UInt32) -> UInt32 {
        let defaults = UserDefaults.standard
        if let value = defaults.object(forKey: key) as? Int, value >= 0 { return UInt32(value) }
        let value = legacy ?? fallback
        defaults.set(Int(value), forKey: key)
        return value
    }

    private static func optionalColor(_ key: String) -> UInt32? {
        guard let value = UserDefaults.standard.object(forKey: key) as? Int, value >= 0 else { return nil }
        return UInt32(value)
    }

    /** Alle Einstellungen auf Werkseinstellung (Favoriten, Verlauf, Fahrtenbuch, Tankerkönig-Schlüssel bleiben). */
    func resetAll() {
        mapEngine = .vector
        mapTheme = .system
        resetColors()
        routePreviewEnabled = true
        recentSearchesEnabled = true
        routingProfile = .car
        avoidTolls = false
        avoidMotorways = false
        avoidFerries = false
        emphasizeStreetNames = true
        voiceIdentifier = ""
        speechRate = SpeechService.defaultRate
        storyVoiceIdentifier = ""
        storyRate = SpeechService.defaultStoryRate
        showSpeedLimit = true
        speedWarning = true
        showCurrentSpeed = true
        speedInFreeMode = true
        speedTolerance = 3
        start3D = true
        buildings3D = true
        busStops = false
        railStops = true
        wrongWayWarning = true
        destinationParking = true
        vehicleProfile = false
        vehicleHeight = 3.0
        vehicleWidth = 2.3
        vehicleLength = 7.0
        vehicleWeight = 3.5
        rainRadar = false
        rainRadarGermany = false
        rainRadarRadius = 75
        contactSearch = false
        placeListsEnabled = true
        tripSpeedChart = true
        yearReview = true
        fuelPriceNearest = true
        demoDrive = true
        demoDriveVoice = true
        rescueLane = true
        rescueLaneVoice = true
        rescueLaneSlow = true
        weatherWarnings = true
        weatherWarningsVoice = true
        weatherWarningsBanner = true
        weatherWarningsPanel = true
        weatherWarningLevel = 2
        plateGame = true
        plateForeign = true
        plateVoice = true
        plateVoiceIdentifier = ""
        drivingStyle = true
        drivingStyleMap = true
        drivingStyleWeeks = true
        weatherWarningsDisabled = []
        travelGuide = false
        guideSkipHeard = true
        guideFreeDrive = true
        borderCountries = true
        borderStates = true
        borderRules = true
        borderVoice = true
        fuelPlanner = true
        breakPlanner = true
        journeyMilestones = true
        kidsView = true
        badges = true
        tripPoster = true
        fuelRangeKm = 400
        fuelReserveKm = 50
        fuelTankLiters = 45
        breakPlanMinutes = 120
        breakWishes = ["toilets"]
        kidsFigure = "🦊"
        guideFrequency = .normal
        guideLength = .medium
        guideDisabled = []
        widerMotorways = true
        poiTapEnabled = true
        favoritesOnMap = true
        snapToRoad = true
        compassWhenIdle = true
        showCompassButton = true
        osmRotatable = true
        hudOpacity = 0.88
        largeHud = false
        liquidGlass = true
        newDesign = false
        barWidgets = false
        barMusicShown = true
        barWeatherShown = true
        seasonalDecor = true
        seasonalParticles = true
        seasonalMapParticles = true
        seasonalAppIcon = true
        seasonalNavMascot = true
        seasonalLogo = true
        osmReport = true
        osmNotesOnMap = false
        osmSpeedFix = true
        keepScreenOn = true
        autoZoom = true
        laneGuidance = true
        smoothPuck = true
        navPuckLow = true
        showRoadName = true
        roadNameFreeMode = true
        autoReroute = true
        rerouteUTurn = false
        learnRoutes = true
        preferShorterRoute = false
        shortAnnouncements = false
        customVoice = false
        junctionView = true
        maneuverArrow = true
        motorwayBar = true
        restAreaPanel = true
        headUpMirror = true
        restScreenSeconds = 20
        restScreenOnUnlock = true
        musicButton = true
        musicSkipSeconds = 15
        musicShuffle = false
        musicShowNext = true
        tunnelMode = true
        parkingMemory = true
        parkingTimerWalk = true
        parkingTimerOnMap = true
        sharedPlaces = true
        sharedPlaceRoute = true
        alternativeRoutes = true
        offlinePaths = false
        offlineRoadSource = .tiles
        offlineMapsOnly = false
        fullyOffline = false
        offlineNewDesign = false
        offlineBuildDetails = true
        voiceEnabled = true
        speechVolume = 1
        preAnnouncements = true
        chainAnnouncements = true
        duckMusic = true
        showOpenStatus = true
        liveActivityEnabled = true
        islandProgress = true
        islandSpeedLimit = true
        islandRoundaboutExit = true
        etaSharePrompt = true
        recordTracks = true
        navWidgetEnabled = true
        alongRouteKm = 50
        alongRouteCorridor = 600
        routeWeather = true
        weatherButton = true
        showTourTrack = true
        speedAdaptiveVolume = true
        fuelType = .e10
        fuelSortByPrice = true
        fuelPriceSign = true
        fuelCostEnabled = true
        arrivalPlanner = true
        routeOffline = true
        hazardWarnings = true
        speedCameraWarnings = false
        exitLaneHint = true
        breakReminderMinutes = 120
        speedToleranceByRoad = false
        speedToleranceCity = 3
        speedToleranceRural = 5
        speedToleranceMotorway = 8
        curveWarnings = true
        sunGlareWarning = true
        trafficJams = true
        trafficClosures = true
        trafficRoadworks = true
        trafficVoice = true
        trafficDelayEta = true
        trafficOnMap = true
        trafficRoutePanel = true
        trafficDetour = true
        trafficChargers = false
        trafficParking = false
        trafficJamDetour = true
        trafficJamDetourAuto = false
        trafficJamDetourMinutes = 5
        returnTripChip = true
        optimizeStopsButton = true
        recalcAfterReorder = true
        calendarTrips = true
        departureBuffer = 10
        fuelConsumption = 6.5
        fuelPriceManual = 1.75
        glassFps = Self.defaultFps
        // Der Tankerkönig-Schlüssel bleibt (ist eher ein Zugangsdatum als eine Einstellung).
    }
}
