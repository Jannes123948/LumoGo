import Foundation
import UserNotifications
import WidgetKit

/** Wo das Auto steht („Wo hab ich geparkt?“). */
struct ParkedCar: Codable, Equatable {
    var lat: Double
    var lon: Double
    var date: Date
    /** Adresse (Nominatim), kommt nach dem Speichern dazu. */
    var address: String?
    /** Eigene Notiz („Parkdeck 3, Platz 112“). */
    var note: String?
    /** Parkuhr: Losgehzeit (Mitteilung), nil = Parkuhr aus. */
    var reminder: Date?
    /** Parkuhr: Ende der Parkzeit. */
    var expires: Date?
    /** Einstellung der Parkscheibe; nil = Parkschein. */
    var disc: Date?

    var point: LatLon { LatLon(lat, lon) }
}

/** Parkplatz in UserDefaults + Erinnerung als lokale Mitteilung. */
enum ParkingStore {
    private static let key = "osmnav_parked_car"
    private static let reminderId = "lumogo.parking.reminder"
    private static let expiredId = "lumogo.parking.expired"

    static func load() -> ParkedCar? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var car = try? JSONDecoder().decode(ParkedCar.self, from: data)
        // Bis 0.24 gab es nur eine Erinnerung zum Ablauf.
        if car?.expires == nil, let reminder = car?.reminder, reminder > Date() { car?.expires = reminder }
        return car
    }

    static func save(_ car: ParkedCar) {
        guard let data = try? JSONEncoder().encode(car) else { return }
        UserDefaults.standard.set(data, forKey: key)
        CloudSync.localChanged(key)
        publish(car)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
        CloudSync.localChanged(key)
        cancelReminder()
        publish(nil)
    }

    /** Antwort für Siri „Wo ist mein Auto?“ — [position] = eigener Standort (falls bekannt). */
    static func spokenLocation(from position: LatLon?) -> String {
        guard let car = load() else { return String(localized: "Es ist kein Parkplatz gemerkt.") }
        let time = car.date.formatted(date: Calendar.current.isDateInToday(car.date) ? .omitted : .abbreviated, time: .shortened)
        var text = car.address.map { String(localized: "Dein Auto steht in \($0), geparkt um \(time).") }
            ?? String(localized: "Dein Auto steht an der gemerkten Stelle, geparkt um \(time).")
        if let position {
            text += " " + String(localized: "Es ist etwa \(FormatUtils.formatDistance(GeoUtils.distanceMeters(position, car.point))) entfernt.")
        }
        if let note = car.note { text += " " + note }
        return text
    }

    /** Für das Widget „Mein Auto“ (App Group). */
    static func publish(_ car: ParkedCar?) {
        ParkedCarShared.save(car.map { ParkedCarSnapshot(latitude: $0.lat, longitude: $0.lon, date: $0.date,
                                                         address: $0.address, note: $0.note, reminder: $0.reminder) })
        WidgetCenter.shared.reloadTimelines(ofKind: ParkedCarShared.widgetKind)
    }

    /**
     * Parkuhr: Mitteilung zum Losgehen ([leave], entfällt wenn längst vorbei) und zum Ablauf; ersetzt die vorigen.
     * false = Mitteilungen nicht erlaubt.
     */
    static func scheduleTimer(expires: Date, leave: Date, walkMinutes: Int?, address: String?) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return false }
        center.removePendingNotificationRequests(withIdentifiers: [reminderId, expiredId])

        func add(_ id: String, at date: Date, title: String, body: [String?]) async -> Bool {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body.compactMap { $0 }.joined(separator: " ")
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(date.timeIntervalSinceNow, 1), repeats: false)
            let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
            return (try? await center.add(request)) != nil
        }

        let place = address.map { L("Dein Auto steht: %@", $0) }
        var done = true
        if leave.timeIntervalSinceNow > -10 {
            done = await add(reminderId, at: leave, title: L("Zeit, zum Auto zurückzugehen."),
                       body: [L("Die Parkzeit endet um %@.", Fmt.time(expires)), walkMinutes.map { L("Fußweg etwa %lld min.", $0) }, place])
        }
        if expires.timeIntervalSinceNow > 0 {
            let added = await add(expiredId, at: expires, title: L("Parkzeit abgelaufen"), body: [place])
            done = done && added
        }
        return done
    }

    static func cancelReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [reminderId, expiredId])
    }
}
