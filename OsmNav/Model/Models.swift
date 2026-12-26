import Foundation
import CoreLocation

/** Engine-unabhängiger Koordinatentyp (Port von `model/LatLon.kt`). Geteilte Logik (Routing,
 *  Fortschritt, Distanzen) arbeitet nur hiermit; die Karte konvertiert an ihren Rändern. */
struct LatLon: Codable, Hashable {
    var latitude: Double
    var longitude: Double

    init(_ latitude: Double, _ longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(coordinate.latitude, coordinate.longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/** Rechteckiger Kartenausschnitt (WGS84-Grad) — z.B. Nominatims `boundingbox`-Feld. */
struct BoundingBox: Codable, Hashable {
    var south: Double
    var north: Double
    var west: Double
    var east: Double
}

struct SearchResult: Codable, Hashable, Identifiable {
    var id: String { "\(displayName)|\(lat)|\(lon)" }
    let displayName: String
    let lat: Double
    let lon: Double
    /** Nur für Verwaltungsgebiete sinnvoll gefüllt — Grundlage für Offline-Kartendownloads. */
    let boundingBox: BoundingBox?
    /** Tankstelle aus Tankerkönig: Sorte (+ Preis, nil = geschlossen) → Preistafel in der Liste. */
    var fuelType: FuelType? = nil
    var fuelPrice: Double? = nil

    var point: LatLon { LatLon(lat, lon) }
}

/** Ein Ziel/Zwischenstopp der aktuellen Route (Port von `Waypoint` aus `WaypointsAdapter.kt`). */
struct Waypoint: Identifiable, Hashable {
    let id = UUID()
    let point: LatLon
    let label: String
}

/** Gespeicherter Ort — [isHome] markiert höchstens einen Eintrag als "Zuhause". */
struct Favorite: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    let point: LatLon
    let isHome: Bool
    // Ab 0.0.9 (optional, ältere Einträge bleiben lesbar):
    /** SF-Symbol für Liste und Karte; nil = Stern bzw. Haus. */
    var symbol: String? = nil
    /** Farbe 0xRRGGBB; nil = Standard (Orange, Zuhause Blau). */
    var colorHex: Int? = nil
    /** Gruppe („Arbeit“, „Familie“); nil/leer = ohne Gruppe. */
    var group: String? = nil

    var displaySymbol: String { symbol ?? (isHome ? "house.fill" : "star.fill") }
    var displayColorHex: Int { colorHex ?? (isHome ? 0x1565C0 : 0xF57C00) }
    var groupName: String? {
        guard let group = group?.trimmingCharacters(in: .whitespaces), !group.isEmpty else { return nil }
        return group
    }
}

/** Auswahl für Favoriten-Symbole und -Farben (alle ab iOS 16 verfügbar). */
enum FavoriteStyle {
    static let symbols = [
        "star.fill", "house.fill", "briefcase.fill", "building.2.fill", "person.2.fill", "heart.fill",
        "cart.fill", "fork.knife", "cup.and.saucer.fill", "figure.run", "dumbbell.fill", "graduationcap.fill",
        "cross.case.fill", "stethoscope", "car.fill", "fuelpump.fill", "parkingsign", "airplane",
        "tram.fill", "leaf.fill", "pawprint.fill", "gamecontroller.fill", "music.note", "book.fill",
        "tent.fill", "mountain.2.fill", "bed.double.fill", "wrench.and.screwdriver.fill", "scissors", "gift.fill",
        "flag.fill", "building.columns.fill"
    ]
    static let colors: [Int] = [0xF57C00, 0xD32F2F, 0xE91E8C, 0x7B3FE4, 0x1565C0, 0x00838F, 0x2E7D32, 0x795548, 0x455A64]
}

/** Eine abgeschlossene Fahrt (nur bei tatsächlicher Ankunft geloggt, nicht bei Abbruch). */
struct Trip: Codable, Identifiable, Hashable {
    let id: String
    let destinationName: String
    /** Geplante Routenlänge (OSRM). */
    let distanceMeters: Double
    let durationSeconds: Double
    let timestamp: Date
    // Ab 0.0.3 (optional, damit ältere gespeicherte Fahrten lesbar bleiben):
    /** Tatsächlich gefahrene Strecke laut GPS. */
    var drivenMeters: Double? = nil
    var averageKmh: Double? = nil
    var maxKmh: Double? = nil
    /** Strecke liegt in [TripTrackStore] (GPX-Export, Karte). */
    var hasTrack: Bool? = nil
    /** Geschätzte Spritkosten in Euro (ab 0.0.9, nur mit Profil Auto). */
    var fuelCost: Double? = nil
    // Ab 0.20.0 (Reise-Abzeichen, Poster):
    /** Durchfahrene Bundesländer/Länder in Reihenfolge („DE-BY“, „AT“). */
    var regions: [String]? = nil
    /** Pausen (Stillstand ab 5 Minuten) und ihre Gesamtdauer in Sekunden. */
    var breaks: Int? = nil
    var breakSeconds: Double? = nil
    /** Gehörte Geschichten des Reiseführers. */
    var stories: Int? = nil
    /** Fahrstil-Auswertung (ab 0.21.0, nur Profil Auto). */
    var style: DrivingStyle? = nil
}

/** Ein aufgezeichneter Streckenpunkt (kompakt gespeichert). */
struct TrackPoint: Codable, Hashable {
    let lat: Double
    let lon: Double
    /** Sekunden seit 1970. */
    let time: Double
    /** km/h laut GPS, nil = unbekannt. */
    let kmh: Double?
    /** Tempolimit an der Stelle, nil = unbekannt (ältere Fahrten haben es nicht). */
    var limit: Int? = nil

    var point: LatLon { LatLon(lat, lon) }
}

// MARK: - OSRM

/** Relevante Felder der OSRM-`/route`-Antwort (Port von `OsrmModels.kt`). */
struct OsrmRoute: Identifiable, Equatable {
    let id = UUID()
    /** Dichte Routengeometrie (`overview=full`). */
    let geometry: [LatLon]
    let legs: [OsrmLeg]
    let distance: Double
    let duration: Double
    /** OSM-Knoten-IDs je Etappe (OSRM `annotations=nodes`, nur Auto) — für die Tempolimits.
     *  Leer bei Offline-Routen. */
    var nodeLegs: [[Int64]] = []

    static func == (lhs: OsrmRoute, rhs: OsrmRoute) -> Bool { lhs.id == rhs.id }
}

struct OsrmLeg {
    let steps: [OsrmStep]
}

struct OsrmStep {
    let maneuver: OsrmManeuver
    let name: String
    let distance: Double
    let duration: Double
    /** Nur bei Autobahnausfahrten/-verzweigungen vorhanden. */
    let destinations: String?
    let exits: String?
    /** Fahrstreifen an der Kreuzung dieses Schritts (links->rechts), nur bei `turn:lanes` in OSM. */
    let lanes: [OsrmLane]?
    /** Straßennummer („A 4“, „B 6“), nur online (OSRM `ref`). */
    var ref: String? = nil
}

struct OsrmLane: Hashable {
    let indications: [String]
    let valid: Bool
}

struct OsrmManeuver {
    let type: String
    let modifier: String?
    let exit: Int?
    let location: LatLon
}
