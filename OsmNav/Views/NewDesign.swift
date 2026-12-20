import SwiftUI

// MARK: - Neues Design (Beta)
//
// Aufgeräumter Hauptbildschirm (Einstellung „Neues Design (Beta)“): ein „Mehr“-Knopf statt zwei
// Knopfspalten, eine schmale Zielzeile und ein kompaktes Routen-Panel — Dauer und Ankunft groß,
// Zusatzinfos (Meiden, Kosten, Wetter, Verkehr) als Chips, seltene Aktionen im „…“-Menü.
// Die Navigation selbst bleibt unverändert.

/** Kleine Info-Kapsel im kompakten Routen-Panel. */
struct InfoChip: View {
    let symbol: String
    let text: String
    var tint: Color? = nil

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
            Text(verbatim: text).lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(tint ?? Color.primary)
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background((tint ?? Color.secondary).opacity(0.15), in: Capsule())
    }
}

/** Runder Knopf mit leichtem Hintergrund (Profil, „…“). */
private struct RoundIcon: View {
    let symbol: String
    var size: CGFloat = 46

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .bold))
            .frame(width: size, height: size)
            .background(Color.secondary.opacity(0.15), in: Circle())
            .contentShape(Circle())
    }
}

/** Ein Knopf statt der linken Knopfspalte: alle seltenen Ziele in einem Menü. */
struct MoreMapMenu: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    let open: (ActiveSheet) -> Void
    @Binding var miniPlayerShown: Bool
    @Binding var weatherPillShown: Bool

    var body: some View {
        Menu {
            Section {
                Button { open(.favorites) } label: { Label("Favoriten & Routen", systemImage: "star.fill") }
                Button { open(.nearby) } label: { Label("In der Nähe", systemImage: "location.magnifyingglass") }
                Button { open(.markers) } label: { Label("Markierungen", systemImage: "mappin.and.ellipse") }
                if settings.parkingMemory, model.parkedCar != nil {
                    Button { open(.parking) } label: { Label("Mein Auto", systemImage: "car.fill") }
                }
            }
            Section {
                if settings.musicButton {
                    Button { miniPlayerShown.toggle() } label: {
                        Label(miniPlayerShown ? "Musik ausblenden" : "Musik", systemImage: "music.note")
                    }
                }
                if settings.weatherButton {
                    Button { weatherPillShown.toggle() } label: {
                        Label(weatherPillShown ? "Wetter ausblenden" : "Wetter", systemImage: "cloud.sun.fill")
                    }
                }
            }
            Section {
                Button { open(.offline) } label: { Label("Offline-Karten", systemImage: "icloud.and.arrow.down") }
                Button { open(.settings) } label: { Label("Einstellungen", systemImage: "gearshape.fill") }
            }
        } label: {
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 48, height: 48)
                .glassCircle()
        }
        .accessibilityLabel("Mehr")
    }
}

/** Schmale Zielzeile: ein Ziel = eine Zeile mit ✕; mehrere Ziele = die bekannte Liste. */
struct CompactWaypointsCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.waypoints.count == 1, let only = model.waypoints.first {
            HStack(spacing: 10) {
                Image(systemName: "mappin.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.red)
                Text(only.label)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button { model.clearDestinations() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Ziele löschen")
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .card()
        } else {
            WaypointsCard()
        }
    }
}

/** Kompaktes Routen-Panel des neuen Designs. */
struct CompactRoutePanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @State private var showElevation = false
    @State private var savingRoute = false
    @State private var routeName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.routeOptions.count > 1 { alternatives }
            chips
            if showElevation, let profile = model.elevationProfile {
                ElevationChart(profile: profile)
            }
            if model.lastRoute != nil, let attribution = model.routeAttribution {
                Text(attribution)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            buttons
        }
        .padding(16)
        .card()
        .sheet(isPresented: $model.showInstructions) {
            InstructionsSheet(instructions: model.instructions, route: model.lastRoute)
                .environmentObject(settings)
        }
        .alert("Route speichern", isPresented: $savingRoute) {
            TextField("Name", text: $routeName)
            Button("Abbrechen", role: .cancel) {}
            Button("Speichern") { model.saveCurrentRoute(name: routeName) }
        } message: {
            Text("Unter „Favoriten & Routen“ jederzeit wieder abrufbar.")
        }
    }

    // MARK: Kopf: Dauer · Strecke, Ankunft, Profil

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let route = model.lastRoute {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(FormatUtils.formatDuration(route.duration))
                            .font(.title2.weight(.bold))
                        Text(FormatUtils.formatDistance(route.distance))
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    Text("Ankunft \(Date().addingTimeInterval(route.duration).formatted(date: .omitted, time: .shortened))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text(model.routeLoading ? "Route wird berechnet …" : "Route planen")
                        .font(.title3.weight(.bold))
                }
            }
            Spacer(minLength: 6)
            Menu {
                Picker("Profil", selection: $settings.routingProfile) {
                    ForEach(RoutingProfile.allCases) { profile in
                        Label(profile.label, systemImage: profile.symbol).tag(profile)
                    }
                }
            } label: {
                RoundIcon(symbol: settings.routingProfile.symbol)
            }
            .accessibilityLabel(Text(verbatim: settings.routingProfile.label))
        }
    }

    // MARK: Alternativen

    private var alternatives: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(model.routeOptions.enumerated()), id: \.element.id) { index, route in
                    let selected = index == model.selectedRouteIndex
                    Button { model.selectRoute(index) } label: {
                        Text(verbatim: "\(FormatUtils.formatDuration(route.duration)) · \(FormatUtils.formatDistance(route.distance))")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(selected ? settings.buttonText : Color.primary)
                            .background(selected ? AnyShapeStyle(settings.accent) : AnyShapeStyle(Color.secondary.opacity(0.15)), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Chips: Meiden, Kosten, Wetter, Verkehr, GPX

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if settings.routingProfile == .car, model.activeTour == nil {
                    AvoidMenu(chip: true)
                }
                if let route = model.lastRoute, let cost = model.fuelCost(meters: route.distance) {
                    InfoChip(symbol: "fuelpump.fill", text: "≈ \(FormatUtils.euro(cost))")
                }
                if let weather = model.routeWeather, let destination = weather.destination {
                    Button { model.openWeather() } label: {
                        if let wet = weather.firstWet {
                            InfoChip(symbol: "cloud.rain.fill",
                                     text: L("Regen ab km %lld", Int((wet.alongMeters / 1000).rounded())),
                                     tint: .orange)
                        } else {
                            InfoChip(symbol: WeatherCode.symbol(destination.weatherCode),
                                     text: "\(Int(destination.temperature.rounded()))° \(WeatherCode.text(destination.weatherCode))")
                        }
                    }
                    .buttonStyle(.plain)
                }
                if settings.trafficRoutePanel, let traffic = model.routeTraffic, traffic.routeId == model.lastRoute?.id {
                    Button { model.openTraffic() } label: { trafficChip(traffic) }
                        .buttonStyle(.plain)
                }
                if let tour = model.activeTour {
                    InfoChip(symbol: "point.topleft.down.curvedto.point.bottomright.up", text: tour.name)
                }
            }
        }
    }

    private func trafficChip(_ traffic: RouteTraffic) -> InfoChip {
        if traffic.onRoute.isEmpty {
            return InfoChip(symbol: "checkmark.circle.fill", text: String(localized: "Autobahn frei"), tint: .green)
        }
        if traffic.onRoute.contains(where: { $0.event.kind == .closure }) {
            return InfoChip(symbol: "nosign", text: String(localized: "Vollsperrung"), tint: .red)
        }
        if traffic.totalDelayMinutes > 0 {
            return InfoChip(symbol: "car.2.fill", text: L("+%lld min Stau", traffic.totalDelayMinutes), tint: .red)
        }
        return InfoChip(symbol: "exclamationmark.triangle.fill", text: L("%lld Meldungen", traffic.onRoute.count), tint: .orange)
    }

    // MARK: Knöpfe

    private var buttons: some View {
        HStack(spacing: 10) {
            if model.lastRoute == nil || model.routeLoading {
                Button { model.calculateRoute() } label: {
                    HStack {
                        if model.routeLoading { ProgressView().tint(.white) }
                        Text("Route berechnen")
                    }
                    .frame(maxWidth: .infinity)
                }
                .adaptiveButtonStyle(prominent: true)
                .disabled(model.routeLoading)
            } else {
                Button { model.startNavigation() } label: {
                    Label("Starten", systemImage: "location.north.line.fill").frame(maxWidth: .infinity)
                }
                .adaptiveButtonStyle(prominent: true)
            }
            Menu {
                Button { model.openAlongRoute() } label: { Label("Auf der Route suchen", systemImage: "magnifyingglass") }
                if settings.routePreviewEnabled {
                    Button { model.showInstructions = true } label: { Label("Anweisungen anzeigen", systemImage: "list.number") }
                    if model.elevationProfile != nil {
                        Button { withAnimation { showElevation.toggle() } } label: {
                            Label(showElevation ? "Höhenprofil ausblenden" : "Höhenprofil", systemImage: "mountain.2.fill")
                        }
                    }
                }
                Divider()
                Button { model.calculateRoute() } label: { Label("Neu berechnen", systemImage: "arrow.clockwise") }
                Button {
                    routeName = model.activeTour?.name ?? (model.waypoints.last?.label.components(separatedBy: ",").first ?? "")
                    savingRoute = true
                } label: { Label("Route speichern", systemImage: "bookmark") }
                if settings.arrivalPlanner {
                    Button { model.openArrivalPlanner() } label: { Label("Ankommen um …", systemImage: "alarm") }
                }
                if settings.routeOffline {
                    Button { model.saveRouteOffline() } label: { Label("Route offline sichern", systemImage: "arrow.down.circle") }
                }
            } label: {
                RoundIcon(symbol: "ellipsis", size: 50)
            }
            .disabled(model.lastRoute == nil)
            .accessibilityLabel("Weitere Aktionen")
        }
        .controlSize(.large)
    }
}
