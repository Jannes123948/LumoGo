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
                Button { open(.guide) } label: { Label("Reiseführer", systemImage: "headphones") }
                if settings.plateGame {
                    Button { open(.plates) } label: { Label("Kennzeichen-Spiel", systemImage: "rectangle.and.text.magnifyingglass") }
                }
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
                Button { settings.rainRadar.toggle() } label: {
                    Label(settings.rainRadar ? "Regenradar ausblenden" : "Regenradar", systemImage: "cloud.rain.fill")
                }
                if settings.weatherButton {
                    Button { weatherPillShown.toggle() } label: {
                        Label(weatherPillShown ? "Wetter ausblenden" : "Wetter", systemImage: "cloud.sun.fill")
                    }
                }
            }
            Section {
                Button { open(.offline) } label: { Label("Offline-Karten", systemImage: "icloud.and.arrow.down") }
                if settings.osmReport || settings.osmNotesOnMap || settings.osmSpeedFix {
                    Button { open(.osm) } label: { Label("OpenStreetMap", systemImage: "exclamationmark.bubble.fill") }
                }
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
                if settings.weatherWarningsPanel, let warnings = model.weatherOnRoute, warnings.routeId == model.lastRoute?.id,
                   let worst = warnings.items.max(by: { $0.warning.level < $1.warning.level }) {
                    Button { model.openWeatherWarnings() } label: {
                        InfoChip(symbol: worst.warning.kind.symbol, text: worst.warning.title, tint: worst.warning.level >= 3 ? .red : .orange)
                    }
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
                PlannerMenuItems()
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

// MARK: - Navigation (neues Design): Leiste zum Hochwischen

/**
 * Untere Navi-Leiste mit Griff: hochwischen (oder Griff antippen) öffnet ein flaches Feld mit zwei Reihen —
 * Melden (Blitzer, Baustelle, Gefahr, Kartenfehler merken, Tempolimit falsch) und Aktionen (Ansagen, HUD,
 * Musik, Wetter, Planer …), seitlich wischbar. Runterwischen auf Feld oder Leiste schließt es wieder.
 */
struct NavDrawer: View {
    @EnvironmentObject private var settings: AppSettings
    /** Querformat: Das Feld steht rechts neben der Navi-Spalte (ContentView), hier bleibt nur die Leiste. */
    let landscape: Bool
    let onHeadUp: () -> Void
    /** Großer Player bzw. Wetter-Blatt (Neues Widget-Design). */
    let onMusic: () -> Void
    let onWeather: () -> Void
    @Binding var expanded: Bool
    @Binding var miniPlayerShown: Bool
    @Binding var weatherPillShown: Bool

    var body: some View {
        VStack(spacing: 8) {
            if expanded, !landscape {
                NavActionsPanel(onHeadUp: onHeadUp, onMusic: onMusic, expanded: $expanded,
                                miniPlayerShown: $miniPlayerShown, weatherPillShown: $weatherPillShown)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            NavBottomBar(onMusic: onMusic, onWeather: onWeather)
                .overlay(alignment: .top) {
                    Capsule()
                        .fill(settings.hudText.opacity(0.45))
                        .frame(width: 40, height: 5)
                        .padding(.top, 6)
                        .frame(maxWidth: .infinity, minHeight: 22, alignment: .top)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.spring(response: 0.3)) { expanded.toggle() } }
                        .accessibilityLabel(expanded ? "Weniger" : "Mehr")
                        .accessibilityAddTraits(.isButton)
                }
        }
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                withAnimation(.spring(response: 0.3)) {
                    if value.translation.height < -25 { expanded = true }
                    if value.translation.height > 25 { expanded = false }
                }
            }
        )
    }
}

/**
 * Aktionsfeld der Navi-Leiste: je eine Reihe zum Melden und für Aktionen, damit viel Karte frei bleibt
 * (Nutzerwunsch). „Auf der Route“ und „Ankunft teilen“ stehen schon in der Leiste darunter.
 */
struct NavActionsPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    let onHeadUp: () -> Void
    let onMusic: () -> Void
    @Binding var expanded: Bool
    @Binding var miniPlayerShown: Bool
    @Binding var weatherPillShown: Bool
    /** Letzte senkrechte Wischbewegung — ein Wisch, der auf einem Knopf beginnt, darf ihn nicht auslösen. */
    @State private var swipedAt = Date.distantPast

    private struct Action: Identifiable {
        let id: String
        /** Kurz (eine Zeile); VoiceOver liest [spoken]. */
        let title: String
        var spoken: String? = nil
        let symbol: String
        let tint: Color
        let run: () -> Void
    }

    private var reportActions: [Action] {
        var list = [
            Action(id: "camera", title: L("Blitzer"), symbol: "camera.fill", tint: .red) { _ = model.addMarker(.speedCamera) },
            Action(id: "works", title: L("Baustelle"), symbol: "hammer.fill", tint: .orange) { _ = model.addMarker(.roadworks) },
            Action(id: "danger", title: L("Gefahr"), symbol: "exclamationmark.triangle.fill", tint: .yellow) { _ = model.addMarker(.danger) },
            Action(id: "mapbug", title: L("Kartenfehler"), spoken: L("Kartenfehler merken"), symbol: "exclamationmark.bubble.fill", tint: .teal) {
                _ = model.addMarker(.note, note: L("Kartenfehler – später melden"))
            },
        ]
        if settings.osmSpeedFix, model.speedLimit != nil {
            list.append(Action(id: "speed", title: L("Tempolimit"), spoken: L("Tempolimit falsch"), symbol: "gauge.medium", tint: .red) { model.speedSignTapped() })
        }
        return list
    }

    private var moreActions: [Action] {
        var list = [
            Action(id: "voice", title: settings.voiceEnabled ? L("Ansagen aus") : L("Ansagen an"),
                   symbol: settings.voiceEnabled ? "speaker.slash.fill" : "speaker.wave.2.fill", tint: .purple) { settings.voiceEnabled.toggle() },
            Action(id: "hud", title: L("Head-up"), symbol: "rectangle.on.rectangle", tint: .green) { onHeadUp() },
        ]
        if settings.musicButton {
            list.append(Action(id: "music", title: L("Musik"), symbol: "music.note", tint: .pink) {
                if !settings.barWidgets { miniPlayerShown.toggle() } else if MusicControl.shared.toggleBarRow(settings) { onMusic() }
            })
        }
        if settings.weatherButton {
            list.append(Action(id: "weather", title: L("Wetter"), symbol: "cloud.sun.fill", tint: .cyan) {
                if settings.barWidgets { settings.barWeatherShown.toggle() } else { weatherPillShown.toggle() }
            })
        }
        if settings.travelGuide {
            list.append(Action(id: "story", title: L("Geschichte"), symbol: "headphones", tint: .orange) { model.tellSomething() })
        }
        if settings.kidsView {
            list.append(Action(id: "kids", title: L("Wann da?"), symbol: "face.smiling", tint: .yellow) { model.requestedSheet = .some(.kids) })
        }
        if settings.plateGame {
            list.append(Action(id: "plates", title: L("Kennzeichen"), symbol: "rectangle.and.text.magnifyingglass", tint: .indigo) {
                model.requestedSheet = .some(.plates)
            })
        }
        if settings.fuelPlanner, settings.routingProfile == .car {
            list.append(Action(id: "fuel", title: L("Tankplaner"), symbol: "fuelpump.fill", tint: .blue) { model.requestedSheet = .some(.fuelPlan) })
        }
        if settings.breakPlanner, model.activeTour == nil {
            list.append(Action(id: "breaks", title: L("Pausenplaner"), symbol: "cup.and.saucer.fill", tint: .brown) { model.requestedSheet = .some(.breakPlan) })
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // In der Probefahrt gibt es nichts zu melden, die Orte wären falsch.
            if model.demoDrive == nil {
                Text("Melden")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(settings.hudText.opacity(0.8))
                    .padding(.horizontal, 14)
                row(reportActions)
                Rectangle().fill(settings.hudText.opacity(0.2)).frame(height: 1).padding(.horizontal, 14)
            }
            row(moreActions)
        }
        .padding(.vertical, 10)
        // Sehr große Schrift ließe das Feld wieder über die Karte wachsen.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .glassPanel(tint: settings.hudBackground.opacity(settings.hudOpacity))
        .simultaneousGesture(closeDrag)
    }

    /** Runterwischen direkt auf dem Feld (die Reihen selbst rollen nur seitlich). */
    private var closeDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                if abs(value.translation.height) > abs(value.translation.width) { swipedAt = Date() }
            }
            .onEnded { value in
                guard value.translation.height > 25, value.translation.height > abs(value.translation.width) else { return }
                withAnimation(.spring(response: 0.3)) { expanded = false }
            }
    }

    /** Eine Reihe; am Rand ist der nächste Knopf angeschnitten zu sehen, wenn es weitergeht. */
    private func row(_ actions: [Action]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 6) {
                ForEach(actions) { button($0) }
            }
            .padding(.horizontal, 10)
        }
    }

    private func button(_ action: Action) -> some View {
        Button {
            guard Date().timeIntervalSince(swipedAt) > 0.3 else { return }
            action.run()
            withAnimation(.spring(response: 0.3)) { expanded = false }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: action.symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(action.tint, in: Circle())
                Text(verbatim: action.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(settings.hudText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: action.spoken ?? action.title))
    }
}
