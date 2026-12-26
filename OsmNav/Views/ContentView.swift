import SwiftUI

enum ActiveSheet: String, Identifiable {
    case settings, favorites, nearby, trips, offline, alongRoute, weather, parking, arrivalPlanner, markers, music, traffic, osm, guide, kids, fuelPlan, breakPlan, warnings, plates
    var id: String { rawValue }
}

/** Hauptbildschirm: Karte + Suchleiste/Ziele oben, Routen-Panel unten, Knöpfe an den Seiten. */
struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var sheet: ActiveSheet?
    @State private var weatherPillShown = false
    @State private var miniPlayerShown = false
    @State private var headUp: HeadUpView.Style?
    @State private var wasInBackground = false
    /** Hochwisch-Menü der Navi-Leiste (neues Design) offen. */
    @State private var navDrawerOpen = false
    /** Fahrt, deren Reise-Poster gezeigt wird. */
    @State private var posterTrip: Trip?

    /** Pfeil steht fest unten im Bild → Namensleiste direkt darunter; sonst über der Ankunftsleiste. */
    private var roadNameUnderPuck: Bool { settings.navPuckLow && model.followEnabled }

    /** Namensleiste ohne Navigation: nur solange die Karte dem Pfeil folgt. */
    private var freeRoadName: String? {
        guard !model.navigationActive, !model.notePicking, settings.roadNameFreeMode, model.followEnabled, model.waypoints.isEmpty,
              !model.showSearchResults else { return nil }
        return model.freeRoadName
    }

    /** Querformat (iPhone quer): Navi-Anzeige und untere Leiste links, Karte rechts (wie Apple Karten). */
    private var landscape: Bool { verticalSizeClass == .compact }

    /** Breite der linken Spalte im Querformat während der Navigation. */
    private func navColumnWidth(_ total: CGFloat) -> CGFloat { min(400, max(300, total * 0.42)) }

    /** Musik-Player und Wetter (volle Breite wie die Suchleiste). */
    @ViewBuilder
    private func topWidgets(width: CGFloat) -> some View {
        if miniPlayerShown, settings.musicButton {
            navColumn(MiniPlayer(onOpen: { sheet = .music }), width: width)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
        if weatherPillShown, settings.weatherButton {
            navColumn(WeatherPill(onOpen: { sheet = .weather }), width: width)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /** Navi-Teile im Querformat in die linke Spalte, sonst volle Breite. */
    private func navColumn<V: View>(_ view: V, width: CGFloat) -> some View {
        view
            .frame(maxWidth: landscape && model.navigationActive ? navColumnWidth(width) : .infinity)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        GeometryReader { screen in
            mainStack(width: screen.size.width, height: screen.size.height + screen.safeAreaInsets.top + screen.safeAreaInsets.bottom)
                .onAppear { model.map.setLeftInset(landscapeInset(screen.size.width)) }
                // Den fertigen Wert beobachten: `onChange` ruft den Block der vorigen Ansicht auf — dort
                // galt beim Drehen noch das alte Format, der Pfeil blieb in der Bildschirmmitte stehen.
                .onChange(of: landscapeInset(screen.size.width)) { model.map.setLeftInset($0) }
        }
    }

    /** Einmal angelegt: ein `Timer.publish` direkt in `body` würde bei jedem Neuzeichnen (in der
     *  Navigation ≈ jede Sekunde) neu starten und nie auslösen. */
    private static let restTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    /** Pfeil im Querformat in die Mitte des freien Bereichs rechts der Navi-Spalte. */
    private func landscapeInset(_ width: CGFloat) -> CGFloat {
        landscapeNav ? navColumnWidth(width) + 12 : 0
    }

    /** Waagerechte Mitte des freien Kartenbereichs (für den Straßennamen unter dem Pfeil).
     *  `full` = ganze Bildschirmbreite, `width` = Breite ohne die sicheren Ränder. */
    private func puckX(full: CGFloat, width: CGFloat) -> CGFloat {
        let inset = landscapeInset(width)
        return inset + (full - inset) / 2
    }

    /** Höhe des Straßennamens: direkt unter dem Pfeil, ohne festen Pfeil am unteren Rand (Querformat). */
    private func roadNameY(_ height: CGFloat) -> CGFloat {
        guard roadNameUnderPuck else { return height - 45 }
        return height * CGFloat(MapController.puckLowScreenFraction) + MapController.puckLabelOffset + 18
    }

    /** Größte Breite des Straßennamens unter dem Pfeil; im Querformat nur zwischen Navi-Spalte und Knöpfen. */
    private func roadNameWidth(full: CGFloat, width: CGFloat) -> CGFloat {
        guard landscapeNav else { return full - 120 }
        let x = puckX(full: full, width: width)
        let safeSide = (full - width) / 2
        let left = x - (safeSide + 12 + navColumnWidth(width) + 8)
        let right = full - x - (safeSide + 12 + 48 + 8)
        return max(100, 2 * min(left, right))
    }

    @ViewBuilder
    private func mainStack(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            MapViewRepresentable(
                controller: model.map,
                engine: settings.mapEngine,
                dark: colorScheme == .dark,
                appearance: MapAppearance(
                    emphasizeStreetNames: settings.emphasizeStreetNames,
                    widerMotorways: settings.widerMotorways,
                    buildings3D: settings.buildings3D,
                    busStops: settings.busStops,
                    railStops: settings.railStops,
                    routeColor: settings.routeHex,
                    puckColor: settings.puckHex,
                    osmRotatable: settings.osmRotatable
                )
            )
            .ignoresSafeArea()

            // Jahreszeiten-Deko (Schnee, Laub, Kürbisse …) über der Karte, unter allen Bedienelementen.
            SeasonalOverlay(season: settings.seasonalDecor && settings.seasonalMapParticles && !model.navigationActive ? Season.current() : nil)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 8) {
                if model.wrongWay {
                    WrongWayBanner().transition(.move(edge: .top).combined(with: .opacity))
                }
                if model.navigationActive {
                    navColumn(NavHudView(), width: width)
                }
                if model.navigationActive {
                    navColumn(DriveExtrasBanners(), width: width)
                    topWidgets(width: width)
                    if let hazard = model.hazardAhead {
                        HazardPill(hazard: hazard)
                            .transition(.opacity)
                    }
                    if let offer = model.jamDetourOffer {
                        navColumn(JamDetourBanner(offer: offer), width: width)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if let offer = model.parkingOffer {
                        navColumn(ParkingOfferBanner(offer: offer), width: width)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if model.sunGlare {
                        SunGlarePill()
                            .transition(.opacity)
                    }
                    if let reckoning = model.deadReckoning {
                        DeadReckoningPill(inTunnel: reckoning.inTunnel)
                            .transition(.opacity)
                    }
                    if !model.motorwayAhead.isEmpty {
                        MotorwayBar()
                            .frame(maxWidth: 340)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                } else {
                    // Musik und Wetter immer unter der Suchleiste, gleich breit wie sie.
                    VStack(spacing: 8) {
                        SearchPanel(onOpenDownloads: { sheet = .offline })
                        topWidgets(width: width)
                    }
                        // Unterkante der oberen Karten → Rand oben beim Einpassen der Route.
                        .background(GeometryReader { geo in
                            Color.clear
                                .onAppear { model.setRouteOverlay(top: geo.frame(in: .global).maxY) }
                                .onChange(of: geo.frame(in: .global).maxY) { model.setRouteOverlay(top: $0) }
                        })
                    if settings.offlineMapsOnly || settings.fullyOffline {
                        Label(settings.fullyOffline ? "Komplett offline" : "Nur Offline-Karten", systemImage: "wifi.slash")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .glassSurface(Capsule(), fallback: Color(.secondarySystemBackground), shadowRadius: 0)
                    }
                    if model.pickingFavoriteLocation {
                        Label("Lange auf die Karte drücken, um den Favoriten zu setzen", systemImage: "hand.tap")
                            .font(.footnote)
                            .padding(10)
                            .glassSurface(Capsule(), fallback: Color(.secondarySystemBackground), shadowRadius: 0)
                    }
                }
                navColumn(CompanionBanners(guide: model.guide, journey: model.journey, navigating: model.navigationActive,
                                           onPoster: { posterTrip = $0 }), width: width)
                if settings.rainRadar, model.rainRadarTime != nil || model.rainRadarLoading { RainRadarPill() }
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    if !model.navigationActive {
                        VStack(alignment: .leading, spacing: 10) {
                            if settings.showCurrentSpeed && settings.speedInFreeMode && model.speedKmh != nil {
                                SpeedIndicator()
                            }
                            // Neues Design: alles Seltene steckt im „Mehr“-Knopf rechts.
                            if !settings.newDesign { leftButtons }
                        }
                    } else if settings.showSpeedLimit || settings.showCurrentSpeed {
                        SpeedIndicator(sideBySide: landscapeNav)
                    }
                    Spacer()
                    if !landscapeNav {
                        restStopPanel
                        rightButtons
                    }
                }
                if model.navigationActive, let newEta = model.etaShiftedTo {
                    navColumn(EtaShiftBanner(newEta: newEta), width: width)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                // Im Querformat steht der Name immer frei über der Karte (siehe unten).
                if model.navigationActive, !landscapeNav, !roadNameUnderPuck, let road = model.hud.roadName {
                    RoadNamePill(name: road)
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                }
                if model.navigationActive {
                    navColumn(Group {
                        if settings.newDesign {
                            NavDrawer(landscape: landscapeNav, onHeadUp: { headUp = .headUp }, expanded: $navDrawerOpen,
                                      miniPlayerShown: $miniPlayerShown, weatherPillShown: $weatherPillShown)
                        } else {
                            NavBottomBar()
                        }
                    }
                    // Figur der Jahreszeit sitzt klein auf der Leiste und wackelt mit dem iPhone.
                    .overlay(alignment: .topTrailing) {
                        if settings.seasonalDecor, settings.seasonalNavMascot {
                            SeasonalMascot(season: Season.current(), fontSize: 26)
                                .fixedSize()
                                .offset(x: -22, y: -30)
                                .allowsHitTesting(false)
                        }
                    }, width: width)
                } else if model.notePicking {
                    NotePickCard()
                } else if !model.waypoints.isEmpty {
                    // Höchstens gut die Hälfte des Bildschirms, damit die Route sichtbar bleibt; das
                    // Panel bekommt seinen Platz vor den Kartenknöpfen (die weichen, siehe leftButtons).
                    CappedHeight(cap: height * 0.55) {
                        if settings.newDesign { CompactRoutePanel() } else { RoutePanel() }
                    }
                        .layoutPriority(1)
                        .background(GeometryReader { geo in
                            Color.clear
                                .onAppear { model.setRouteOverlay(bottom: height - geo.frame(in: .global).minY) }
                                // Fertigen Wert beobachten (siehe landscapeInset): sonst nach dem Drehen die alte Höhe.
                                .onChange(of: height - geo.frame(in: .global).minY) { model.setRouteOverlay(bottom: $0) }
                        })
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            // „Kartenfehler melden“: Pin in der Bildmitte (= Kartenmitte).
            if model.notePicking, !model.navigationActive {
                NotePickPin()
            }

            // Querformat in der Navigation: Knöpfe und Rastanlagen rechts neben der Navi-Spalte.
            if landscapeNav {
                VStack(alignment: .trailing, spacing: 10) {
                    Spacer(minLength: 0)
                    if sideDrawerShown {
                        // Das Hochwisch-Menü braucht die ganze Höhe, die Knöpfe weichen solange.
                        NavActionsPanel(landscape: true, onHeadUp: { headUp = .headUp }, expanded: $navDrawerOpen,
                                        miniPlayerShown: $miniPlayerShown, weatherPillShown: $weatherPillShown)
                            .layoutPriority(1)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        restStopPanel
                        rightButtons
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.leading, navColumnWidth(width) + 24)
                .padding(.trailing, 12)
                .padding(.vertical, 8)
            }

            // Straßenname direkt unter dem Pfeil (wie Google Maps) — die Kamera hält den Pfeil beim
            // Folgen fest an derselben Bildschirmstelle (MapController.setPuckLow).
            // Im Querformat ohne festen Pfeil am unteren Rand der freien Karte.
            if model.navigationActive, roadNameUnderPuck || landscapeNav, !sideDrawerShown, let road = model.hud.roadName {
                GeometryReader { geo in
                    RoadNamePill(name: road)
                        .frame(maxWidth: roadNameWidth(full: geo.size.width, width: width))
                        .fixedSize(horizontal: false, vertical: true)
                        .position(x: puckX(full: geo.size.width, width: width),
                                  y: roadNameY(geo.size.height))
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // Ohne Navigation steht der Pfeil in der Bildmitte — das Schild dort störte (Nutzermeldung),
            // deshalb unten zwischen den Knöpfen, auf Höhe des untersten (48 pt).
            if let road = freeRoadName {
                RoadNamePill(name: road)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: 48)
                    .padding(.horizontal, 90)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if let toast = model.toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassSurface(Capsule(), tint: Color.black.opacity(0.55), fallback: Color.black.opacity(0.8), shadowRadius: 0)
                        .padding(.bottom, 140)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .animation(.easeInOut(duration: 0.2), value: model.navigationActive)
        .animation(.easeInOut(duration: 0.2), value: showCompass)
        .animation(.easeInOut(duration: 0.25), value: model.etaShiftedTo)
        .animation(.easeInOut(duration: 0.25), value: model.motorwayAhead.isEmpty)
        .animation(.easeInOut(duration: 0.2), value: model.deadReckoning)
        .animation(.easeInOut(duration: 0.2), value: model.hazardAhead?.id)
        .animation(.easeInOut(duration: 0.2), value: model.parkedCar == nil)
        .animation(.easeInOut(duration: 0.2), value: freeRoadName)
        .animation(.easeInOut(duration: 0.25), value: miniPlayerShown)
        .animation(.easeInOut(duration: 0.25), value: weatherPillShown)
        .animation(.easeInOut(duration: 0.2), value: model.sunGlare)
        .animation(.easeInOut(duration: 0.25), value: model.restStopsAhead.map(\.id))
        .onAppear {
            model.start()
            model.checkSharedInbox()
            showSeasonGreeting()
            model.map.framesPerSecond = settings.glassFps
            TouchWatcher.install()
        }
        // Ort aus einer anderen App geteilt, während LumoGo im Hintergrund war.
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                model.checkSharedInbox()
                showSeasonGreeting()
                TouchWatcher.install()
                // Nach dem Entsperren während der Navigation gleich die Vollbild-Navi (wie Apple Karten).
                if wasInBackground, settings.restScreenOnUnlock { showRestScreen() }
                wasInBackground = false
                TouchWatcher.lastTouch = Date()
            } else if phase == .background {
                wasInBackground = true
            }
        }
        .onChange(of: settings.glassFps) { model.map.framesPerSecond = $0 }
        .onChange(of: model.navigationActive) { active in
            if !active {
                headUp = nil
                navDrawerOpen = false
            }
        }
        // Ruhe-Bildschirm nach einigen Sekunden ohne Tippen während der Navigation.
        .onReceive(Self.restTimer) { _ in checkRestScreen() }
        .fullScreenCover(item: Binding(get: { headUp.map(HeadUpCover.init) }, set: { headUp = $0?.style })) { cover in
            HeadUpView(style: cover.style)
                .onDisappear { TouchWatcher.lastTouch = Date() }
        }
        .onChange(of: settings.rainRadar) { _ in model.rainRadarSettingChanged() }
        .onChange(of: settings.rainRadarGermany) { _ in model.rainRadarAreaChanged() }
        .onChange(of: settings.rainRadarRadius) { _ in model.rainRadarAreaChanged() }
        .onChange(of: settings.travelGuide) { _ in model.guide.settingsChanged() }
        .onChange(of: settings.voiceEnabled) { _ in model.guide.settingsChanged() }
        .onChange(of: settings.parkingMemory) { _ in model.parkingSettingChanged() }
        .onChange(of: settings.seasonalAppIcon) { on in SeasonalAppIcon.update(enabled: on && settings.seasonalDecor) }
        .onChange(of: settings.seasonalDecor) { on in SeasonalAppIcon.update(enabled: on && settings.seasonalAppIcon) }
        .onChange(of: settings.favoritesOnMap) { _ in model.refreshFavoriteMarkers() }
        .onChange(of: settings.osmNotesOnMap) { _ in model.reloadOsmNotes() }
        // OSM-Hinweise nur ohne Navigation auf der Karte.
        .onChange(of: model.navigationActive) { _ in model.refreshFavoriteMarkers() }
        // Widget, Live-Aktivität (lumogo://…) und Siri-Kurzbefehle.
        .onOpenURL { model.handle($0) }
        .onChange(of: model.requestedSheet) { request in
            guard let request else { return }
            sheet = request
            model.requestedSheet = nil
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .settings: SettingsView(openTrips: { self.sheet = .trips })
            case .favorites: FavoritesView()
            case .nearby: NearbyView()
            case .trips: TripHistoryView()
            case .offline: OfflineMapsScreen()
            case .alongRoute: AlongRouteSheet()
            case .weather: WeatherSheet()
            case .parking: ParkingSheet()
            case .arrivalPlanner: ArrivalPlannerSheet()
            case .markers: MarkersSheet()
            case .music: MusicSheet()
            case .traffic: TrafficSheet()
            case .osm: OsmSheet()
            case .guide: GuideSheet()
            case .kids: KidsSheet()
            case .fuelPlan: FuelPlanSheet()
            case .breakPlan: BreakPlanSheet()
            case .warnings: WeatherWarningsSheet()
            case .plates: PlateGameSheet()
            }
        }
        .sheet(item: $posterTrip) { trip in
            PosterSheet(trip: trip)
        }
        .sheet(item: $model.poiSelection) { _ in
            PoiDetailSheet()
        }
        .sheet(item: $model.pendingFavorite) { pending in
            FavoriteNameSheet(pending: pending)
        }
        .sheet(item: $model.selectedNote) { note in
            NoteSheet(note: note)
        }
        .sheet(item: $model.speedFixEditor) { fix in
            SpeedFixSheet(fix: fix)
        }
        .confirmationDialog(model.selectedMarker?.title ?? "", isPresented: Binding(get: { model.selectedMarker != nil }, set: { if !$0 { model.selectedMarker = nil } }), titleVisibility: .visible, presenting: model.selectedMarker) { marker in
            Button("Hierhin navigieren") {
                model.navigateNow(to: Favorite(id: marker.id, name: marker.title, point: marker.point, isHome: false))
            }
            Button("Markierung löschen", role: .destructive) { model.removeMarker(id: marker.id) }
            Button("Abbrechen", role: .cancel) {}
        } message: { marker in
            Text(marker.kind.label)
        }
        .alert("Hinweis", isPresented: Binding(get: { model.alertMessage != nil }, set: { if !$0 { model.alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    /** Bei wenig Höhe (Routen-Panel offen, große Schrift) nur die wichtigsten Knöpfe — sonst schob die
     *  Knopfspalte das Panel unten aus dem Bildschirm. */
    private var leftButtons: some View {
        GlassGroup {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 10) { leftButtonItems(compact: false) }
                VStack(spacing: 10) { leftButtonItems(compact: true) }
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func leftButtonItems(compact: Bool) -> some View {
            if settings.parkingMemory, model.parkedCar != nil {
                MapButton(symbol: "car.fill") { sheet = .parking }
                    .accessibilityLabel("Mein Auto")
                    .transition(.scale.combined(with: .opacity))
            }
            if !compact {
                MapButton(symbol: "location.magnifyingglass") { sheet = .nearby }
            }
            MapButton(symbol: "star.fill") { sheet = .favorites }
            if !compact {
                MapButton(symbol: "mappin.and.ellipse") { sheet = .markers }
                    .accessibilityLabel("Markierungen")
                MapButton(symbol: "icloud.and.arrow.down") { sheet = .offline }
            }
            if settings.osmReport || settings.osmNotesOnMap || settings.osmSpeedFix {
                MapButton(symbol: "exclamationmark.bubble.fill") { sheet = .osm }
                    .accessibilityLabel("OpenStreetMap")
            }
            MapButton(symbol: "gearshape.fill") { sheet = .settings }
    }

    /** Feiertagsgruß (Weihnachten, Silvester, Neujahr, Ostern, Halloween) einmal am Tag. */
    private func showSeasonGreeting() {
        SeasonalAppIcon.update(enabled: settings.seasonalDecor && settings.seasonalAppIcon)
        guard settings.seasonalDecor, let text = Season.pendingGreeting() else { return }
        model.showToast(text)
    }

    /** Nach [restScreenSeconds] ohne Tippen während der Navigation auf den Ruhe-Bildschirm wechseln. */
    private func checkRestScreen() {
        let seconds = settings.restScreenSeconds
        guard seconds > 0, scenePhase == .active,
              Date().timeIntervalSince(TouchWatcher.lastTouch) >= Double(seconds) else { return }
        showRestScreen()
    }

    private func showRestScreen() {
        guard model.navigationActive, headUp == nil, sheet == nil, model.poiSelection == nil else { return }
        headUp = .rest
    }

    /** Kompass nur in der drehbaren Vektorkarte: frei bei gedrehter Karte, in der Navigation immer. */
    private var showCompass: Bool {
        settings.showCompassButton && model.mapRotatable &&
            (model.navigationActive || abs(model.mapDirection) >= 1 && abs(model.mapDirection - 360) >= 1)
    }

    private var landscapeNav: Bool { landscape && model.navigationActive }

    /** Hochwisch-Menü rechts neben der Navi-Spalte (nur Querformat). */
    private var sideDrawerShown: Bool { landscapeNav && settings.newDesign && navDrawerOpen }

    @ViewBuilder
    private var restStopPanel: some View {
        if model.navigationActive, settings.restAreaPanel, !model.restStopsAhead.isEmpty {
            RestStopPanel(stops: Array(model.restStopsAhead.prefix(landscape ? 2 : 3)))
                .transition(.opacity)
        }
    }

    /** Übereinander. Im Hochformat bei wenig Höhe (Navigation: Navi-Leiste oben, Ankunftsleiste unten)
     *  zuerst die weniger wichtigen Knöpfe weglassen — früher rutschten sie dann als waagerechte Reihe
     *  quer über die Karte (Nutzermeldung). Nur im Querformat nebeneinander. */
    private var rightButtons: some View {
        GlassGroup {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 10) { rightButtonItems }
                if landscape {
                    HStack(spacing: 10) { rightButtonItems }
                } else {
                    VStack(spacing: 10) { reducedRightButtonItems(minimal: false) }
                    VStack(spacing: 10) { reducedRightButtonItems(minimal: true) }
                }
                EmptyView()
            }
        }
    }

    /** Wenig Platz: Kompass, Standort, HUD (Navigation) und 3D; ganz knapp nur Kompass und Standort. */
    @ViewBuilder
    private func reducedRightButtonItems(minimal: Bool) -> some View {
        if showCompass {
            CompassButton(direction: model.mapDirection, northUp: model.northUpNavigation) { model.compassTapped() }
        }
        if !minimal {
            if model.navigationActive {
                MapButton(text: "HUD") { headUp = .headUp }
                    .accessibilityLabel("Head-up-Anzeige")
            } else if settings.newDesign {
                MoreMapMenu(open: { sheet = $0 }, miniPlayerShown: $miniPlayerShown, weatherPillShown: $weatherPillShown)
            }
            if settings.mapEngine.supports3D {
                MapButton(text: model.is3DEnabled ? "2D" : "3D") { model.toggle3D() }
            }
        }
        if !model.followEnabled {
            MapButton(symbol: "location.fill") { model.recenter() }
        }
    }

    @ViewBuilder
    private var rightButtonItems: some View {
        if settings.newDesign && !model.navigationActive {
            if showCompass {
                CompassButton(direction: model.mapDirection, northUp: model.northUpNavigation) { model.compassTapped() }
                    .transition(.scale.combined(with: .opacity))
            }
            MoreMapMenu(open: { sheet = $0 }, miniPlayerShown: $miniPlayerShown, weatherPillShown: $weatherPillShown)
            if settings.mapEngine.supports3D {
                MapButton(text: model.is3DEnabled ? "2D" : "3D") { model.toggle3D() }
            }
            if !model.followEnabled {
                MapButton(symbol: "location.fill") { model.recenter() }
            }
        } else {
            classicRightButtonItems
        }
    }

    @ViewBuilder
    private var classicRightButtonItems: some View {
            if showCompass {
                CompassButton(direction: model.mapDirection, northUp: model.northUpNavigation) { model.compassTapped() }
                    .transition(.scale.combined(with: .opacity))
            }
            if model.navigationActive {
                MapButton(text: "HUD") { headUp = .headUp }
                    .accessibilityLabel("Head-up-Anzeige")
            }
            if !settings.newDesign, model.navigationActive || settings.travelGuide { JourneyMenuButton() }
            if settings.musicButton {
                MapButton(symbol: "music.note") { miniPlayerShown.toggle() }
                    .accessibilityLabel("Musik")
            }
            if settings.weatherButton {
                // Wetter-Pille unter der Navigationsleiste ein-/ausblenden (Route bleibt sichtbar).
                MapButton(symbol: "cloud.sun.fill") { weatherPillShown.toggle() }
                    .accessibilityLabel("Wetter")
            }
            if settings.mapEngine.supports3D {
                MapButton(text: model.is3DEnabled ? "2D" : "3D") { model.toggle3D() }
            }
            if !model.followEnabled {
                MapButton(symbol: "location.fill") { model.recenter() }
            }
    }
}

/** Kompass-Knopf: Nadel zeigt nach Norden; in „Norden oben“ während der Navigation hervorgehoben. */
struct CompassButton: View {
    let direction: Double
    let northUp: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(northUp ? Color.accentColor : Color.red)
                    .rotationEffect(.degrees(-direction))
                Text("N")
                    .font(.system(size: 9, weight: .heavy))
                    .offset(y: -17)
                    .rotationEffect(.degrees(-direction))
            }
            .frame(width: 48, height: 48)
            .glassCircle()
        }
        .accessibilityLabel(northUp ? "Kompass, Norden oben" : "Kompass")
    }
}

/** Runder, schwebender Kartenknopf (Pendant zu den FABs der Android-Version). */
struct MapButton: View {
    var symbol: String?
    var text: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                } else {
                    Text(text ?? "").font(.system(size: 15, weight: .bold))
                }
            }
            .frame(width: 48, height: 48)
            .glassCircle()
        }
    }
}

extension View {
    /** Abgerundete "Karte" als Hintergrund für Panels über der Karte — Liquid Glass ab iOS 26. */
    func card() -> some View { glassCard() }
}

/** Jahreszeiten-Deko als SwiftUI-Ansicht (`SeasonalEffectView`, CAEmitterLayer). */
/** Begrenzt die angebotene Höhe, ohne (wie `.frame(maxHeight:)`) selbst größer als der Inhalt zu werden. */
struct CappedHeight: Layout {
    let cap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let height = min(proposal.height ?? cap, cap)
        return child.sizeThatFits(ProposedViewSize(width: proposal.width, height: height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/** Hülle für `.fullScreenCover(item:)`. */
private struct HeadUpCover: Identifiable {
    let style: HeadUpView.Style
    var id: String { style == .rest ? "rest" : "hud" }
}
