import Foundation

/** Kennzahlen aus dem Fahrtenbuch, aus denen sich die Abzeichen ergeben. */
struct BadgeStats {
    var trips = 0
    var totalKm = 0.0
    var longestKm = 0.0
    var longestHours = 0.0
    var statesInOneDay = 0
    var states = 0
    var countries = 0
    var nightTrips = 0
    var earlyTrips = 0
    var relaxedTrips = 0
    var stories = 0

    init(trips list: [Trip], stories: Int, calendar: Calendar = .current) {
        self.stories = stories
        trips = list.count
        var byDay: [Date: Set<String>] = [:], allStates = Set<String>(), allCountries = Set<String>()
        for trip in list {
            let km = (trip.drivenMeters ?? trip.distanceMeters) / 1000
            totalKm += km
            longestKm = max(longestKm, km)
            longestHours = max(longestHours, trip.durationSeconds / 3600)
            let regions = trip.regions ?? []
            let states = regions.filter { $0.hasPrefix("DE-") }
            byDay[calendar.startOfDay(for: trip.timestamp), default: []].formUnion(states)
            allStates.formUnion(states)
            allCountries.formUnion(regions.map { Region(id: $0).country })
            // Zeitstempel = Ankunft.
            let start = calendar.component(.hour, from: trip.timestamp.addingTimeInterval(-trip.durationSeconds))
            let end = calendar.component(.hour, from: trip.timestamp)
            if start < 4 || end < 4 { nightTrips += 1 }
            if (4..<6).contains(start) { earlyTrips += 1 }
            if trip.durationSeconds >= 4 * 3600, (trip.breaks ?? 0) >= 2 { relaxedTrips += 1 }
        }
        statesInOneDay = byDay.values.map(\.count).max() ?? 0
        states = allStates.count
        countries = allCountries.count
    }
}

/** Reise-Abzeichen. [goal] und [value] in derselben Einheit, verdient ab `value >= goal`. */
struct Badge: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let colorHex: UInt32
    let goal: Double
    let value: (BadgeStats) -> Double

    static var all: [Badge] {
        [
            Badge(id: "first", title: L("Erste Fahrt"), detail: L("Eine Fahrt bis zum Ziel"), symbol: "flag.checkered", colorHex: 0x2E7D32, goal: 1) { Double($0.trips) },
            Badge(id: "trips50", title: L("Stammfahrer"), detail: L("50 Fahrten"), symbol: "steeringwheel", colorHex: 0x455A64, goal: 50) { Double($0.trips) },
            Badge(id: "km200", title: L("Langstrecke"), detail: L("200 km in einer Fahrt"), symbol: "road.lanes", colorHex: 0x1565C0, goal: 200) { $0.longestKm },
            Badge(id: "km500", title: L("Kilometerfresser"), detail: L("500 km in einer Fahrt"), symbol: "road.lanes", colorHex: 0x6A35C9, goal: 500) { $0.longestKm },
            Badge(id: "km1000", title: L("Tausender"), detail: L("1000 km in einer Fahrt"), symbol: "road.lanes", colorHex: 0xC62828, goal: 1000) { $0.longestKm },
            Badge(id: "hours6", title: L("Ausdauer"), detail: L("6 Stunden unterwegs in einer Fahrt"), symbol: "clock.fill", colorHex: 0x00838F, goal: 6) { $0.longestHours },
            Badge(id: "total5000", title: L("Weltenbummler"), detail: L("5000 km insgesamt"), symbol: "globe.europe.africa.fill", colorHex: 0x1565C0, goal: 5000) { $0.totalKm },
            Badge(id: "total40075", title: L("Einmal um die Erde"), detail: L("40 075 km insgesamt"), symbol: "globe", colorHex: 0xF57C00, goal: 40_075) { $0.totalKm },
            Badge(id: "states5", title: L("Länderhopper"), detail: L("5 Bundesländer an einem Tag"), symbol: "map.fill", colorHex: 0xE91E8C, goal: 5) { Double($0.statesInOneDay) },
            Badge(id: "states16", title: L("Deutschland komplett"), detail: L("Alle 16 Bundesländer"), symbol: "checkmark.seal.fill", colorHex: 0xB8860B, goal: 16) { Double($0.states) },
            Badge(id: "countries3", title: L("Grenzgänger"), detail: L("3 verschiedene Länder"), symbol: "signpost.right.and.left.fill", colorHex: 0x00838F, goal: 3) { Double($0.countries) },
            Badge(id: "night", title: L("Nachteule"), detail: L("Eine Fahrt zwischen Mitternacht und 4 Uhr"), symbol: "moon.stars.fill", colorHex: 0x283593, goal: 1) { Double($0.nightTrips) },
            Badge(id: "early", title: L("Frühaufsteher"), detail: L("Start zwischen 4 und 6 Uhr"), symbol: "sunrise.fill", colorHex: 0xF57C00, goal: 1) { Double($0.earlyTrips) },
            Badge(id: "relaxed", title: L("Pausenprofi"), detail: L("Über 4 Stunden mit mindestens 2 Pausen"), symbol: "cup.and.saucer.fill", colorHex: 0x795548, goal: 1) { Double($0.relaxedTrips) },
            Badge(id: "stories10", title: L("Neugierig"), detail: L("10 Geschichten gehört"), symbol: "headphones", colorHex: 0x2E7D32, goal: 10) { Double($0.stories) },
            Badge(id: "stories100", title: L("Geschichtensammler"), detail: L("100 Geschichten gehört"), symbol: "books.vertical.fill", colorHex: 0x6A35C9, goal: 100) { Double($0.stories) },
        ]
    }

    func progress(_ stats: BadgeStats) -> Double { min(max(value(stats) / goal, 0), 1) }
}
