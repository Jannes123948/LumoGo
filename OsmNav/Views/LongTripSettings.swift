import SwiftUI

/** Einstellungen des Reiseführers: Themen, Häufigkeit, Länge, Gedächtnis. */
struct GuideSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                SettingToggle("Reiseführer", symbol: "headphones", color: .orange, isOn: $settings.travelGuide)
                if settings.travelGuide {
                    Picker(selection: $settings.guideFrequency) {
                        ForEach(GuideFrequency.allCases) { Text(verbatim: $0.label).tag($0) }
                    } label: { SettingsRow(title: "Wie oft", symbol: "timer", color: .blue) }
                    Picker(selection: $settings.guideLength) {
                        ForEach(GuideLength.allCases) { Text(verbatim: $0.label).tag($0) }
                    } label: { SettingsRow(title: "Länge", symbol: "text.alignleft", color: .indigo) }
                    SettingToggle("Auch ohne Navigation", symbol: "location.fill", color: .green, isOn: $settings.guideFreeDrive)
                }
            } footer: {
                Text("Erzählt unterwegs Geschichten zu Orten, an denen du vorbeifährst. Navi-Ansagen gehen vor, danach geht die Geschichte weiter. Selten: frühestens alle 12 Minuten, normal: alle 4 Minuten, oft: gleich die nächste. Braucht Internet und eingeschaltete Ansagen. Die Lage der Orte fragt LumoGo mit deinem auf etwa 1 km gerundeten Standort bei OpenStreetMap (Overpass) ab, die Texte kommen von Wikipedia.")
            }
            if settings.travelGuide {
                Section("Themen") {
                    ForEach(GuideCategory.allCases) { category in
                        Toggle(isOn: Binding(get: { settings.guideEnabled(category) }, set: { settings.setGuide(category, $0) })) {
                            HStack(spacing: 12) {
                                SettingsIcon(symbol: category.symbol, color: Color(hex: category.colorHex))
                                Text(verbatim: category.label)
                            }
                        }
                    }
                }
                Section {
                    SettingToggle("Schon Gehörtes weglassen", symbol: "checkmark.circle.fill", color: .teal, isOn: $settings.guideSkipHeard)
                    NavigationLink { HeardStoriesView() } label: { SettingsRow(title: "Schon gehört", symbol: "list.bullet", color: .gray) }
                } footer: {
                    Text("LumoGo merkt sich auf diesem iPhone, wozu es schon etwas erzählt hat. Kommst du wieder vorbei, bleibt es still. Ein Fluss zählt überall als derselbe.")
                }
            }
            Section {} footer: {
                Text("Texte: Wikipedia (CC BY-SA 4.0), gekürzt und für die Stimme angepasst · Artikelzuordnung: Wikidata (CC0) · Orte: © OpenStreetMap-Mitwirkende")
            }
        }
        .navigationTitle("Reiseführer")
        .onChange(of: settings.travelGuide) { _ in model.guide.settingsChanged() }
    }
}

/** Grenz-Ansagen, Planer, Fortschritt und Andenken — jede Funktion mit eigenem Schalter. */
struct LongTripSettingsPage: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                SettingToggle("Neues Land", symbol: "flag.fill", color: .red, isOn: $settings.borderCountries)
                SettingToggle("Neues Bundesland", symbol: "map.fill", color: .green, isOn: $settings.borderStates)
                SettingToggle("Verkehrsregeln im Ausland", symbol: "list.bullet.rectangle", color: .blue, isOn: $settings.borderRules)
                SettingToggle("Grenzen ansagen", symbol: "speaker.wave.2.fill", color: .orange, isOn: $settings.borderVoice)
            } header: {
                Text("Grenzen")
            } footer: {
                Text("Begrüßt dich an der Grenze, auch ohne Navigation und offline. Bei neuen Ländern kommen Tempolimits, Maut und Besonderheiten für Pkw dazu (Stand 2026, ohne Gewähr).")
            }
            Section {
                SettingToggle("Tankplaner", symbol: "fuelpump.fill", color: .blue, isOn: $settings.fuelPlanner)
                SettingToggle("Pausenplaner", symbol: "cup.and.saucer.fill", color: .brown, isOn: $settings.breakPlanner)
            } header: {
                Text("Planer")
            } footer: {
                Text("Beide stehen nach dem Berechnen einer Route im „Mehr“-Menü und während der Navigation in der Navi-Leiste.")
            }
            Section {
                SettingToggle("Meilensteine ansagen", symbol: "flag.checkered", color: .purple, isOn: $settings.journeyMilestones)
                SettingToggle("Kinder-Ansicht", symbol: "face.smiling", color: .yellow, isOn: $settings.kidsView)
            } header: {
                Text("Reise-Fortschritt")
            } footer: {
                Text("Meilensteine: „Halbzeit!“ und „Noch 100, 50, 10 Kilometer“ auf Fahrten ab 100 km. Kinder-Ansicht: eine Figur wandert zum Ziel und beantwortet „Wann sind wir da?“.")
            }
            Section {
                SettingToggle("Reise-Abzeichen", symbol: "rosette", color: .orange, isOn: $settings.badges)
                SettingToggle("Reise-Poster", symbol: "photo.artframe", color: .pink, isOn: $settings.tripPoster)
            } header: {
                Text("Andenken")
            } footer: {
                Text("Abzeichen und Poster findest du im Fahrtenbuch, das Poster nach Fahrten ab 20 km auch gleich bei der Ankunft.")
            }
            PlateGameSettingsSection()
        }
        .navigationTitle("Lange Fahrt")
    }
}
