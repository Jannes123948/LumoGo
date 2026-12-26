import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "ok    \(name)" : "FEHLER \(name)"); if !ok { failures += 1 } }
AppLanguage.forceEnglish = false

// Kennzeichen
let plates = Plates.parse(try! Data(contentsOf: URL(fileURLWithPath: "OsmNav/Resources/Plates.json")))
check(plates.count == 733, "733 Kürzel \(plates.count)")
check(plates["WOR"]?.states == ["DE-BY"] && plates["WOR"]?.plainOrigin == "Wolfratshausen", "WOR")
check(plates["WOR"]?.originParts.filter(\.bold).map(\.text) == ["WO", "R"], "Fette Buchstaben")
check(Plates.normalize(" wor-ab 12") == "WOR" && Plates.normalize("bür") == "BÜR" && Plates.normalize("B 1") == "B" && Plates.normalize("12") == "", "Eingabe")
check(Plates.suggestions("WO", in: plates).allSatisfy { $0.code.hasPrefix("WO") } && Plates.suggestions("W", in: plates).first?.code == "W", "Vorschläge")
check(plates.values.allSatisfy { !$0.districts.isEmpty && $0.states.allSatisfy { Region.states[$0] != nil } }, "Alle Länder bekannt")
check((plates["Y"]?.states ?? ["x"]).isEmpty, "Bundeswehr ohne Land")
let seen = [SeenPlate(code: "WOR", foreign: false, firstSeen: Date(), count: 1), SeenPlate(code: "B", foreign: false, firstSeen: Date(), count: 2),
            SeenPlate(code: "B", foreign: true, firstSeen: Date(), count: 1)]
let progress = PlateProgress(seen, plates: plates)
check(progress.german == 2 && progress.countries == 1 && progress.states == 2 && Set(seen.map(\.id)).count == 3, "Stand, Berlin ≠ Belgien")

// Rettungsgasse
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
var lane = RescueLaneDetector()
check(lane.update(kmh: 120, motorway: true, jams: [("a", 2000)], country: "DE", slowTraffic: true, now: t0) == nil, "Stau noch weit")
check(lane.update(kmh: 100, motorway: true, jams: [("a", 700)], country: "DE", slowTraffic: true, now: t0) == .reportedJam, "Stau nah")
check(lane.update(kmh: 90, motorway: true, jams: [("a", 600)], country: "DE", slowTraffic: true, now: t0) == nil, "nur einmal je Stau")
var second: RescueLaneDetector.Reason?
for s in 0..<120 { if let r = lane.update(kmh: 10, motorway: true, jams: [], country: "DE", slowTraffic: true, now: t0.addingTimeInterval(60 + Double(s))) { second = r } }
check(second == nil, "im selben Stau nicht noch einmal")
var slow = RescueLaneDetector(), at: Int?
for s in 0..<60 where at == nil { if slow.update(kmh: 12, motorway: true, jams: [], country: nil, slowTraffic: true, now: t0.addingTimeInterval(Double(s))) == .slowTraffic { at = s } }
check(at == 20, "zäher Verkehr nach 20 s \(at ?? -1)")
var off = RescueLaneDetector(), hits = 0
for s in 0..<60 {
    let now = t0.addingTimeInterval(Double(s))
    if off.update(kmh: 12, motorway: false, jams: [], country: "DE", slowTraffic: true, now: now) != nil { hits += 1 }
    if off.update(kmh: 12, motorway: true, jams: [], country: "DE", slowTraffic: false, now: now) != nil { hits += 1 }
    if off.update(kmh: 12, motorway: true, jams: [("x", 100)], country: "FR", slowTraffic: true, now: now) != nil { hits += 1 }
}
check(hits == 0, "Landstraße, Schalter aus, Frankreich: nichts")

// Fahrstil
func run(_ speeds: [Double], course: (Int) -> Double = { _ in 90 }) -> DrivingStyleMonitor {
    var m = DrivingStyleMonitor()
    for (i, v) in speeds.enumerated() { m.add(speed: v, course: course(i), accuracy: 5, time: 1000 + Double(i)) }
    return m
}
let up: [Double] = (0..<200).map { min(Double($0) * 1.2, 25.0) }
let down: [Double] = (0..<20).map { 25.0 - Double($0) * 1.2 }
let calm = run(up + down)
check(calm.events.isEmpty, "ruhig: keine Ereignisse \(calm.events)")
let cruising = [Double](repeating: 25, count: 60), stopping: [Double] = [20, 14, 8, 2, 0, 0, 0]
let hard = run(cruising + stopping)
check(hard.events.map(\.kind) == [.brake] && hard.events[0].value > 4.5, "Vollbremsung einmal \(hard.events)")
let start = run([0, 0, 3, 6.5, 10, 13, 15, 15, 15])
check(start.events.map(\.kind) == [.accelerate], "Kavalierstart \(start.events)")
let bend = run(Array(repeating: 15.0, count: 30)) { i in
    if i < 10 { return 350.0 }
    let turned = 350.0 + Double(min(i, 15) - 9) * 18.0
    return turned.truncatingRemainder(dividingBy: 360)
}
check(bend.events.map(\.kind) == [.corner], "schnelle Kurve über Nord \(bend.events)")
var noisy = DrivingStyleMonitor(); for i in 0..<50 { noisy.add(speed: i % 2 == 0 ? 30 : 0, course: nil, accuracy: 60, time: Double(i)) }
check(noisy.events.isEmpty && noisy.result == nil, "ungenaues GPS zählt nicht")
check(DrivingStyle(events: [], kilometers: 10).score == 100 && DrivingStyle(events: [], kilometers: 1).score == nil, "Note")
check(DrivingStyle(events: hard.events, kilometers: 10).score == 80, "eine Vollbremsung auf 10 km \(DrivingStyle(events: hard.events, kilometers: 10).score ?? -1)")
check(DrivingStyle.weeks([(t0, calm.result!), (t0.addingTimeInterval(-14 * 86400), calm.result!)]).count == 2, "Wochen")

// Probefahrt: 1 km nach Osten, rechts ab, 500 m nach Süden
let a = LatLon(51.0, 13.0), dLon = 1000 / (111_195 * cos(51.0 * .pi / 180)), b = LatLon(51.0, 13.0 + dLon), c = LatLon(51.0 - 500 / 111_195, 13.0 + dLon)
func line(_ p: LatLon, _ q: LatLon, _ n: Int) -> [LatLon] {
    (0..<n).map { i -> LatLon in
        let f = Double(i) / Double(n)
        let lat = p.latitude + (q.latitude - p.latitude) * f, lon = p.longitude + (q.longitude - p.longitude) * f
        return LatLon(lat, lon)
    }
}
let steps = [OsrmStep(maneuver: OsrmManeuver(type: "depart", modifier: nil, exit: nil, location: a), name: "A-Straße", distance: 1000, duration: 72, destinations: nil, exits: nil, lanes: nil),
             OsrmStep(maneuver: OsrmManeuver(type: "turn", modifier: "right", exit: nil, location: b), name: "B-Straße", distance: 500, duration: 45, destinations: nil, exits: nil, lanes: nil),
             OsrmStep(maneuver: OsrmManeuver(type: "arrive", modifier: nil, exit: nil, location: c), name: "", distance: 0, duration: 0, destinations: nil, exits: nil, lanes: nil)]
let route = OsrmRoute(geometry: line(a, b, 50) + line(b, c, 25) + [c], legs: [OsrmLeg(steps: steps)], distance: 1500, duration: 117)
let tracker = RouteProgressTracker(route: route), driver = DemoDriver(tracker: tracker)
var seconds = 0, turnSpeed = 99.0, top = 0.0, previous = 0.0, jerky = false, back = false, lastAlong = 0.0
while !driver.isFinished, seconds < 600 {
    guard let p = driver.advance(seconds: 1) else { break }
    seconds += 1
    if abs(p.along - 1000) < 15 { turnSpeed = min(turnSpeed, p.speed) }
    top = max(top, p.speed)
    if abs(p.speed - previous) > 3.2, !driver.isFinished { jerky = true }
    if p.along < lastAlong { back = true }
    previous = p.speed; lastAlong = p.along
}
check(driver.isFinished && seconds > 90 && seconds < 190, "Probefahrt kommt an, \(seconds) s (Route 117 s)")
check(turnSpeed < 9 && top > 13, "bremst zum Abbiegen \(turnSpeed), Spitze \(top)")
check(!jerky && !back, "ohne Sprünge")
let jump = DemoDriver(tracker: tracker)
check(jump.skipToNextManeuver() && abs(jump.along - 650) < 5, "Sprung vor die Abbiegung \(jump.along)")
check(jump.skipToNextManeuver() && !jump.skipToNextManeuver(), "danach Ziel, dann Schluss")
let capped = DemoDriver(tracker: tracker); var fast = 0.0
for _ in 0..<40 { fast = max(fast, capped.advance(seconds: 1, limit: 30 / 3.6)?.speed ?? 0) }
check(fast <= 30 / 3.6 + 0.01, "hält das Tempolimit \(fast * 3.6)")

// Unwetter: echte Daten des DWD
let raw = try! Data(contentsOf: URL(fileURLWithPath: "Tests-tmp/warn.json"))
let warnings = WeatherWarningParser.parse(raw) ?? []
check(warnings.count == 146, "146 von 147 gelesen, Frost zählt nicht \(warnings.count)")
check(Set(warnings.map(\.kind)) == [.wind, .fog, .ice], "Arten \(Set(warnings.map(\.kind.rawValue)))")
check(Set(warnings.map(\.minAltitude)) == [0, 600, 1000, 1500], "Höhen \(Set(warnings.map(\.minAltitude)))")
check(warnings.first { $0.event == "SCHWERE STURMBÖEN" }?.title == "Schwere Sturmböen", "Titel")
check(WeatherWarningKind.from(group: "THUNDERSTORM;WIND;RAIN", event: "STARKES GEWITTER") == .thunder && WeatherWarningKind.from(group: "FROST", event: "FROST") == nil, "Gewitter vor Wind, Frost nicht")
func square(_ s: Double, _ w: Double, _ size: Double) -> WeatherWarning.Area { WeatherWarning.Area(rings: [[LatLon(s, w), LatLon(s, w + size), LatLon(s + size, w + size), LatLon(s + size, w)]])! }
func warn(_ id: String, _ kind: WeatherWarningKind, _ from: Double, _ to: Double, _ areas: [WeatherWarning.Area], alt: Int = 0) -> WeatherWarning {
    WeatherWarning(id: id, kind: kind, level: 2, event: "X", text: "", instruction: "", onset: t0.addingTimeInterval(from * 3600), expires: t0.addingTimeInterval(to * 3600), minAltitude: alt, areas: areas)
}
let long = [LatLon(50.0, 10.0), LatLon(52.0, 10.0)] // ≈ 222 km, 2 h
func match(_ w: [WeatherWarning], start: Double = 0) -> [WeatherWarningOnRoute] { WeatherWarningMatcher.match(w, line: long, duration: 7200, departure: t0, startAlong: start) }
let mid = square(50.9, 9.9, 0.2)
let hit = match([warn("a", .wind, 0, 3, [mid])])
check(hit.count == 1 && abs(hit[0].from - 100_000) < 1500 && abs(hit[0].to - 122_300) < 1500, "Strecke im Gebiet \(hit.map { ($0.from, $0.to) })")
check(match([warn("a", .wind, 3, 5, [mid])]).isEmpty && match([warn("a", .wind, -3, 0.5, [mid])]).isEmpty, "zu spät / schon vorbei")
check(match([warn("a", .wind, 0, 3, [square(50.9, 11, 0.2)])]).isEmpty, "daneben")
check(match([warn("a", .wind, 0, 3, [mid]), warn("b", .wind, 0, 3, [square(51.1, 9.9, 0.2)])]).count == 1, "Nachbargebiete zusammengefasst")
check(match([warn("a", .wind, 0, 3, [mid]), warn("b", .fog, 0, 3, [mid])]).count == 2, "andere Art bleibt getrennt")
check(match([warn("a", .wind, 0, 3, [mid])], start: 150_000).isEmpty, "schon durchgefahren")
let hole = WeatherWarning.Area(rings: [mid.rings[0], [LatLon(50.95, 9.95), LatLon(50.95, 10.05), LatLon(51.05, 10.05), LatLon(51.05, 9.95)]])!
check(!hole.contains(LatLon(51.0, 10.0)) && hole.contains(LatLon(50.92, 10.0)), "Loch in der Fläche")
check(match([warn("a", .ice, 0, 3, [mid], alt: 1000)]).first?.onlyHighGround == true, "nur Höhenlagen")
let clock = Date()
let snake = (0..<8000).map { i -> LatLon in
    let lat = 47.6 + Double(i) * 0.0009, lon = 10.0 + sin(Double(i) / 300) * 0.4
    return LatLon(lat, lon)
}
_ = WeatherWarningMatcher.match(warnings, line: snake, duration: 30000, departure: warnings[0].onset)
check(Date().timeIntervalSince(clock) < 8, "lange Route in \(Date().timeIntervalSince(clock)) s (ohne Optimierung)")

// Literpreis
func station(_ name: String, _ km: Double, _ price: Double?, open: Bool = true) -> FuelStation { FuelStation(id: name, name: name, place: nil, lat: 51, lon: 13, distanceKm: km, price: price, isOpen: open) }
let list = [station("Fern", 4, 1.60), station("Zu", 0.2, 1.5, open: false), station("Nah", 0.8, 1.80), station("Ohne", 0.1, nil)]
let near = FuelPriceInfo(stations: list, near: a, fuel: .e10, nearest: true)
check(near?.price == 1.80 && near?.station == "Nah", "nächste offene Tankstelle \(near?.price ?? 0)")
check(abs((FuelPriceInfo(stations: list, near: a, fuel: .e10, nearest: false)?.price ?? 0) - 1.70) < 0.001, "Durchschnitt")
check(FuelPriceInfo(stations: [list[1], list[3]], near: a, fuel: .e10, nearest: true) == nil, "keine offene: kein Preis")
check((try? JSONDecoder().decode(FuelPriceInfo.self, from: JSONEncoder().encode(near!))) == near, "Preis speichern")

// Alte Fahrten ohne neue Felder
let old = #"{"id":"1","destinationName":"Z","distanceMeters":1,"durationSeconds":1,"timestamp":0}"#
check((try? JSONDecoder().decode(Trip.self, from: Data(old.utf8)))?.style == nil && (try? JSONDecoder().decode(Trip.self, from: Data(old.utf8))) != nil, "alte Fahrt lesbar")

print(failures == 0 ? "ALLES OK" : "\(failures) FEHLER")
exit(failures == 0 ? 0 : 1)
