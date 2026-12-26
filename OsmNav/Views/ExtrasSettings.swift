import SwiftUI

// Einstellungen der Funktionen aus 0.21.0; jede Teilfunktion hat ihren eigenen Schalter.

struct DemoSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Probefahrt anbieten", symbol: "play.rectangle.fill", color: .purple, isOn: $settings.demoDrive)
                if settings.demoDrive {
                    SettingToggle("Ansagen in der Probefahrt", symbol: "speaker.wave.2.fill", color: .blue, isOn: $settings.demoDriveVoice)
                }
            } footer: {
                Text("Spielt eine berechnete Route im Stand ab, mit Pfeil, Spuren und Kamera wie bei der echten Fahrt. Du findest sie nach dem Berechnen im „Mehr“-Menü. Fahrtenbuch, Parkplatz und Abzeichen bleiben unberührt; fährst du wirklich los, endet sie.")
            }
        }
        .navigationTitle("Probefahrt")
    }
}

/** Abschnitte auf der Seite „Warnungen“. */
struct RescueLaneSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section {
            SettingToggle("Rettungsgasse", symbol: "cross.case.fill", color: .blue, isOn: $settings.rescueLane)
                .onChange(of: settings.rescueLane) { _ in model.trafficSettingsChanged() }
            if settings.rescueLane {
                SettingToggle("Rettungsgasse ansagen", symbol: "speaker.wave.2.fill", color: .blue, isOn: $settings.rescueLaneVoice)
                SettingToggle("Auch bei zähem Verkehr", symbol: "tortoise.fill", color: .orange, isOn: $settings.rescueLaneSlow)
            }
        } footer: {
            Text("Erinnert kurz vor einem gemeldeten Stau an die Rettungsgasse (deutsche Autobahnen). „Auch bei zähem Verkehr“: ohne Meldung, wenn du auf der Autobahn länger unter 20 km/h fährst, höchstens alle 20 Minuten. Nur in Ländern, in denen sie Pflicht ist, und nur Profil Auto.")
        }
    }
}

struct WeatherWarningSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel

    private var signature: [Int] {
        [settings.weatherWarnings ? 1 : 0, settings.weatherWarningLevel] + WeatherWarningKind.allCases.map { settings.weatherWarningEnabled($0) ? 1 : 0 }
    }

    var body: some View {
        Form {
            Section {
                SettingToggle("Unwetterwarnungen", symbol: "cloud.bolt.rain.fill", color: .indigo, isOn: $settings.weatherWarnings)
            } footer: {
                Text("Amtliche Warnungen des Deutschen Wetterdienstes für die Zeit, zu der du dort vorbeikommst (nur Deutschland, nur online). Geladen werden immer alle Warnungen (rund 0,5 MB, in der Navigation höchstens alle 30 Minuten); deine Route bleibt auf dem iPhone.")
            }
            if settings.weatherWarnings {
                Section {
                    SettingToggle("Unwetter ansagen", symbol: "speaker.wave.2.fill", color: .blue, isOn: $settings.weatherWarningsVoice)
                    SettingToggle("Hinweis in der Navigation", symbol: "exclamationmark.triangle.fill", color: .orange, isOn: $settings.weatherWarningsBanner)
                    SettingToggle("Unwetter vor dem Start zeigen", symbol: "list.bullet.rectangle", color: .teal, isOn: $settings.weatherWarningsPanel)
                } header: {
                    Text("Anzeige")
                }
                Section {
                    ForEach(WeatherWarningKind.allCases) { kind in
                        Toggle(isOn: Binding(get: { settings.weatherWarningEnabled(kind) }, set: { settings.setWeatherWarning(kind, $0) })) {
                            Label(kind.label, systemImage: kind.symbol)
                        }
                    }
                } header: {
                    Text("Arten")
                }
                Section {
                    Picker("Ab Stufe", selection: $settings.weatherWarningLevel) {
                        ForEach(1...4, id: \.self) { Text(verbatim: WeatherWarning.levelLabel($0)).tag($0) }
                    }
                } footer: {
                    Text("Gilt für Sturm, Gewitter und Regen. Glätte, Schnee und Nebel werden ab der niedrigsten Stufe gemeldet, weil sie beim Fahren immer zählen.")
                }
            }
        }
        .navigationTitle("Unwetter")
        .onChange(of: signature) { _ in model.weatherWarningSettingsChanged() }
    }
}

struct PlateGameSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section {
            SettingToggle("Kennzeichen-Spiel", symbol: "rectangle.and.text.magnifyingglass", color: .blue, isOn: $settings.plateGame)
            if settings.plateGame {
                SettingToggle("Ausländische Kennzeichen", symbol: "globe.europe.africa.fill", color: .green, isOn: $settings.plateForeign)
                SettingToggle("Kennzeichen vorlesen", symbol: "speaker.wave.2.fill", color: .orange, isOn: $settings.plateVoice)
                if settings.plateVoice {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "person.wave.2.fill", color: .pink)
                        PlateVoicePicker()
                    }
                }
                NavigationLink { PlateGameView() } label: { Text("Sammlung öffnen") }
            }
        } header: {
            Text("Spiele")
        } footer: {
            Text("Kürzel eintippen, sehen, woher das Auto kommt, und alle Bundesländer sammeln. Geht offline. Auch im Fahrtenbuch und während der Navigation im Aktionsfeld.")
        }
    }
}

struct DrivingStyleSettingsSection: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Section {
            SettingToggle("Fahrstil auswerten", symbol: "gauge.medium", color: .green, isOn: $settings.drivingStyle)
            if settings.drivingStyle {
                SettingToggle("Ereignisse auf der Karte", symbol: "mappin.and.ellipse", color: .red, isOn: $settings.drivingStyleMap)
                SettingToggle("Wochenübersicht", symbol: "chart.bar.fill", color: .blue, isOn: $settings.drivingStyleWeeks)
            }
        } header: {
            Text("Fahrstil")
        } footer: {
            Text("Zählt starkes Bremsen, starkes Beschleunigen und schnelle Kurven aus dem GPS (nur Navigation, Profil Auto) und zeigt sie in den Fahrtdetails. Während der Fahrt kommt keine Meldung. Alles bleibt auf dem iPhone.")
        }
    }
}
