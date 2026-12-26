import SwiftUI

// MARK: - Tankplaner

/** Reichweite eingeben → bester Tankstopp auf der Route, mit Rechnung, ob sich der Umweg lohnt. */
struct FuelPlanSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var options: [FuelOption] = []
    @State private var state: PlannerState = .idle
    @State private var task: Task<Void, Never>?

    private var routeKm: Double { (model.weatherRoute().map { AlongRouteSearch.cumulativeDistances($0.line).last ?? 0 } ?? 0) / 1000 }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Reichweite jetzt")
                            Spacer()
                            Text(verbatim: "\(Int(settings.fuelRangeKm)) km").font(.headline).monospacedDigit()
                        }
                        Slider(value: $settings.fuelRangeKm, in: 20...1200, step: 10).accessibilityLabel("Reichweite jetzt")
                    }
                    Stepper(value: $settings.fuelReserveKm, in: 10...200, step: 10) {
                        Text(verbatim: L("Reserve: %lld km", Int(settings.fuelReserveKm)))
                    }
                    Stepper(value: $settings.fuelTankLiters, in: 5...120, step: 5) {
                        Text(verbatim: L("Tankmenge: %lld Liter", Int(settings.fuelTankLiters)))
                    }
                    Button { search() } label: { Label("Tankstopp suchen", systemImage: "fuelpump.fill").frame(maxWidth: .infinity) }
                        .adaptiveButtonStyle(prominent: true)
                        .disabled(state == .loading)
                } footer: {
                    Text(settings.tankerkoenigKey.isEmpty
                         ? "Die Reichweite steht im Bordcomputer. Ohne Tankerkönig-Schlüssel (Einstellungen → Navigation → Spritkosten) sind keine Preise bekannt, dann zählt nur der Umweg."
                         : "Die Reichweite steht im Bordcomputer. Verglichen wird mit der günstigsten Tankstelle direkt an der Strecke, der Sprit für den Umweg ist abgezogen.")
                }
                results
            }
            .navigationTitle("Tankplaner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Schließen") { dismiss() } } }
            .onDisappear { task?.cancel() }
        }
    }

    @ViewBuilder
    private var results: some View {
        switch state {
        case .idle: EmptyView()
        case .loading:
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Tankstellen auf der Route werden gesucht …").foregroundStyle(.secondary)
                }
            }
        case .notNeeded(let left):
            Section { Label(L("Reicht bis zum Ziel, dort bleiben etwa %lld km übrig.", left), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
        case .failed(let message):
            Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
        case .done:
            Section {
                if options.isEmpty { Text("Keine Tankstelle im Suchbereich gefunden. Größerer Suchbereich: Einstellungen → Navigation.").foregroundStyle(.secondary) }
                ForEach(options.prefix(12)) { option in
                    Button {
                        model.addStopOnRoute(option.place)
                        dismiss()
                    } label: { row(option) }
                    .foregroundStyle(.primary)
                }
            } footer: {
                if !options.isEmpty { Text("Antippen fügt die Tankstelle als Zwischenstopp ein.") }
            }
        }
    }

    private func row(_ option: FuelOption) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 2) {
                Text(FormatUtils.formatDistance(option.place.alongMeters)).font(.subheadline.weight(.bold)).monospacedDigit()
                Text("+\(option.place.detourMinutes) Min.").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 66)
            VStack(alignment: .leading, spacing: 3) {
                if option.recommended {
                    Text("Empfohlen").font(.caption2.weight(.heavy)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(Color.green, in: Capsule())
                }
                Text(verbatim: option.place.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                if let type = option.place.fuelType { FuelPriceView(type: type, price: option.place.price) }
                Text(verbatim: verdict(option)).font(.caption).foregroundStyle(option.worthIt ? Color.green : .secondary)
                Text(verbatim: L("Dort noch etwa %lld km Reichweite", Int(option.rangeLeftKm))).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "plus.circle.fill").foregroundStyle(.tint).font(.title3)
        }
        .contentShape(Rectangle())
    }

    private func verdict(_ option: FuelOption) -> String {
        guard let saving = option.netSaving else { return option.place.detail ?? L("Preis unbekannt") }
        if option.worthIt { return L("Spart %@ trotz Umweg", FormatUtils.euro(saving)) }
        if option.place.offsetMeters <= 300 { return L("Direkt an der Strecke") }
        return L("Umweg lohnt sich nicht")
    }

    private func search() {
        task?.cancel()
        options = []
        guard let route = model.weatherRoute(), route.line.count >= 2 else {
            state = .failed(L("Bitte zuerst eine Route berechnen."))
            return
        }
        if FuelPlanner.window(rangeKm: settings.fuelRangeKm, reserveKm: settings.fuelReserveKm, routeMeters: routeKm * 1000) == nil {
            state = .notNeeded(max(0, Int(settings.fuelRangeKm - routeKm)))
            return
        }
        state = .loading
        let key = settings.tankerkoenigKey.trimmingCharacters(in: .whitespaces)
        let fuel = key.isEmpty ? nil : (key: key, type: settings.fuelType)
        let range = settings.fuelRangeKm, reserve = settings.fuelReserveKm, liters = settings.fuelTankLiters
        let corridor = Double(max(settings.alongRouteCorridor, 2000)), consumption = settings.fuelConsumption
        task = Task {
            do {
                let found = try await FuelPlanner.search(line: route.line, rangeKm: range, reserveKm: reserve, corridor: corridor,
                                                         consumption: consumption, liters: liters, fuel: fuel)
                guard !Task.isCancelled else { return }
                options = found
                state = .done
            } catch {
                if !Task.isCancelled { state = .failed(PlannerState.message(error)) }
            }
        }
    }
}

enum PlannerState: Equatable {
    case idle, loading, done
    case notNeeded(Int)
    case failed(String)

    static func message(_ error: Error) -> String {
        if case AppError.offlineMode = error { return L("Braucht Internet (Offline-Modus ist an).") }
        return L("Suche fehlgeschlagen (Server überlastet?).")
    }
}

// MARK: - Pausenplaner

/** Teilt die Fahrt in Etappen und schlägt Rastplätze nach Wunsch vor. */
struct BreakPlanSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var breaks: [PlannedBreak] = []
    /** Gewählter Platz je Pause; fehlt der Eintrag, wird sie ausgelassen. */
    @State private var chosen: [Int: String] = [:]
    @State private var state: PlannerState = .idle
    @State private var task: Task<Void, Never>?

    private var wishes: Set<RestAmenity> { Set(settings.breakWishes.compactMap(RestAmenity.init(rawValue:))) }

    private var selection: [AlongRoutePlace] {
        breaks.compactMap { item in item.spots.first { $0.id == chosen[item.id] }?.place }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Pause alle", selection: $settings.breakPlanMinutes) {
                        ForEach([60, 90, 120, 150, 180, 240], id: \.self) { Text(verbatim: FormatUtils.formatDuration(Double($0 * 60))).tag($0) }
                    }
                    ForEach(RestAmenity.allCases, id: \.self) { amenity in
                        Toggle(isOn: wish(amenity)) { Label(amenity.label, systemImage: amenity.symbol) }
                    }
                    Button { plan() } label: { Label("Pausen planen", systemImage: "cup.and.saucer.fill").frame(maxWidth: .infinity) }
                        .adaptiveButtonStyle(prominent: true)
                        .disabled(state == .loading)
                } header: {
                    Text("Was soll es dort geben?")
                } footer: {
                    Text("Gesucht wird ab 30 Minuten vor der gewünschten Zeit, auf der Autobahn nur in deiner Fahrtrichtung. Das Angebot kommt aus OpenStreetMap und ist nicht überall vollständig.")
                }
                results
            }
            .navigationTitle("Pausenplaner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Schließen") { dismiss() } } }
            .onDisappear { task?.cancel() }
        }
    }

    @ViewBuilder
    private var results: some View {
        switch state {
        case .idle: EmptyView()
        case .loading:
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Rastplätze werden gesucht …").foregroundStyle(.secondary)
                }
            }
        case .notNeeded:
            Section { Label("Die Fahrt ist so kurz, dass du keine Pause einplanen musst.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
        case .failed(let message):
            Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
        case .done:
            ForEach(breaks) { item in
                Section {
                    if item.spots.isEmpty { Text("Kein Rastplatz gefunden.").foregroundStyle(.secondary) }
                    ForEach(item.spots) { spot in
                        Button { chosen[item.id] = chosen[item.id] == spot.id ? nil : spot.id } label: { row(spot, selected: chosen[item.id] == spot.id) }
                            .foregroundStyle(.primary)
                    }
                } header: {
                    Text(verbatim: L("Pause %lld nach etwa %@", item.id + 1, FormatUtils.formatDuration(item.afterSeconds)))
                }
            }
            Section {
                Button {
                    model.addStopsOnRoute(selection)
                    dismiss()
                } label: { Label("Pausen übernehmen", systemImage: "plus.circle.fill").frame(maxWidth: .infinity) }
                    .adaptiveButtonStyle(prominent: true)
                    .disabled(selection.isEmpty)
            } footer: {
                Text("Die Pausen werden Zwischenstopps deiner Route. Ihre Dauer ist in der Ankunftszeit nicht enthalten.")
            }
        }
    }

    private func row(_ spot: BreakSpot, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(selected ? Color.green : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: spot.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                HStack(spacing: 8) {
                    ForEach(RestAmenity.allCases.filter { spot.amenities.contains($0) }, id: \.self) { amenity in
                        Image(systemName: amenity.symbol)
                            .foregroundStyle(wishes.contains(amenity) ? Color.green : .secondary)
                            .accessibilityLabel(Text(verbatim: amenity.label))
                    }
                }
                .font(.caption)
            }
            Spacer(minLength: 4)
            Text(FormatUtils.formatDistance(spot.alongMeters)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func wish(_ amenity: RestAmenity) -> Binding<Bool> {
        Binding(get: { settings.breakWishes.contains(amenity.rawValue) }, set: { on in
            settings.breakWishes = settings.breakWishes.filter { $0 != amenity.rawValue } + (on ? [amenity.rawValue] : [])
        })
    }

    private func plan() {
        task?.cancel()
        breaks = []
        chosen = [:]
        guard let route = model.weatherRoute(), route.line.count >= 2 else {
            state = .failed(L("Bitte zuerst eine Route berechnen."))
            return
        }
        let interval = Double(settings.breakPlanMinutes * 60), wishes = wishes
        if BreakPlanner.targets(duration: route.duration, interval: interval).isEmpty {
            state = .notNeeded(0)
            return
        }
        state = .loading
        task = Task {
            do {
                let found = try await BreakPlanner.plan(line: route.line, duration: route.duration, interval: interval, wishes: wishes)
                guard !Task.isCancelled else { return }
                breaks = found
                for item in found { chosen[item.id] = item.spots.first?.id }
                state = .done
            } catch {
                if !Task.isCancelled { state = .failed(PlannerState.message(error)) }
            }
        }
    }
}

// MARK: - Menüeinträge

/** Einträge für die „Mehr“-Menüs im Routen-Panel. */
struct PlannerMenuItems: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        if settings.fuelPlanner, settings.routingProfile == .car {
            Button { model.requestedSheet = .some(.fuelPlan) } label: { Label("Tankplaner", systemImage: "fuelpump.fill") }
        }
        if settings.breakPlanner, model.activeTour == nil {
            Button { model.requestedSheet = .some(.breakPlan) } label: { Label("Pausenplaner", systemImage: "cup.and.saucer.fill") }
        }
        if settings.demoDrive, !model.navigationActive {
            Button { model.startDemoDrive() } label: { Label("Probefahrt", systemImage: "play.rectangle.fill") }
        }
    }
}

/** Klassisches Design: ein Kartenknopf für alles rund um die lange Fahrt. */
struct JourneyMenuButton: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Menu {
            Button { model.tellSomething() } label: { Label("Geschichte erzählen", systemImage: "headphones") }
            Button { model.requestedSheet = .some(.guide) } label: { Label("Reiseführer", systemImage: "book.fill") }
            if model.navigationActive {
                if settings.kidsView {
                    Button { model.requestedSheet = .some(.kids) } label: { Label("Wann sind wir da?", systemImage: "face.smiling") }
                }
                PlannerMenuItems()
            }
            if settings.plateGame {
                Button { model.requestedSheet = .some(.plates) } label: { Label("Kennzeichen-Spiel", systemImage: "rectangle.and.text.magnifyingglass") }
            }
        } label: {
            Image(systemName: "headphones").font(.system(size: 18, weight: .semibold)).frame(width: 48, height: 48).glassCircle()
        }
        .accessibilityLabel("Reiseführer und Planer")
    }
}
