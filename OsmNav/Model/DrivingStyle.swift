import Foundation

/** Starkes Bremsen, starkes Beschleunigen oder eine schnell gefahrene Kurve. Ohne Ort gespeichert. */
struct DriveEvent: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case brake, accelerate, corner

        var label: String {
            switch self {
            case .brake: return L("Starkes Bremsen")
            case .accelerate: return L("Starkes Beschleunigen")
            case .corner: return L("Schnelle Kurve")
            }
        }
        var symbol: String {
            switch self {
            case .brake: return "exclamationmark.octagon.fill"
            case .accelerate: return "speedometer"
            case .corner: return "arrow.turn.up.right"
            }
        }
        var colorHex: UInt32 {
            switch self {
            case .brake: return 0xD32F2F
            case .accelerate: return 0xF57C00
            case .corner: return 0x7B3FE4
            }
        }
    }

    let kind: Kind
    /** Sekunden seit 1970. */
    let time: Double
    /** Stärkster Wert in m/s². */
    var value: Double
    let kmh: Double
}

/** Ereignis auf der Karte der Fahrt. */
struct DriveEventOnMap: Equatable {
    let kind: DriveEvent.Kind
    let point: LatLon

    /** Sucht zu jedem Ereignis den zeitlich nächsten Streckenpunkt (höchstens 15 s entfernt). */
    static func place(_ events: [DriveEvent], on track: [TrackPoint]) -> [DriveEventOnMap] {
        events.compactMap { event in
            guard let nearest = track.min(by: { abs($0.time - event.time) < abs($1.time - event.time) }),
                  abs(nearest.time - event.time) <= 15 else { return nil }
            return DriveEventOnMap(kind: event.kind, point: nearest.point)
        }
    }
}

/** Auswertung einer Fahrt (liegt an der Fahrt im Fahrtenbuch). */
struct DrivingStyle: Codable, Hashable {
    let events: [DriveEvent]
    let kilometers: Double

    /** Darunter sagt eine Note nichts aus. */
    static let minimumKilometers = 3.0

    func count(_ kind: DriveEvent.Kind) -> Int { events.filter { $0.kind == kind }.count }

    /** 0–100, 100 = ganz ruhig; nil = Fahrt zu kurz. Sehr starke Ereignisse zählen doppelt. */
    var score: Int? { Self.score(events: events, kilometers: kilometers) }

    static func score(events: [DriveEvent], kilometers: Double) -> Int? {
        guard kilometers >= minimumKilometers else { return nil }
        let weight = events.reduce(0.0) { $0 + ($1.value >= 4.5 ? 2 : 1) }
        return max(0, min(100, Int((100 - weight / kilometers * 100).rounded())))
    }

    static func label(_ score: Int) -> String {
        switch score {
        case 90...: return L("Sehr ruhig")
        case 75..<90: return L("Ruhig")
        case 50..<75: return L("Zügig")
        default: return L("Unruhig")
        }
    }

    static func colorHex(_ score: Int) -> UInt32 {
        switch score {
        case 75...: return 0x2E7D32
        case 50..<75: return 0xF57C00
        default: return 0xD32F2F
        }
    }

    /** Eine Kalenderwoche für die Übersicht. */
    struct Week: Identifiable, Equatable {
        let start: Date
        let score: Int
        let kilometers: Double
        let events: Int
        var id: Date { start }
    }

    /** Die letzten [count] Wochen mit Auswertung, älteste zuerst. */
    static func weeks(_ trips: [(date: Date, style: DrivingStyle)], count: Int = 8, calendar: Calendar = .current) -> [Week] {
        var groups: [Date: [DrivingStyle]] = [:]
        for trip in trips {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: trip.date)?.start else { continue }
            groups[start, default: []].append(trip.style)
        }
        let weeks = groups.compactMap { start, styles -> Week? in
            let km = styles.reduce(0) { $0 + $1.kilometers }
            let events = styles.flatMap(\.events)
            guard let score = score(events: events, kilometers: km) else { return nil }
            return Week(start: start, score: score, kilometers: km, events: events.count)
        }
        return Array(weeks.sorted { $0.start < $1.start }.suffix(count))
    }
}

/**
 * Erkennt die Ereignisse aus Tempo und Kurs des GPS. Gerechnet wird über rund 2 Sekunden, sonst
 * gäbe das Rauschen einzelner Messungen Fehlalarme. Schwellen: Bremsen 3,0, Beschleunigen 2,5,
 * quer 3,5 m/s² (ruhiges Fahren liegt meist unter 2).
 */
struct DrivingStyleMonitor {
    private struct Sample { let time: Double; let speed: Double; let course: Double? }

    private static let brake = 3.0, accelerate = 2.5, corner = 3.5
    /** Gleiche Ereignisse so kurz hintereinander sind eins. */
    private static let merge = 6.0

    private var samples: [Sample] = []
    private(set) var events: [DriveEvent] = []
    private(set) var meters = 0.0

    /** Alle Werte in m, m/s, Grad und Sekunden; [course] nil oder negativ = unbekannt. */
    mutating func add(speed: Double, course: Double?, accuracy: Double, time: Double) {
        guard speed >= 0, accuracy >= 0, accuracy <= 20 else {
            samples.removeAll()
            return
        }
        if let last = samples.last {
            let gap = time - last.time
            guard gap > 0 else { return }
            if gap > 4 { samples.removeAll() } else { meters += (speed + last.speed) / 2 * gap }
        }
        samples.append(Sample(time: time, speed: speed, course: course.flatMap { $0 >= 0 ? $0 : nil }))
        while samples.count > 1, time - samples[1].time >= 1.8 { samples.removeFirst() }
        guard let first = samples.first, samples.count >= 2 else { return }
        let span = time - first.time
        guard span >= 1.8, span <= 5 else { return }

        let change = (speed - first.speed) / span
        // Fehlmessungen: mehr als 11 m/s² schafft kein normales Auto.
        guard abs(change) <= 11 else { return }
        let kmh = max(speed, first.speed) * 3.6
        if change <= -Self.brake, first.speed > 4 { note(.brake, -change, kmh, time) }
        if change >= Self.accelerate { note(.accelerate, change, kmh, time) }
        if let from = first.course, let to = samples.last?.course, min(speed, first.speed) > 5 {
            let turn = abs((to - from + 540).truncatingRemainder(dividingBy: 360) - 180)
            let lateral = (speed + first.speed) / 2 * (turn * .pi / 180) / span
            if lateral >= Self.corner, lateral <= 11 { note(.corner, lateral, kmh, time) }
        }
    }

    private mutating func note(_ kind: DriveEvent.Kind, _ value: Double, _ kmh: Double, _ time: Double) {
        let rounded = (value * 10).rounded() / 10
        if let index = events.lastIndex(where: { $0.kind == kind }), time - events[index].time < Self.merge {
            events[index].value = max(events[index].value, rounded)
            return
        }
        guard events.count < 300 else { return }
        events.append(DriveEvent(kind: kind, time: time, value: rounded, kmh: kmh.rounded()))
    }

    var result: DrivingStyle? {
        meters >= 500 ? DrivingStyle(events: events, kilometers: (meters / 100).rounded() / 10) : nil
    }
}
