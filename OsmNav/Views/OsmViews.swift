import SwiftUI

extension OsmNote: Identifiable {}

/** Anzeige eines OSM-Tempowerts („50“ → „50 km/h“, „none“ → „Unbegrenzt“). */
func osmSpeedLabel(_ value: String) -> String {
    if value.isEmpty { return L("Unbekannt") }
    if value == "none" { return L("Unbegrenzt") }
    return Int(value) != nil ? "\(value) km/h" : value
}

/** OpenStreetMap-Übersicht (aus „Mehr“ und den Einstellungen): melden, Hinweise, Tempolimits, Konto. */
struct OsmHubView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @State private var clientId = OsmServer.current.clientId
    @State private var devServer = OsmServer.current == .dev
    @State private var userName = OsmAccount.shared.userName()
    @State private var loggedIn = OsmAccount.shared.isLoggedIn()
    @State private var fixes = SpeedFixStore.list()
    @State private var busy = false

    private func reloadAccount() {
        clientId = OsmServer.current.clientId
        userName = OsmAccount.shared.userName()
        loggedIn = OsmAccount.shared.isLoggedIn()
    }

    var body: some View {
        Form {
            Section {
                if settings.osmReport {
                    Button { model.startNotePicking() } label: {
                        Label("Kartenfehler melden", systemImage: "exclamationmark.bubble.fill")
                    }
                }
                Toggle(isOn: $settings.osmReport) { Label("„Kartenfehler melden“ anbieten", systemImage: "text.bubble") }
                Toggle(isOn: $settings.osmNotesOnMap) { Label("Hinweise auf der Karte", systemImage: "mappin.and.ellipse") }
            } header: {
                Text("Hinweise")
            } footer: {
                Text("Meldungen gehen als öffentlicher Hinweis an die OpenStreetMap-Gemeinschaft (ohne Anmeldung anonym). Freiwillige prüfen sie und korrigieren die Karte. Hinweise anderer erscheinen ab Stadtteil-Zoom als Sprechblasen.")
            }

            Section {
                Toggle(isOn: $settings.osmSpeedFix) { Label("Tempolimit korrigieren", systemImage: "gauge.medium") }
                if fixes.isEmpty {
                    Text("Noch nichts gemerkt.").foregroundStyle(.secondary)
                } else {
                    ForEach(fixes) { fix in
                        Button { model.speedFixEditor = fix } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: fix.name.isEmpty ? L("Straße ohne Namen") : fix.name).foregroundStyle(.primary)
                                Text(verbatim: L("Angezeigt: %@ · %@", osmSpeedLabel(fix.shown), fix.date.formatted(date: .abbreviated, time: .shortened)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { SpeedFixStore.remove(id: fixes[index].id) }
                    }
                }
            } header: {
                Text("Tempolimits zum Prüfen")
            } footer: {
                Text("Stimmt während der Fahrt das Tempolimit-Schild nicht, tippe darauf: Die Stelle landet hier, und du korrigierst sie in Ruhe nach der Fahrt. Im Stand öffnet sich das Formular sofort.")
            }

            Section {
                HStack {
                    Label("Konto", systemImage: "person.crop.circle")
                    Spacer()
                    Text(verbatim: loggedIn ? (userName ?? L("Angemeldet")) : L("Nicht angemeldet")).foregroundStyle(.secondary)
                }
                if loggedIn {
                    Button("Abmelden", role: .destructive) { OsmAccount.shared.logout() }
                } else {
                    Button {
                        busy = true
                        OsmAccount.shared.login(from: nil) { result in
                            busy = false
                            if case .failure(let error) = result { model.alertMessage = error.localizedDescription }
                        }
                    } label: {
                        HStack {
                            Text("Mit OpenStreetMap anmelden")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(clientId.isEmpty || busy)
                }
                TextField("Client-ID", text: $clientId)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.footnote.monospaced())
                    .onChange(of: clientId) { OsmServer.current.clientId = $0 }
                Toggle("Testserver verwenden", isOn: $devServer)
                    .onChange(of: devServer) { on in
                        UserDefaults.standard.set(on, forKey: "osm_dev_server")
                        reloadAccount()
                        model.reloadOsmNotes()
                    }
            } header: {
                Text("OpenStreetMap-Konto")
            } footer: {
                Text("Nur für Tempolimit-Korrekturen und Kommentare nötig. Einmalig auf openstreetmap.org unter „Meine Einstellungen → OAuth 2-Anwendungen“ eine Anwendung registrieren: Name „LumoGo“, Weiterleitungs-URL „lumogo://osm-oauth“, „Vertrauliche Anwendung“ aus, Rechte „Benutzereinstellungen lesen“, „Karte bearbeiten“ und „Hinweise bearbeiten“. Die angezeigte Client-ID hier eintragen. Der Testserver braucht eine eigene Registrierung auf master.apis.dev.openstreetmap.org.")
            }
        }
        .navigationTitle("OpenStreetMap")
        .onReceive(NotificationCenter.default.publisher(for: OsmAccount.changed)) { _ in reloadAccount() }
        .onReceive(NotificationCenter.default.publisher(for: SpeedFixStore.changed)) { _ in fixes = SpeedFixStore.list() }
    }
}

/** Als Blatt (aus dem „Mehr“-Menü). */
struct OsmSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            OsmHubView()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}

/** Ein Hinweis mit Verlauf; angemeldet kann man kommentieren. */
struct NoteSheet: View {
    @State var note: OsmNote
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var comment = ""
    @State private var sending = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(note.comments.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "\(entry.user ?? L("Anonym")) · \(entry.date)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if !entry.text.isEmpty { Text(verbatim: entry.text) }
                    }
                    .padding(.vertical, 2)
                }
                if OsmAccount.shared.isLoggedIn() {
                    Section {
                        TextField("Kommentar", text: $comment, axis: .vertical)
                        Button {
                            sending = true
                            OsmApi.comment(noteId: note.id, text: comment) { result in
                                sending = false
                                switch result {
                                case .success(let updated):
                                    note = updated
                                    comment = ""
                                    model.noteUpdated(updated)
                                case .failure(let error):
                                    model.alertMessage = error.localizedDescription
                                }
                            }
                        } label: {
                            HStack {
                                Text("Kommentieren")
                                if sending { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                    }
                }
                if let url = note.webUrl() {
                    Section { Link(destination: url) { Label("Auf openstreetmap.org öffnen", systemImage: "safari") } }
                }
            }
            .navigationTitle(Text(verbatim: L("Hinweis #%lld", note.id)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/** Unten während „Kartenfehler melden“: Karte unter den Pin schieben, Text eingeben, senden. */
struct NotePickCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @State private var sending = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Karte verschieben, bis der Pin auf der Stelle sitzt.", systemImage: "hand.draw")
                .font(.footnote)
                .foregroundStyle(.secondary)
            TextField("Was stimmt hier nicht?", text: $text, axis: .vertical)
                .lineLimit(2...5)
                .focused($focused)
                .padding(10)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            Text(OsmAccount.shared.isLoggedIn() ? "Wird unter deinem OSM-Namen veröffentlicht." : "Wird anonym und öffentlich auf openstreetmap.org veröffentlicht.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Abbrechen") { model.notePicking = false }
                    .adaptiveButtonStyle(prominent: false)
                Button {
                    sending = true
                    model.sendNote(text: text) { ok in
                        sending = false
                        if ok { text = "" }
                    }
                } label: {
                    HStack {
                        if sending { ProgressView().tint(.white) }
                        Text("Melden")
                    }
                    .frame(maxWidth: .infinity)
                }
                .adaptiveButtonStyle(prominent: true)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 || sending)
            }
            .controlSize(.large)
        }
        .padding(16)
        .card()
        .onAppear { focused = true }
    }
}

/** Pin in der Bildmitte beim Melden. */
struct NotePickPin: View {
    var body: some View {
        Image(systemName: "mappin")
            .font(.system(size: 40, weight: .bold))
            .foregroundStyle(.red)
            .shadow(radius: 3)
            .offset(y: -20)
            .allowsHitTesting(false)
    }
}

/** Tempolimit eines Wegs korrigieren (nur im Stand). */
struct SpeedFixSheet: View {
    let fix: SpeedFixCandidate
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var bothDirections = true
    @State private var sending = false
    @State private var confirming = false
    @State private var loggedIn = OsmAccount.shared.isLoggedIn()
    @State private var loggingIn = false

    private let values = ["10", "20", "30", "40", "50", "60", "70", "80", "90", "100", "110", "120", "130", "none"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: fix.name.isEmpty ? L("Straße ohne Namen") : fix.name).font(.headline)
                    Text(verbatim: L("Angezeigt: %@", osmSpeedLabel(fix.shown))).foregroundStyle(.secondary)
                }
                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                        ForEach(values, id: \.self) { value in
                            Button { selected = value } label: {
                                VStack(spacing: 4) {
                                    if let limit = SpeedLimit.parse(value) {
                                        SpeedLimitSign(limit: limit, size: 50)
                                    }
                                }
                                .padding(4)
                                .background(selected == value ? Color.accentColor.opacity(0.25) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: osmSpeedLabel(value)))
                        }
                    }
                    .padding(.vertical, 6)
                    Toggle("Gilt in beiden Fahrtrichtungen", isOn: $bothDirections)
                } header: {
                    Text("Richtiges Tempolimit")
                } footer: {
                    Text("Nur ändern, was du selbst vor Ort gesehen hast (Schild). Die Änderung ist sofort öffentlich in OpenStreetMap sichtbar.")
                }
                Section {
                    if loggedIn {
                        Button {
                            confirming = true
                        } label: {
                            HStack {
                                Text("An OpenStreetMap senden")
                                if sending { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(selected == nil || selected == fix.shown || sending)
                    } else {
                        Button {
                            loggingIn = true
                            OsmAccount.shared.login(from: nil) { result in
                                loggingIn = false
                                loggedIn = OsmAccount.shared.isLoggedIn()
                                if case .failure(let error) = result { model.alertMessage = error.localizedDescription }
                            }
                        } label: {
                            HStack {
                                Text("Mit OpenStreetMap anmelden")
                                if loggingIn { Spacer(); ProgressView() }
                            }
                        }
                        Text("Die Anmeldung richtest du unter „Mehr → OpenStreetMap“ ein (Client-ID).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Aus der Liste entfernen", role: .destructive) {
                        SpeedFixStore.remove(id: fix.id)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Tempolimit korrigieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
            .confirmationDialog("Änderung an OpenStreetMap senden?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Senden") { send() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text(verbatim: L("Tempolimit „%@“ wird auf %@ gesetzt – öffentlich unter deinem OSM-Namen.",
                                 fix.name.isEmpty ? L("Straße ohne Namen") : fix.name, osmSpeedLabel(selected ?? "")))
            }
        }
    }

    private func send() {
        guard let value = selected else { return }
        sending = true
        let street = fix.name.isEmpty ? "#\(fix.wayId)" : fix.name
        OsmApi.setMaxspeed(wayId: fix.wayId, value: value, forwardOnly: bothDirections ? nil : fix.forward,
                           comment: "Tempolimit \(street): \(value) (vor Ort geprüft)") { result in
            sending = false
            switch result {
            case .success(let changeset):
                SpeedFixStore.remove(id: fix.id)
                model.showToast(L("Danke! Tempolimit geändert (Änderungssatz %lld).", changeset))
                dismiss()
            case .failure(let error):
                model.alertMessage = error.localizedDescription
            }
        }
    }
}
