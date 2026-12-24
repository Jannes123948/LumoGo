import Foundation

struct RouteFetchResult {
    let routes: [OsrmRoute]
    let usedOfflineRouting: Bool
    /** Hinweis zu „Route meiden“ (z.B. Maut nicht vermeidbar); nil = alles wie gewünscht. */
    var avoidNote: String? = nil
    /** Quellenhinweis unter der Route, wenn der Streckenverlauf von OpenRouteService/Valhalla kommt. */
    var attribution: String? = nil
    /** Die Fahrzeugmaße sind NICHT (überall) berücksichtigt — muss deutlich angezeigt werden. */
    var vehicleWarning: String? = nil
    /** Gesetzt, wenn die erste Route die gelernte Strecke ist (so oft wurde sie gefahren). */
    var habitCount: Int? = nil
}

/**
 * Online zuerst (OSRM), bei Fehlschlag (kein Internet) automatisch Offline-Routing über das
 * heruntergeladene Straßennetz ([OfflineRouter]) — Pendant zu `RouteFetcher.kt` mit BRouter.
 * Von Routenberechnung UND Re-Routing genutzt.
 */
enum RouteFetcher {
    static func getRoutes(_ points: [LatLon], alternatives: Bool, profile: RoutingProfile,
                          avoid: RouteAvoidOptions = .none, startBearing: Double? = nil) async throws -> RouteFetchResult {
        var avoidNote: String?
        let vehicleWarning = avoid.vehicle != nil && profile == .car
            ? L("Achtung: Diese Route berücksichtigt deine Fahrzeugmaße NICHT. Achte selbst auf Höhe, Breite und Gewicht.") : nil
        if avoid.isActive, profile == .car {
            do {
                return try await getAvoidingRoute(points, avoid: avoid, startBearing: startBearing)
            } catch {
                if Task.isCancelled { throw error }
                // Dienst nicht erreichbar o.ä.: normale Route statt gar keiner — mit Hinweis.
                avoidNote = avoidFailureNote(error)
            }
        }
        do {
            let routes = try await OsrmClient.getRoutes(points, alternatives: alternatives, profile: profile, startBearing: startBearing)
            guard !routes.isEmpty else { throw AppError.noResults }
            return RouteFetchResult(routes: routes, usedOfflineRouting: false, avoidNote: avoidNote, vehicleWarning: vehicleWarning)
        } catch {
            if Task.isCancelled { throw error }
            // Nur ausweichen, wenn OSRM nicht erreichbar war — eine echte Antwort wie „NoRoute“
            // (Ziel unerreichbar) soll nicht still durch eine Offline-Route ersetzt werden.
            guard isConnectivityError(error), await OfflineRouter.shared.hasAnyData else { throw error }
            let route = try await OfflineRouter.shared.route(points, profile: profile)
            return RouteFetchResult(routes: [route], usedOfflineRouting: true,
                                    avoidNote: avoid.isActive && profile == .car
                                        ? String(localized: "Offline wird „Meiden“ nicht berücksichtigt.") : nil,
                                    vehicleWarning: vehicleWarning)
        }
    }

    /**
     * Route, die Maut/Autobahn/Fähren meidet: Valhalla liefert den Verlauf, daraus werden Zwischenpunkte
     * (höchstens ≈ 45 je Route, mind. 3 km Abstand), durch die OSRM die Route mit allen Hinweisen
     * rechnet. Die Zwischenpunkte verschwinden danach wieder (keine „Ziel erreicht“-Ansage dort).
     */
    private static func getAvoidingRoute(_ points: [LatLon], avoid: RouteAvoidOptions, startBearing: Double? = nil) async throws -> RouteFetchResult {
        // Mit eigenem OpenRouteService-Schlüssel immer darüber, sonst Valhalla.
        // Sperrflächen und Fahrzeugmaße kann nur Valhalla — dann immer darüber.
        let orsKey = avoid.excludePolygons.isEmpty && avoid.vehicle == nil ? OpenRouteServiceClient.key : ""
        let plan = orsKey.isEmpty
            ? try await ValhallaClient.plan(points, avoid: avoid)
            : try await OpenRouteServiceClient.plan(points, avoid: avoid, key: orsKey)
        let total = plan.legs.reduce(0.0) { sum, leg in
            sum + zip(leg, leg.dropFirst()).reduce(0.0) { $0 + GeoUtils.distanceMeters($1.0, $1.1) }
        }
        let spacing = max(3000, total / 45)
        if avoid.vehicle != nil {
            return try await vehicleRoute(points, plan: plan, avoid: avoid, spacing: spacing, startBearing: startBearing)
        }
        var expanded: [LatLon] = [points[0]]
        var groups: [Int] = []
        for (index, leg) in plan.legs.enumerated() {
            let via = ValhallaClient.viaPoints(leg, spacing: spacing, denseNear: avoid.excludePolygons.compactMap(\.first))
            expanded.append(contentsOf: via)
            expanded.append(points[index + 1])
            groups.append(via.count + 1)
        }
        let routes = try await OsrmClient.getRoutes(expanded, alternatives: false, profile: .car, startBearing: startBearing)
        guard let first = routes.first else { throw AppError.noResults }
        var notes: [String] = []
        if avoid.tolls, plan.hasToll { notes.append(String(localized: "Maut ist auf dieser Strecke nicht vermeidbar.")) }
        if avoid.ferries, plan.hasFerry { notes.append(String(localized: "Fähre ist auf dieser Strecke nicht vermeidbar.")) }
        return RouteFetchResult(routes: [first.mergingLegs(groups: groups)], usedOfflineRouting: false,
                                avoidNote: notes.isEmpty ? nil : notes.joined(separator: " "),
                                attribution: orsKey.isEmpty ? Self.valhallaAttribution : Self.orsAttribution)
    }

    /**
     * Fahrzeugprofil: OSRM so lange mit weiteren Zwischenpunkten nachführen, bis seine Route dem
     * geprüften Valhalla-Verlauf folgt (höchstens 3 Nachbesserungen). Bleibt etwas übrig → Warnung.
     */
    private static func vehicleRoute(_ points: [LatLon], plan: AvoidPlan, avoid: RouteAvoidOptions, spacing: Double,
                                     startBearing: Double?) async throws -> RouteFetchResult {
        var indices = plan.legs.map {
            VehicleRouteCheck.viaIndices($0, spacing: avoid.excludePolygons.isEmpty ? spacing : min(spacing, 1500))
        }
        let pathGrid = VehicleRouteCheck.Grid(plan.legs.flatMap { $0 })
        var best: OsrmRoute?
        var follows = false
        for pass in 0..<4 {
            if pass > 0 { try await Task.sleep(nanoseconds: 1_000_000_000) } // Server: höchstens 1 Anfrage/s
            var expanded = [points[0]], groups: [Int] = []
            for (leg, via) in zip(plan.legs, indices) {
                expanded.append(contentsOf: via.map { leg[$0] })
                expanded.append(points[groups.count + 1])
                groups.append(via.count + 1)
            }
            guard let route = try await OsrmClient.getRoutes(expanded, alternatives: false, profile: .car, startBearing: startBearing,
                                                             keepStraightAtVias: true).first else { break }
            best = route.mergingLegs(groups: groups)
            follows = VehicleRouteCheck.follows(route.geometry, path: pathGrid, ends: points)
            if follows { break }
            let grid = VehicleRouteCheck.Grid(route.geometry)
            var added = 0
            for i in plan.legs.indices {
                let missing = VehicleRouteCheck.missingIndices(plan.legs[i], geometry: grid).filter { !indices[i].contains($0) }
                added += missing.count
                indices[i] = Array(Set(indices[i] + missing)).sorted()
            }
            if added == 0 || indices.reduce(0, { $0 + $1.count }) > 95 { break }
        }
        guard let best else { throw AppError.noResults }
        var notes: [String] = []
        if avoid.tolls, plan.hasToll { notes.append(String(localized: "Maut ist auf dieser Strecke nicht vermeidbar.")) }
        if avoid.ferries, plan.hasFerry { notes.append(String(localized: "Fähre ist auf dieser Strecke nicht vermeidbar.")) }
        return RouteFetchResult(routes: [best], usedOfflineRouting: false, avoidNote: notes.isEmpty ? nil : notes.joined(separator: " "),
                                attribution: Self.valhallaAttribution,
                                vehicleWarning: follows ? nil : L("Achtung: Nicht auf der ganzen Route ließ sich prüfen, ob dein Fahrzeug durchpasst. Achte auf Schilder für Höhe, Breite und Gewicht."))
    }

    /** Pflicht-Hinweis der Dienste (Lizenz-Bedingung von OpenRouteService). */
    static let orsAttribution = "© openrouteservice.org by HeiGIT | Map data © OpenStreetMap contributors"
    static let valhallaAttribution = "Valhalla (FOSSGIS) | Map data © OpenStreetMap contributors"

    /** Warum „Meiden“ nicht ging — für den Hinweis bei der Ersatz-Route. */
    private static func avoidFailureNote(_ error: Error) -> String {
        let hasKey = !OpenRouteServiceClient.key.isEmpty
        if hasKey, case AppError.http(let code) = error, code == 401 || code == 403 {
            return L("OpenRouteService-Schlüssel ungültig – normale Route berechnet.")
        }
        if hasKey, case AppError.http(429) = error {
            return L("OpenRouteService: Tageslimit erreicht – normale Route berechnet.")
        }
        return L("Meiden gerade nicht möglich – normale Route berechnet.")
    }

    /** Kein Netz, Zeitüberschreitung, Offline-Modus, Server überlastet/kaputt (5xx, 429) oder eine
     *  unlesbare Antwort (z.B. WLAN-Anmeldeseite) — nicht aber eine gültige OSRM-Fehlerantwort. */
    static func isConnectivityError(_ error: Error) -> Bool {
        switch error {
        case is URLError: return true
        case AppError.offlineMode, AppError.parse: return true
        case AppError.http(let code): return code >= 500 || code == 429
        default: return false
        }
    }
}
