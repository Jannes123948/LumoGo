import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "ok    \(name)" : "FEHLER \(name)"); if !ok { failures += 1 } }
AppLanguage.forceEnglish = false
RegionLookup.testData = try! Data(contentsOf: URL(fileURLWithPath: "OsmNav/Resources/Regions.json"))

// Grenzen
check(RegionLookup.region(at: LatLon(52.52, 13.40)) == "DE-BE", "Berlin liegt in Berlin")
check(RegionLookup.region(at: LatLon(52.40, 13.06)) == "DE-BB", "Potsdam in Brandenburg")
check(RegionLookup.region(at: LatLon(47.27, 11.39)) == "AT", "Innsbruck in Österreich")
check(RegionLookup.region(at: LatLon(40.0, -40.0)) == nil, "Atlantik nirgends")
var det = BorderDetector(), hits: [BorderDetector.Crossing] = []
func drive(_ a: LatLon, _ b: LatLon, _ t: Date) {
    for i in 0...400 {
        let f = Double(i) / 400
        if let c = det.update(LatLon(a.latitude + (b.latitude - a.latitude) * f, a.longitude + (b.longitude - a.longitude) * f), now: t) { hits.append(c) }
    }
}
let hof = LatLon(50.32, 11.86), plauen = LatLon(50.50, 12.13), t0 = Date()
drive(hof, plauen, t0)
check(hits == [.init(from: "DE-BY", to: "DE-SN", recentlySeen: false)], "A72 Hof–Plauen: genau ein Übertritt \(hits)")
drive(plauen, hof, t0.addingTimeInterval(300))
check(hits.count == 2 && hits[1].recentlySeen, "Gleich zurück: nicht ansagen")
_ = det.update(LatLon(52.52, 13.40)); check(det.current == "DE-BE" && hits.count == 2, "Sprung meldet keine Grenze")
check(Region.welcome("DE-SL") == "Willkommen im Saarland!" && Region.welcome(country: "CH") == "Willkommen in der Schweiz!", "Begrüßung \(Region.welcome(country: "CH"))")
check(Region.flag("AT") == "🇦🇹", "Flagge")
for c in "AT CH LI FR LU BE NL DK PL CZ IT SI SK HU HR SE NO ES PT GB IE DE".split(separator: " ") { if CountryRules.rules(String(c)) == nil { check(false, "Regeln \(c)") } }

// Texte
check(GuideText.split("Am 7. Juli 1710 kam er. Im 19. Jahrhundert brannte es! J. S. Bach war da.").count == 3, "Satztrennung")
let cleaned = GuideText.clean("Das Dorf (sorbisch Wjes (alt)) liegt 280 m ü. NHN, z. B. am Bach.", english: false)
check(cleaned == "Das Dorf liegt 280 Meter über dem Meer, zum Beispiel am Bach.", "Aufräumen: \(cleaned)")
check(GuideText.opening(name: "Neckar", category: .river, side: .crossing, intro: "Der Neckar ist ein Fluss", english: false) == "Gleich überquerst du den Neckar.", "Einstieg Fluss")

// Fahrt
var m = JourneyMilestones(totalMeters: 300_000), seen: [JourneyMilestones.Milestone] = []
for d in stride(from: 0.0, through: 300_000, by: 500) { if let x = m.update(driven: d, remaining: 300_000 - d) { seen.append(x) } }
check(seen == [.half, .remaining(100), .remaining(50), .remaining(10)], "Meilensteine 300 km \(seen)")
m = JourneyMilestones(totalMeters: 200_000); seen = []
for d in stride(from: 0.0, through: 200_000, by: 500) { if let x = m.update(driven: d, remaining: 200_000 - d) { seen.append(x) } }
check(seen == [.half, .remaining(50), .remaining(10)], "Halbzeit = 100 km nur einmal \(seen)")
m = JourneyMilestones(totalMeters: 40_000); seen = []
for d in stride(from: 0.0, through: 40_000, by: 500) { if let x = m.update(driven: d, remaining: 40_000 - d) { seen.append(x) } }
check(seen.isEmpty, "Kurze Fahrt ohne Meilensteine")
var b = BreakCounter(start: t0); b.moving(at: t0 + 60); b.moving(at: t0 + 60 + 1200); b.moving(at: t0 + 1300)
check(b.count == 1 && b.seconds == 1200, "Pausenzähler")
var trip = Trip(id: "1", destinationName: "Ziel", distanceMeters: 520_000, durationSeconds: 5 * 3600, timestamp: Calendar.current.date(bySettingHour: 2, minute: 0, second: 0, of: t0)!)
trip.regions = ["DE-BY", "DE-TH", "DE-ST", "DE-NI", "DE-HH", "AT", "CH"]; trip.breaks = 2
let earned = Set(Badge.all.filter { $0.progress(BadgeStats(trips: [trip], stories: 12)) >= 1 }.map(\.id))
check(earned == ["first", "km200", "km500", "states5", "countries3", "night", "relaxed", "stories10"], "Abzeichen \(earned.sorted())")

// Planer
check(BreakPlanner.targets(duration: 6 * 3600, interval: 7200) == [7200, 14400], "Pausenzeiten 6 h / 2 h")
check(BreakPlanner.targets(duration: 2.5 * 3600, interval: 7200).isEmpty, "Keine Pause kurz vor dem Ziel")
check(FuelPlanner.window(rangeKm: 400, reserveKm: 50, routeMeters: 300_000) == nil, "Reichweite genügt")
func station(_ id: String, _ along: Double, _ off: Double, _ price: Double?) -> AlongRoutePlace {
    AlongRoutePlace(id: id, name: id, point: LatLon(50, 9), alongMeters: along, offsetMeters: off, detail: nil, price: price)
}
let ranked = FuelPlanner.rank([station("teuer", 100_000, 50, 1.90), station("billig", 120_000, 1500, 1.70), station("fern", 90_000, 5000, 1.88)], rangeKm: 400, consumption: 7, liters: 45)
check(ranked.first?.id == "billig" && ranked.first!.worthIt && !ranked.first { $0.id == "fern" }!.worthIt, "Tankstopp-Rechnung \(ranked.map { ($0.id, $0.netSaving ?? 0) })")
check(FuelPlanner.rank([station("a", 100_000, 900, nil), station("b", 150_000, 20, nil)], rangeKm: 400, consumption: 7, liters: 45).first?.id == "b", "Ohne Preise: kleinster Umweg")
let line = (0...100).map { LatLon(50 + Double($0) * 0.01, 9) }, cum = AlongRouteSearch.cumulativeDistances(line)
let part = LineSlice.slice(line, cumulative: cum, from: 10_000, to: 30_000)
check(abs((AlongRouteSearch.cumulativeDistances(part).last ?? 0) - 20_000) < 5, "Streckenstück")

// Echte Server
func live() async {
    do {
        let places = try await GuideClient.places(around: LatLon(49.41, 8.70), radius: 6000)
        let neckar = places.first { $0.name == "Neckar" }
        check(places.count > 40 && neckar?.category == .river, "Overpass: \(places.count) Orte, Neckar mit \(neckar?.lines.count ?? 0) Stücken")
        check(neckar?.crosses([LatLon(49.405, 8.692), LatLon(49.416, 8.692)]) == true, "Neckar-Querung erkannt")
        print("Themen:", Dictionary(grouping: places, by: \.category).mapValues(\.count))
        for place in [neckar, places.first { $0.name == "Heidelberger Schloss" }, places.first { $0.category == .village }].compactMap({ $0 }) {
            let story = try await GuideClient.story(for: place, side: place.category.isWater ? .crossing : .right, length: .medium, number: 1)
            check(story.sentences.count >= 3 && story.articleURL != nil, "Geschichte \(place.name)")
            print("   ", story.text)
        }
        let canal = GuidePlace(id: "Q48480", name: "Mittellandkanal", category: .canal, point: LatLon(52.3, 9), radius: 300, wikipedia: "de:Mittellandkanal", wikidata: "Q48480")
        print("   ", try await GuideClient.story(for: canal, side: .crossing, length: .short, number: 0).text)
        AppLanguage.forceEnglish = true
        let en = try await GuideClient.story(for: canal, side: .crossing, length: .short, number: 0)
        check(en.articleURL?.absoluteString.contains("en.wikipedia") == true, "Englisch über Wikidata"); print("   ", en.text)
        AppLanguage.forceEnglish = false
        // A7 Hannover → Hamburg (Punkte grob entlang der Autobahn wären zu ungenau → echte Route)
        let url = URL(string: "https://router.project-osrm.org/route/v1/driving/9.73,52.37;9.99,53.55?overview=full&geometries=geojson")!
        let root = try JSONSerialization.jsonObject(with: try await URLSession.shared.data(from: url).0) as! [String: Any]
        let route = (root["routes"] as! [[String: Any]])[0], coords = (route["geometry"] as! [String: Any])["coordinates"] as! [[Double]]
        let start = Date()
        let plan = try await BreakPlanner.plan(line: coords.map { LatLon($0[1], $0[0]) }, duration: route["duration"] as! Double, interval: 2700, wishes: [.toilets, .playground])
        check(plan.first?.spots.isEmpty == false, "Pausenplan A7 in \(Int(Date().timeIntervalSince(start))) s")
        for p in plan { print("   Pause nach \(Int(p.afterSeconds / 60)) min:", p.spots.map { "\($0.name) km \(Int($0.alongMeters / 1000)) \($0.amenities.map(\.rawValue).sorted())" }) }
    } catch { check(false, "Server: \(error)") }
}
let done = DispatchSemaphore(value: 0)
Task.detached { await live(); done.signal() }
done.wait()
print(failures == 0 ? "ALLE TESTS BESTANDEN" : "\(failures) FEHLER")
exit(failures == 0 ? 0 : 1)
