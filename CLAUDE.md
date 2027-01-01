# LumoGo (iOS) – Arbeitsnotizen für Claude

SwiftUI-Navi-App (Anzeigename **LumoGo**, intern `OsmNav`/`com.jannehorst.osmnav`, iOS 16+). Karte: MapLibre,
Routing: OSRM, Suche: Nominatim/Overpass. Details: `README.md`. Sprache der Oberfläche/Doku: **Deutsch**
(Quellsprache), Englisch über String-Kataloge. Der Nutzer schreibt Deutsch → auf Deutsch antworten.

> **Hinweis:** Es gibt eine iOS-15-Kopie in `/Users/janneshorst/Downloads/LumoGo-iOS15` (abgeleitet von diesem Stand,
> Siri/Live-Aktivität/Sperrbildschirm-Widgets nur ab iOS 16). Änderungen hier nicht automatisch dort.

## Rahmenbedingungen (wichtig)
- **Kostenloses Apple-Developer-Konto** → *keine* iCloud-Entitlements (Signing bricht). `CloudSync.swift` ist
  vorhanden, aber **ausgeschaltet** (kein Schalter in den Einstellungen, kein Entitlement). Nicht wieder einbauen,
  außer der Nutzer hat ein bezahltes Konto. Ersatz: Datensicherung als Datei (`BackupManager`).
- Kein CarPlay, kein PiP (siehe README).
- **Kein Git-Repo.** Sicherungen vor großen Umbauten manuell in den Scratchpad kopieren.
- Der Nutzer wählt Features aus Vorschlagslisten („nr 1 nr 3 …“) – nicht ungefragt Neues einbauen.

## Bauen / Prüfen
```
xcodebuild -project OsmNav.xcodeproj -scheme OsmNav -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error:|BUILD"
```
Neue Dateien in `OsmNav/`, `Shared/`, `LumoGoWidgets/`, `LumoGoShare/` werden automatisch mitgebaut (synchronisierte Ordner).
Nichts davon wurde bisher auf einem echten Gerät getestet – nur Simulator-Kompilierung.

## Übersetzungen
Katalog `OsmNav/Resources/Localizable.xcstrings` (de = Schlüssel, en = Übersetzung). `Tools/l10n.py` erwartet einen
**iphoneos**-Build; mit Simulator-Build stattdessen die `.stringsdata` unter
`~/Library/Developer/Xcode/DerivedData/OsmNav-*/Build/Intermediates.noindex/OsmNav.build/Debug-iphonesimulator/…`
auslesen und fehlende Schlüssel direkt per Skript in den Katalog schreiben (Format: `localizations.de/en.stringUnit`).
Interpolationen heißen `%@` / `%lld`. Siri-Sätze: `OsmNav/Resources/en.lproj/AppShortcuts.strings`
(max. **10** AppShortcuts pro App – alle 10 belegt: Home, Favorit, Tanken, Suche, Ankunft, Auto, Zum Auto, Markieren,
**Befehl** (`QuickCommandIntent`, läuft ohne App-Öffnen) und **Öffnen** (`OpenCommandIntent`)). **Neue Sprachbefehle NICHT als
eigenen AppShortcut anlegen**, sondern als weiteren Fall in `QuickCommand` bzw. `OpenCommand` (AppEnum-Parameter → Siri erzeugt je
Fall einen Satz, z. B. „LumoGo Stau umfahren“) + englischen Anzeigenamen im Katalog. „Navigation beenden“/„Wie geht es weiter“
sind dort aufgegangen (die alten Intents gibt es noch für die Kurzbefehle-App).
**Ändert sich ein langer Footer-Text, ändert sich sein Schlüssel** → neue Übersetzung nötig, alten Eintrag löschen.

## In dieser Arbeitsphase gebaut (alle kompilieren)
| Feature | Dateien / Stelle |
|---|---|
| Route meiden (Maut/Autobahn/Fähre) | `Routing/RouteAvoid.swift` (`ValhallaClient`, `RouteAvoidOptions`, `OsrmRoute.mergingLegs`), `RouteFetcher.swift`, Menü `AvoidMenu` in `RoutePanel.swift`, Einstellungen |
| Blitzer-Warnung | `HazardKind.speedCamera` (`Routing/Hazards.swift`), Overpass-Abfrage in `Routing/SpeedLimits.swift`; **Standard aus** (Rechtslage DE/CH) |
| Eigene Markierungen | `Model/MapMarker.swift`, `MarkerStore` (in `Stores/Stores.swift`), `Views/MarkersSheet.swift`, Pins über die Favoriten-Ebene (ID-Präfix `marker:`), Warnung via `markerHazards` im `AppModel` |
| Datensicherung (JSON) | `Stores/BackupManager.swift`, `BackupSettingsPage` in `SettingsView.swift` |
| Statistik (Zeitraum/Kennzahl) | `Views/TripStatsView.swift` (`TripStats.Period/Metric/Bucket`) |
| Siri-Intents | `App/Shortcuts.swift` (`StopNavigationIntent`, `NextInstructionIntent`, `AddMarkerIntent`; `ToggleVoiceIntent`, `SearchAlongRouteIntent` nur in Kurzbefehle) |
| Ausfahrts-Spurhinweis | `AppModel.updateExitHint`, `MotorwayInfo.exitHintSentence/exitIsOnLeft` |
| Tempo-Toleranz nach Straßenart | `AppSettings.tolerance(limit:motorway:)`, `AppModel.updateSpeed` |
| Pausen-Erinnerung | `AppModel.updateBreakReminder` (reine Fahrzeit, Stillstand >15 min setzt zurück) |
| Verkehrslage (Autobahn GmbH) | `Network/AutobahnTraffic.swift` (`AutobahnClient`, `AutobahnParser`, `TrafficMatcher`, `TrafficDetour`), `Views/TrafficSheet.swift` (Zeile im Routen-Panel + Liste), `AppModel` „MARK: Verkehrslage“, Kartenebenen `setTraffic/setTrafficPois` in `MapController`, Seite `TrafficSettingsPage` (Navigation → Verkehrslage, 10 Einzelschalter `traffic*` in `AppSettings`) |
| Stau-Umfahrung während der Fahrt | `AppModel.checkJamDetour` (nach jedem Laden der Verkehrslage; Valhalla-Sperrflächen auf dem Stau, Vergleich mit Restzeit + Verzögerung), `JamDetourBanner` (`MotorwayBar.swift`), `installRerouted` (gemeinsam mit `reroute`) |
| Zurück zum Start | `ReturnTripStore`/`ReturnTripStart` (`Routing/StopOptimizer.swift`), `AppModel.rememberTripStart/startReturnTrip`, `ReturnTripChip` (`SearchPanel.swift`) |
| Reihenfolge optimieren | `StopOptimizer` (OSRM `trip` mit `source=first&destination=last`, offline nächster Nachbar + 2-opt), Knopf in `WaypointsCard`; Umsortieren berechnet neu (`recalcAfterReorder`) |
| Neues Design (Beta) | `Views/NewDesign.swift` (`MoreMapMenu`, `CompactRoutePanel`, `CompactWaypointsCard`, `InfoChip`), Schalter `newDesign` (Einstellungen → Aussehen) |
| Jahreszeiten-Deko | `Map/SeasonalDecor.swift` (`Season`, `SeasonalEffectView` = CAEmitterLayer, auch in der iOS-12-Kopie), `SeasonalOverlay` in `ContentView`, Schalter `seasonalDecor` (Design & Farben) |
| 3D nach der Kreuzung | `AppModel.updateNavFlat` (flach nur ≈ 15 s vor dem Manöver, nach 60 m wieder 3D) |
| OpenStreetMap (Hinweise, Melden, Tempolimit korrigieren) | `Network/OsmApi.swift` (Rückruf-API, gleich in der iOS-12-Kopie: Notes, OAuth2-PKCE über `ASWebAuthenticationSession`, Schlüsselbund, `setMaxspeed` = Änderungssatz öffnen/Weg hochladen/schließen, `SpeedFixStore`), `Views/OsmViews.swift` (`OsmHubView`, `NoteSheet`, `NotePickCard`, `SpeedFixSheet`), `AppModel` „MARK: - OpenStreetMap“; Weg-ID kommt aus `SpeedLimitMap.Segment.wayId`. **Client-ID** gibt der Nutzer selbst ein (eigene OAuth-App auf openstreetmap.org, Weiterleitung `lumogo://osm-oauth`). Hinweise auf der Karte (`osmNotesOnMap`) sind **standardmäßig aus** (Nutzerwunsch) |
| Navi-Leiste zum Hochwischen (neues Design) | `NavDrawer`/`NavActionsPanel` in `NewDesign.swift`: **flach**, zwei seitlich wischbare Reihen (Melden, Aktionen), damit viel Karte frei bleibt (Nutzerwunsch) – keine weiteren Zeilen anfügen, neue Aktionen in die zweite Reihe. Offen rückt der Pfeil mit Straßennamen in die freie Karte: `bottomCover`/`sideMenuCover` in `ContentView` → `MapController.setCovered/puckY` |
| Neues Widget-Design (Beta) | Schalter `barWidgets` (Design & Farben, Standard aus): Musik und Wetter in der Navigation in der unteren Leiste statt als Karten oben. `BarMusicRow` (`MusicViews.swift`, nur solange ein Lied läuft/pausiert), `BarWeather` (`NavExtras.swift`), eingebaut in `NavBottomBar`; `widgetsInBar` in `ContentView`. Die höhere Leiste meldet `bottomCover` → `MapController.setCovered` |
| Sprachausgabe: eine Warteschlange | `Services/SpeechService.swift`: **ein** Synthesizer für Ansagen, Bausteine und Geschichten, das Nächste startet erst nach `didFinish`/`didCancel` (`next`, `ended`, Sicherheitsnetz `watch`/`enforceStop`). **Keinen zweiten Synthesizer** einbauen, sonst reden wieder beide gleichzeitig (Nutzermeldung) |
| Geschichten vorlesbar | `Network/GuideSpeech.swift` (nur für die Ausgabe: Jahreszahlen, „im 19. Jahrhundert“, „Friedrich II.“ als Wörter), eigene Stimme/Tempo `storyVoiceIdentifier` (leer = wie Navigation) und `storyRate`, Seite Sprachausgabe |
| Musik/Wetter in der Leiste ausblenden | Knöpfe rechts und im Hochwisch-Menü schalten `barMusicShown`/`barWeatherShown`; läuft nichts, öffnet Musik den großen Player (`MusicControl.toggleBarRow`) |
| Standort-Knopf | `AppModel.recenter`: ohne Navigation unter Zoom 15 wieder auf 16; `recenterZoom` hält das Ziel 2,5 s, `CameraFollow.offsetLat/Lon` gleitet zur Mitte, weil ein GPS-Punkt die Kamerafahrt abbricht |
| Parkuhr (Parkschein/Parkscheibe) | `Model/ParkingTimer.swift` (gleich in beiden Fassungen: Scheibe = nächste halbe Stunde, Losgehen = Fußweg + 5 min, ohne Fußweg 10 min vorher), `ParkedCar.expires/disc/reminder`, `ParkingStore.scheduleTimer` (zwei Mitteilungen), `AppModel.setParkingTimer/updateParkingTimer` (Losgehzeit rückt mit dem Standort mit, nur solange die App offen ist), `Views/ParkingTimerViews.swift` (Abschnitt in `ParkingSheet`, `ParkingTimerChip` unter der Suchleiste), Schalter `parkingTimerWalk`, `parkingTimerOnMap` |
| Suche: Nahes zuerst | `Network/SearchRanking.swift` (gleich in beiden Fassungen): „Mc donalds“ → „Mcdonalds“ (mit Leerzeichen liefern Photon/Nominatim Treffer in Indien, Portugal, USA), ohne nahen Treffer zweiter Versuch zusammengeschrieben, Filialen nach Entfernung, weit entfernte Läden/Straßen fallen weg, wenn es nahe gibt |
| Abbiege-Kamera ohne Flackern | `AppModel.updateNavFlat` (Hysterese: flach bis die Abbiegung durchfahren ist, nahe Folgeabbiegung bleibt flach, ≥ 3 s je Zustand) + `navTurnZoom`/`zoomShowing` (zoomt so weit heraus, dass die Abbiegung im Bild ist, beim Näherkommen heran; nur mit Auto-Zoom) |
| Route einpassen / Stil offline | `MapController.fit` rechnet Mitte + Zoom selbst (kein `cameraThatFitsShape` mehr, zoomte bei Offline-Routen weit heraus); Stil-Neuversuche ohne Obergrenze (≤ 20 s Abstand), sonst fehlten offline Pins/Route |
| Jahreszeiten 2.0 | `SeasonalDecor.swift` (`Season.mascot/snowy`, `SeasonalEffectView(compact:)`, `SeasonalMascotView` = Figur mit Bewegungssensor/CoreMotion), `Views/SeasonalViews.swift` (`SeasonalOverlay`, `SeasonalMascot`, `SnowDrift`, `SeasonalLogoDecoration`, `AboutView`), Schalter `seasonalParticles/seasonalNavMascot/seasonalLogo`; Banner der Einstellungen öffnet „Über LumoGo“ (Jannes Lars Horst = Design & Tests, Claude = Programmierung) |
| Offline-Pakete umbenennen | `OfflineMapsManager.rename` (Name im MapLibre-Kontext via `setContext`), Menü „Umbenennen“ in `PackRow` (`OfflineMapsView.swift`) **und** `PackCard` (`OfflineDownloaderView.swift`, neues Design) – Änderungen an der Paketliste immer in beiden Ansichten; gleich in der iOS-12-Kopie |
| Dynamic Island ausgebaut | `NavActivityAttributes.ContentState.progress/speedLimit/roundaboutExit` (optional), `AppModel.liveActivityState/liveActivityProgress`, `NavLiveActivityWidget` (Fortschrittsbalken, `IslandSpeedSign`, Ausfahrtsnummer), `NSSupportsLiveActivitiesFrequentUpdates`; Seite Navigation → Dynamic Island (`DynamicIslandSettingsPage`, Schalter `island*`) |
| Homescreen-Symbol der Jahreszeit | `SeasonalAppIcon` (`SeasonalDecor.swift`), Symbolsätze `AppIcon-Winter/Christmas/Easter/Spring/Summer/Autumn/Halloween` (erzeugt aus `AppIcon.png` mit Pillow, Skript nur im Scratchpad), Build-Einstellung `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`; Schalter `seasonalAppIcon`; Karten-Flocken eigener Schalter `seasonalMapParticles` (`seasonalParticles` = nur Banner/Über) |
| Haltestellen ausblenden | `MapAppearance.busStops/railStops` → `MapController.applyTransitStops` (Filter auf `poi_transit` **und** `poi_r1/r7/r20` – dort stehen die Haltestellen ebenfalls; Klassen `bus`, `railway`), Schalter `busStops` (Standard aus) und `railStops` (Standard an), Karte → Darstellung |
| Musik/Wetter unter der Suchleiste | `ContentView.topWidgets` (volle Breite, ohne Navigation unter `SearchPanel`, in der Navigation unter dem HUD) |
| Falschfahrer-Warnung | `Routing/WrongWay.swift` (`WrongWayDetector`: Treffer erst nach 4 Fixes/40 m und nur ohne passende Fahrbahn im Umkreis von 25 m; `OneWayClient` = Overpass), `AppModel.updateWrongWay`, `WrongWayBanner`, Schalter `wrongWayWarning` |
| Parken am Ziel | `Network/DestinationParking.swift`, `AppModel` „MARK: Parken am Ziel“ (≈ 1,5 km vorher, `walkTarget` → nach dem Parken zu Fuß, `walkingToDestination` ≠ Weg zum Auto), `ParkingOfferBanner`, Schalter `destinationParking` |
| Fahrzeugprofil | `Routing/VehicleRoute.swift`, `RouteFetcher.vehicleRoute` (OSRM kennt keine Maße: Route wird mit dem Valhalla-Verlauf verglichen und mit Zwischenpunkten nachgebessert, sonst `vehicleWarning` als Dialog), Lkw-Regeln erst über 3,5 t, Schalter `vehicleProfile` (Standard aus) |
| Regenradar | `Network/RainRadar.swift` (DWD-WMS, **ein** Bild je Ausschnitt `Area`: Umkreis `rainRadarRadius` 25–200 km, Standard 75, rund ausgeschnitten und mitwandernd, oder `rainRadarGermany`; Takt 30 s, geladen nur bei neuem 5-Minuten-Bild oder ≥ 10 % des Radius gefahren; Mitte auf 0,01° gerundet = Datenschutz; 10–40 s, bricht manchmal ab → IEND-Prüfung), `MapController.setRainRadar`, `RainRadarPill` mit Pflicht-Quellenangabe, Schalter `rainRadar` (Standard aus). RainViewer ist nur für private Nutzung erlaubt → nicht verwenden |
| Kontakte in der Suche | `Services/ContactSearch.swift`, `AppModel.selectContact` (nur die Adresse geht an die Suche, nie der Name), Schalter `contactSearch` (Standard aus, fragt nach Erlaubnis) |
| Listen | `PlaceListStore` (`Stores.swift`), Listen-Ansicht, `AppModel.loadPlaceList`, in der Datensicherung, Schalter `placeListsEnabled` |
| Tempo-Verlauf, Jahresrückblick | `Model/YearReview.swift` (`SpeedProfile`, `YearReview`), `TrackPoint.limit` (alte Fahrten haben keins), Fahrtenbuch fasst jetzt 1000 Fahrten, Schalter `tripSpeedChart`, `yearReview` |
| Straßenname ohne Navigation | unten zwischen den Knöpfen (`freeRoadName` in `ContentView`), **nicht** unter dem Pfeil in der Bildmitte (Nutzermeldung) |
| Querformat in der Navigation | Navi-Spalte links (`navColumnWidth`), Pfeil + Straßenname in der freien Karte rechts (`landscapeInset`, `puckX`, `roadNameWidth` in `ContentView`). Die Kartenränder hängen von der Kartenhöhe ab → `ResizingMapView` rechnet sie nach dem Drehen neu. **`onChange` nutzt vor iOS 17 den Block der alten Ansicht** → fertigen Wert beobachten, nicht `landscape`. `NavBottomBar`: bei wenig Breite „Beenden“ nur als ✕; Hochwisch-Menü (`NavActionsPanel`, Zustand `navDrawerOpen` in `ContentView`) öffnet im Querformat unten rechts, die Knöpfe weichen solange; `SpeedIndicator(sideBySide:)` |
| Lage der Manöver auf der Route | `RouteProgressTracker.starts`: Manöverpunkte werden auf der Linie gesucht. **Nie** die Schrittlängen von OSRM aufaddieren, sie sind ≈ 0,2 % länger als die Linie (Abbiegepfeil begann hinter der Ecke) |
| Verspätete Routen-Antworten | `AppModel.routeRequestNumber`: jede Anfrage zählt hoch, ältere Antworten werden verworfen (sonst Route zum alten Ziel). Gescheiterte Neuberechnung: 15 s Pause, keine erneute Ansage (`rerouteFailed`) |
| Spurassistent | `LaneStrip` (`NavHudView.swift`), Kästchen in der Kreuzungsansicht ab iOS 26 aus Liquid Glass (`glassSurface`). Daten nur von OSRM und nur, wo OSM `turn:lanes` kennt; Offline-Routen haben keine. `JunctionView.state` leert die Spuren 8 m nach dem Manöver, passend zu `displayedManeuver` |
| Nutzungsregeln der Dienste | Nominatim **nie** beim Tippen (`SearchFetcher.search(typing:)`), OpenFreeMap höchstens 4 parallele Downloads, **kein** Tankerkönig-Schlüssel im Code (auch kein Demo-Schlüssel, verboten auf GitHub), Lizenztexte in `App/Licenses.swift`. Offen: OpenFreeMap erlaubt je Offline-Download nur 3000 Kacheln/50 MB |
| Reiseführer (0.20.0) | `Services/TravelGuide.swift` (Auswahl, Takt, 30-min-Pause), `Network/GuideClient.swift` (Overpass: Orte mit `wikidata` + Flussverläufe, Standort auf 0,01° gerundet; Artikel aus Wikipedia, sonst über Wikidata), `Network/GuideText.swift` (Abschnittswahl Sage → Geschichte → Name, Satztrennung, Abkürzungen), `Views/GuideViews.swift`. Schon Erzähltes: `GuideHistory` (`Stores.swift`, in der Datensicherung). `SpeechService.tellStory`: Navi-Ansagen halten die Geschichte an, danach geht es mit dem unterbrochenen Satz weiter. Schalter `travelGuide` (Standard aus), Themen einzeln über `guideDisabled` |
| Grenz-Ansagen | `Model/Regions.swift` (`RegionLookup`, `BorderDetector`, `CountryRules`), Grenzen offline in `Resources/Regions.json` (OSM, ≈ 300 m genau, Koordinaten × 10 000 als Differenzen). Keine Landeswappen (Nutzung geschützt), nur Landesfarben. Schalter `border*` |
| Tank- und Pausenplaner | `Routing/TripPlanners.swift` (`FuelPlanner`, `BreakPlanner`), `Views/PlannerSheets.swift`, `AppModel.addStopsOnRoute` |
| Fortschritt, Kinder-Ansicht, Abzeichen, Poster | `Services/JourneyTracker.swift`, `Model/JourneyMath.swift`, `Model/Badges.swift` (`BadgeStore` in `Stores.swift`), `Views/JourneyViews.swift`; `Trip.regions/breaks/stories` (ältere Fahrten haben sie nicht). Einstellungen: `Views/LongTripSettings.swift` |
| Probefahrt (0.21.0) | `Routing/DemoDrive.swift` (Fahrer), `AppModel.startDemoDrive` … `finishDemoDrive`: speist berechnete Standorte ein, `demoDrive != nil` sperrt alles, was speichert oder meldet (Fahrtenbuch, Parkplatz, Abzeichen, Reiseführer, Melden). Echtes Losfahren beendet sie. Leiste `DemoDriveBar` (`Views/DriveExtras.swift`), Schalter `demoDrive`, `demoDriveVoice` |
| Rettungsgasse | `Routing/RescueLane.swift`, `AppModel` (nutzt Staumeldungen der Verkehrslage, lädt sie auch, wenn dort alles aus ist: `refreshTrafficIfDue`), nur in Ländern mit Pflicht, Schalter `rescueLane`, `rescueLaneVoice`, `rescueLaneSlow` |
| Unwetterwarnungen | `Network/WeatherWarnings.swift` (DWD-GeoServer, immer **alle** Warnungen laden = Datenschutz, Vergleich mit Route und Durchfahrtszeit auf dem Gerät), `AppModel.weatherOnRoute/weatherAhead`, Blatt `WeatherWarningsSheet`, Schalter `weatherWarning*` (jede Art einzeln, Mindeststufe) |
| Kennzeichen-Spiel | `Model/Plates.swift`, `Resources/Plates.json` (Kürzel aus Wikipedia, mit Wikidata abgeglichen), `PlateStore` (`Stores.swift`, in der Datensicherung), `Views/PlateGameView.swift`, Sammelalbum je Bundesland (0.21.1), eigene Stimme `plateVoiceIdentifier` (leer = Navi-Stimme; `say(voice:)`), Schalter `plateGame`, `plateForeign`, `plateVoice` |
| Fahrstil | `Model/DrivingStyle.swift` (aus GPS: Bremsen ab 3, Beschleunigen ab 2,5, Kurven ab 3,5 m/s²), `Trip.style` (ältere Fahrten haben keinen), `Views/DrivingStyleViews.swift`, Schalter `drivingStyle`, `drivingStyleMap`, `drivingStyleWeeks` |
| Spritkosten: Literpreis | `AppModel.updateFuelPrice`, `FuelPriceInfo` (`TankerkoenigClient.swift`): Preis der **nächsten** offenen Tankstelle (`fuelPriceNearest`) oder Durchschnitt; der eigene Preis gilt nur ohne Schlüssel (Nutzerwunsch). Offline zählt der zuletzt geladene |
| Rast- und Tanksymbole links | `RestStopSigns`/`BenchShape` (`NavExtras.swift`): Bank = Rastanlagen (nur Autobahn), Zapfsäule = nächste Tankstelle (nur übrige Straßen), Entfernung darunter, **kein** Hintergrund-Balken (Nutzerwunsch). `MotorwayInfo.fetchFuelStops`, `AppModel.nextFuelStop/loadFuelStops` (30-km-Stücke, höchstens 100 m neben der Route), Schalter `restAreaPanel` |
| Kartenknöpfe neben der Navi-Leiste | `ContentView.sideControls/rightButtons(height:)`: Ein `GeometryReader` füllt den freien Platz, die Knöpfe zählen selbst ab, wie viele passen (`SideButton.dropOrder`). Kein `ViewThatFits` mehr: Die Knöpfe ragten unter die Leiste, wenn oben eine Geschichte lief (Nutzermeldung) |
| Einstellungen als Menüs | `Views/SettingsView.swift`: Navigation, Karte, Design & Farben, Suche & Orte sind Hubs mit Unterseiten. **Nur „Sprachausgabe“ und „Tempolimit“ sind noch einseitig.** |

## Bekannte Eigenheiten / Fallstricke
- **OSRM-Demo-Server unterstützt kein `exclude=`** und liefert keine `classes`. „Meiden“ läuft deshalb über Valhalla
  (`valhalla1.openstreetmap.de`, nur Streckenverlauf) → Zwischenpunkte (≤ ~45, ≥ 3 km Abstand) → OSRM; danach
  werden die Zwischen-Etappen wieder zusammengeführt. Offline-Routing und GPX-Touren ignorieren „Meiden“.
- **Verkehrslage:** API `https://verkehr.autobahn.de/o/autobahn/<A7>/services/{warning,closure,roadworks,electric_charging_station,parking_lorry}`,
  ohne Schlüssel, nur deutsche Autobahnen. Webcams sind dort leer (nicht eingebaut). Autobahnen der Route kommen aus `OsrmStep.ref`.
  Meldungen haben einen Verlauf in Fahrtrichtung; Gegenfahrbahn liegt nur 11–20 m neben der Route (eigene 0–11 m, gemessen A8) →
  `TrafficMatcher` erkennt die Richtung über vorwärts laufende Projektionen, gesperrte Rampen zählen nur bei voller Überdeckung.
  „Sperrung umfahren“ = Valhalla `exclude_polygons` (kleine 24-m-Quadrate) + dichtere OSRM-Zwischenpunkte (700 m) um die Sperrung.
  Warnungen laufen als `HazardOnRoute` mit ID-Präfix `traffic-` (Anzeige ab 3 km, Ansage ≈ 1 min vorher).
- `System-Python 3.9` hat TLS-Probleme → für HTTP-Tests `curl` benutzen.
- Overpass-Hazard-Abfrage steckt in `SpeedLimitMap.load` (`includeHazards = hazardWarnings || speedCameraWarnings`).
- `HazardDetector.project(... maxOffset:)`: Blitzer/Markierungen 40 m, sonst 20 m, Schulen 80 m.
- Zsh: bei `grep --include=*.swift` Glob-Fehler → Muster quoten oder `grep -r` ohne `--include`.
- `Date().formatted(...)`/`String(localized:)` werden überall für Texte genutzt, die Sprachausgabe ebenfalls (`say(String(localized:…))`).

## Backups (Scratchpad, nur diese Session nützlich)
`/private/tmp/claude-501/-Users-janneshorst-Downloads-LumoGo-0-0-9-1/c009770b-a9ef-4c44-95ab-98dfcadeec5d/scratchpad/`
→ `SettingsView.swift.bak`, `.bak2` (vor den Menü-Umbauten).

## Offene Ideen (Nutzer hat noch nicht gewählt)
Zuletzt vorgeschlagen, noch nichts davon gebaut:
1. Zwischenstopps per Drag & Drop umsortieren + „Reihenfolge optimieren“
2. Geschwindigkeits-Chronik pro Fahrt (Tempo über Strecke, Überschreitungen rot)
3. Rückweg mit einem Tipp („Zurück zum Start“)
4. Ladesäulen-Planung für E-Autos (Reichweite/Akkustand)
5. Fahrstil-Auswertung (Wochenübersicht)
6. Abfahrtszeit-Vergleich (jetzt / +30 / +60 min, nur Wetter/Tageszeit, kein Live-Verkehr)
7. Pendler-Karte nach Tageszeit
8. Kalender-Abfahrtserinnerung („Jetzt losfahren“)
9. Mehrtages-Touren in Etappen
10. Markierungen per Langdruck an beliebigen Punkten
11. Listen/Sammlungen (z. B. „Urlaub 2026“) mit Route durch alle Punkte
12. Foto an Markierung (lokal)
13. Widget „Nächste Fahrt“, Teilen einer Fahrt als Bild, Jahresrückblick
14. Automatisch Tag/Nacht; Apple-Watch-Haptik (mit Gratis-Konto schwierig)
Empfohlen wurden zuletzt: Nr. 1, 3, 2.

## Nächste Schritte vor einem Release
- Auf echtem iPhone testen: Meiden (lange Route!), Blitzer/Markierungen-Warnung, Ausfahrts-Hinweis, Pausen-Erinnerung,
  Siri-Sätze, Datensicherung (Export → Import), neue Einstellungsmenüs (Optik/Navigation).
- `python3 Tools/l10n.py check` nach einem iphoneos-Build.
- „Sprachausgabe“ und „Tempolimit“ ggf. ebenfalls in Unterseiten teilen (Nutzer hatte „alle“ gesagt, wir haben beide bewusst ausgelassen).
