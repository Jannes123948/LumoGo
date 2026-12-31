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
    /** So viel verdecken Hochwisch-Menü bzw. die hohe Leiste mit Musik unten (0 = nichts) → Pfeil und
     *  Straßenname rücken darüber. Hochformat und Querformat (Menü rechts) getrennt gemessen. */
    @State private var bottomCover: CGFloat = 0
    @State private var sideMenuCover: CGFloat = 0
    private var menuCover: CGFloat { max(bottomCover, sideMenuCover) }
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

    /** „Neues Widget-Design“: Musik und Wetter sitzen während der Navigation in der unteren Leiste. */
    private var widgetsInBar: Bool { settings.barWidgets && model.navigationActive }

    /** Musik-Player und Wetter (volle Breite wie die Suchleiste). */
    @ViewBuilder
    private func topWidgets(width: CGFloat) -> some View {
        if miniPlayerShown, settings.musicButton, !widgetsInBar {
            navColumn(MiniPlayer(onOpen: { sheet = .music }), width: width)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
        if weatherPillShown, settings.weatherButton, !widgetsInBar {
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
        return MapController.puckY(height: height, covered: menuCover) + MapController.puckLabelOffset + 18
    }

    /** Verdeckte Höhe im Hochformat; [below] = alles unterhalb des freien Kartenbereichs. */
    private func portraitMenuCover(_ below: CGFloat) -> CGFloat {
        guard model.navigationActive, !landscapeNav else { return 0 }
        return settings.newDesign && navDrawerOpen || settings.barWidgets ? below : 0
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
                // Der ganze freie Platz zwischen den Hinweisen oben und der Leiste unten. Die Knöpfe zählen
                // selbst ab, wie viele hineinpassen: Mit `ViewThatFits` ragten sie unter die Leiste, sobald
                // oben eine Geschichte dazukam (Nutzermeldung).
                GeometryReader { area in
                    // Mindesthöhe 0: Passt etwas nicht, ragt es nach oben über die Karte, nie unter die Leiste.
                    sideControls(height: area.size.height)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .bottom)
                        .onChange(of: portraitMenuCover(height - area.frame(in: .global).maxY)) { bottomCover = $0 }
                }
                .layoutPriority(-1)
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
                            NavDrawer(landscape: landscapeNav, onHeadUp: { headUp = .headUp }, onMusic: { sheet = .music },
                                      onWeather: { sheet = .weather }, expanded: $navDrawerOpen,
                                      miniPlayerShown: $miniPlayerShown, weatherPillShown: $weatherPillShown)
                        } else {
                            NavBottomBar(onMusic: { sheet = .music }, onWeather: { sheet = .weather })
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
            // Bei offenem Menü und vielen Hinweisen bleibt die Leiste mit dem Griff im Bild (Nutzermeldung:
            // ließ sich nicht mehr runterwischen).
            .frame(minHeight: 0, maxHeight: .infinity, alignment: navDrawerOpen ? .bottom : .center)

            // „Kartenfehler melden“: Pin in der Bildmitte (= Kartenmitte).
            if model.notePicking, !model.navigationActive {
                NotePickPin()
            }

            // Querformat in der Navigation: Knöpfe rechts neben der Navi-Spalte.
            if landscapeNav {
                Group {
                    if sideDrawerShown {
                        // Solange das Hochwisch-Menü offen ist, weichen die Knöpfe — so bleibt darüber Karte frei.
                        NavActionsPanel(onHeadUp: { headUp = .headUp }, onMusic: { sheet = .music }, expanded: $navDrawerOpen,
                                        miniPlayerShown: $miniPlayerShown, weatherPillShown: $weatherPillShown)
                            // Feld + Rand unten (8) + Home-Balken (21).
                            .background(GeometryReader { geo in
                                Color.clear
                                    .onAppear { sideMenuCover = geo.size.height + 29 }
                                    .onChange(of: geo.size.height) { sideMenuCover = $0 + 29 }
                            })
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        GeometryReader { area in
                            rightButtons(height: area.size.height)
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .bottomTrailing)
                        }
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
            if model.navigationActive, roadNameUnderPuck || landscapeNav && !sideDrawerShown, let road = model.hud.roadName {
                GeometryReader { geo in
                    RoadNamePill(name: road)
                        .frame(maxWidth: roadNameWidth(full: geo.size.width, width: width))
                        .fixedSize(horizontal: false, vertical: true)
                        .position(x: puckX(full: geo.size.width, width: width),
                                  y: roadNameY(geo.size.height))
                        .animation(.easeInOut(duration: 0.25), value: menuCover)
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
                        // Mit Musikzeile ist die Leiste höher.
                        .padding(.bottom, widgetsInBar ? 165 : 140)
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
        .onChange(of: navDrawerOpen) { open in
            if !open { sideMenuCover = 0 }
        }
        .onChange(of: landscape) { _ in navDrawerOpen = false }
        .onChange(of: menuCover) { model.map.setCovered($0) }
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

    /** Knopf (48 pt) + Abstand. */
    private static let buttonSlot: CGFloat = 58

    /** Untere Reihe über der Leiste: links Tempo, Rast- und Tanksymbole bzw. Knöpfe, rechts die Kartenknöpfe. */
    private func sideControls(height: CGFloat) -> some View {
        HStack(alignment: .bottom) {
            if model.navigationActive {
                if landscapeNav {
                    HStack(alignment: .bottom, spacing: 10) {
                        navSpeed
                        restStopSigns(height: height)
                    }
                } else {
                    VStack(spacing: 8) {
                        // Schild, Tempo-Feld und Abstände brauchen 130 pt.
                        restStopSigns(height: height - 130)
                        navSpeed
                    }
                }
            } else {
                let showSpeed = settings.showCurrentSpeed && settings.speedInFreeMode && model.speedKmh != nil
                VStack(alignment: .leading, spacing: 10) {
                    if showSpeed { SpeedIndicator() }
                    // Neues Design: alles Seltene steckt im „Mehr“-Knopf rechts.
                    if !settings.newDesign { leftButtons(height: height - (showSpeed ? 64 : 0)) }
                }
            }
            Spacer()
            if !landscapeNav { rightButtons(height: height) }
        }
    }

    @ViewBuilder
    private var navSpeed: some View {
        if settings.showSpeedLimit || settings.showCurrentSpeed { SpeedIndicator(sideBySide: landscapeNav) }
    }

    /** Bei wenig Höhe (Routen-Panel offen, große Schrift) nur die wichtigsten Knöpfe — sonst schob die
     *  Knopfspalte das Panel unten aus dem Bildschirm. */
    private func leftButtons(height: CGFloat) -> some View {
        let car = settings.parkingMemory && model.parkedCar != nil ? 1 : 0
        let osm = settings.osmReport || settings.osmNotesOnMap || settings.osmSpeedFix ? 1 : 0
        let slots = Int((height + 10) / Self.buttonSlot)
        return GlassGroup {
            // Favoriten + Einstellungen immer, dazu In der Nähe, Markierungen und Offline-Karten.
            if slots >= 5 + car + osm {
                VStack(spacing: 10) { leftButtonItems(compact: false) }
            } else if slots >= 2 + car + osm {
                VStack(spacing: 10) { leftButtonItems(compact: true) }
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

    /** Bank (Rastanlagen, Autobahn) bzw. Zapfsäule (nächste Tankstelle, übrige Straßen); so viele, wie in [height] passen. */
    @ViewBuilder
    private func restStopSigns(height: CGFloat) -> some View {
        let room = Int((height + RestStopSigns.spacing) / (RestStopSigns.itemHeight(large: settings.largeHud) + RestStopSigns.spacing))
        let count = landscapeNav ? (room > 0 ? 3 : 0) : min(3, max(0, room))
        if settings.restAreaPanel, count > 0, !model.restStopsAhead.isEmpty {
            RestStopSigns(stops: Array(model.restStopsAhead.prefix(count)), horizontal: landscapeNav)
                .transition(.opacity)
        }
    }

    /** Kartenknöpfe rechts, in der Reihenfolge von oben nach unten. */
    private enum SideButton: Int, CaseIterable, Identifiable {
        case compass, more, headUp, journey, music, weather, threeD, locate
        var id: Int { rawValue }
        /** Bei wenig Höhe zuerst weglassen; Kompass und Standort bleiben. */
        static let dropOrder: [SideButton] = [.weather, .music, .journey, .threeD, .headUp, .more]
    }

    private func wants(_ button: SideButton) -> Bool {
        let nav = model.navigationActive
        // Neues Design ohne Navigation: Musik, Wetter & Co. stecken im „Mehr“-Knopf.
        let compact = settings.newDesign && !nav
        // Offenes Hochwisch-Menü: HUD, Musik und Wetter stehen dort, rechts bleibt die Karte frei.
        let inMenu = settings.newDesign && nav && navDrawerOpen
        switch button {
        case .compass: return showCompass
        case .more: return compact
        case .headUp: return nav && !inMenu
        case .journey: return !settings.newDesign && (nav || settings.travelGuide)
        // Auch im Neuen Widget-Design: Die Knöpfe blenden Musik und Wetter in der Leiste aus und ein (Nutzerwunsch).
        case .music: return settings.musicButton && !compact && !inMenu
        case .weather: return settings.weatherButton && !compact && !inMenu
        case .threeD: return settings.mapEngine.supports3D
        case .locate: return !model.followEnabled
        }
    }

    /** Übereinander, höchstens so viele, wie in [height] passen: zuerst fallen die weniger wichtigen weg —
     *  früher rutschten sie dann als waagerechte Reihe quer über die Karte (Nutzermeldung). Nur im
     *  Querformat bei wenig Höhe nebeneinander. */
    private func rightButtons(height: CGFloat) -> some View {
        let wanted = SideButton.allCases.filter { wants($0) }
        let slots = Int((height + 10) / Self.buttonSlot)
        var fitting = slots > 0 ? wanted : []
        for button in SideButton.dropOrder where fitting.count > slots { fitting.removeAll { $0 == button } }
        let column = fitting
        let sideways = landscape && slots > 0 && column.count < wanted.count
        return GlassGroup {
            if sideways {
                HStack(spacing: 10) { ForEach(wanted) { rightButton($0) } }
            } else {
                VStack(spacing: 10) { ForEach(column) { rightButton($0) } }
            }
        }
    }

    @ViewBuilder
    private func rightButton(_ button: SideButton) -> some View {
        switch button {
        case .compass:
            CompassButton(direction: model.mapDirection, northUp: model.northUpNavigation) { model.compassTapped() }
                .transition(.scale.combined(with: .opacity))
        case .more:
            MoreMapMenu(open: { sheet = $0 }, miniPlayerShown: $miniPlayerShown, weatherPillShown: $weatherPillShown)
        case .headUp:
            MapButton(text: "HUD") { headUp = .headUp }
                .accessibilityLabel("Head-up-Anzeige")
        case .journey:
            JourneyMenuButton()
        case .music:
            MapButton(symbol: "music.note") {
                if !widgetsInBar { miniPlayerShown.toggle() } else if MusicControl.shared.toggleBarRow(settings) { sheet = .music }
            }
                .accessibilityLabel("Musik")
        case .weather:
            // Wetter-Pille unter der Navigationsleiste ein-/ausblenden (Route bleibt sichtbar).
            MapButton(symbol: "cloud.sun.fill") { if widgetsInBar { settings.barWeatherShown.toggle() } else { weatherPillShown.toggle() } }
                .accessibilityLabel("Wetter")
        case .threeD:
            MapButton(text: model.is3DEnabled ? "2D" : "3D") { model.toggle3D() }
        case .locate:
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
