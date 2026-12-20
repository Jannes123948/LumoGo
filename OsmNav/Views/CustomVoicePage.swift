import SwiftUI
import AVFoundation

/**
 * „Eigene Stimme“: Bausteine der Ansagen selbst einsprechen. Alles bleibt im App-Ordner (nicht in Fotos,
 * Dateien oder Diktier-Apps). Fehlt ein Baustein, spricht für diese Ansage die normale Stimme.
 */
struct CustomVoicePage: View {
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var state = CustomVoiceState()

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.customVoice) {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "mic.fill", color: .red)
                        Text("Eigene Stimme verwenden")
                    }
                }
            } header: {
                Text("Eigene Stimme")
            } footer: {
                Text(L("%lld von %lld Bausteinen aufgenommen. Eine Ansage wird nur mit deiner Stimme gesprochen, wenn alle Bausteine dafür vorhanden sind (z. B. „In 500 Metern“ + „links abbiegen“); sonst spricht die normale Stimme. Straßennamen sagt immer die normale Stimme — deshalb nur kurze Ansagen. Die Aufnahmen liegen nur in der App.",
                       state.recordedCount, CustomVoiceStore.allClips.count))
            }
            ForEach(CustomVoiceStore.groups, id: \.title) { group in
                Section {
                    ForEach(group.clips, id: \.key) { clip in
                        Button { state.selected = clip } label: {
                            HStack {
                                Text(clip.prompt).foregroundStyle(.primary)
                                Spacer()
                                if state.exists(clip.key) {
                                    Image(systemName: "checkmark").foregroundStyle(.green)
                                } else {
                                    Text("fehlt").foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text(group.title)
                }
            }
            Section {
                Button(role: .destructive) { state.confirmDeleteAll = true } label: {
                    Label("Alle Aufnahmen löschen", systemImage: "trash.fill")
                }
            }
        }
        .navigationTitle("Eigene Stimme")
        .onDisappear { state.cancelRecording() }
        .confirmationDialog(state.selected.map { "„\($0.prompt)“" } ?? "",
                            isPresented: Binding(get: { state.selected != nil && !state.recording }, set: { if !$0 { state.selected = nil } }),
                            titleVisibility: .visible) {
            if let clip = state.selected {
                Button(state.exists(clip.key) ? "Neu aufnehmen" : "Aufnehmen") { state.record(clip) }
                if state.exists(clip.key) {
                    Button("Anhören") { state.play(clip, volume: settings.speechVolume) }
                    Button("Löschen", role: .destructive) { state.delete(clip) }
                }
                Button("Abbrechen", role: .cancel) { state.selected = nil }
            }
        } message: {
            Text("Tippe auf „Aufnehmen“ und sprich den Satz ruhig und deutlich. Stille am Anfang und Ende wird abgeschnitten.")
        }
        .alert("Aufnahme läuft …", isPresented: $state.recording) {
            Button("Fertig") { state.finish() }
            Button("Abbrechen", role: .cancel) { state.cancelRecording() }
        } message: {
            Text(L("Sprich jetzt: „%@“", state.selected?.prompt ?? ""))
        }
        .alert(state.info?.title ?? "", isPresented: Binding(get: { state.info != nil }, set: { if !$0 { state.info = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(state.info?.message ?? "")
        }
        .alert("Alle Aufnahmen löschen?", isPresented: $state.confirmDeleteAll) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) {
                state.deleteAll()
                settings.customVoice = false
            }
        } message: {
            Text("Deine eingesprochenen Bausteine werden vom Gerät gelöscht.")
        }
    }
}

@MainActor
private final class CustomVoiceState: ObservableObject {
    @Published var selected: CustomVoiceClip?
    @Published var recording = false
    @Published var confirmDeleteAll = false
    @Published var info: (title: String, message: String)?
    /** Zählt bei jeder Änderung hoch (Häkchen neu zeichnen). */
    @Published private var revision = 0
    private let recorder = ClipRecorder()
    private var preview: AVAudioPlayer?

    var recordedCount: Int { _ = revision; return CustomVoiceStore.recordedCount }

    func exists(_ key: String) -> Bool {
        _ = revision
        return CustomVoiceStore.exists(key)
    }

    func record(_ clip: CustomVoiceClip) {
        selected = clip
        recorder.start(key: clip.key) { [weak self] ok in
            guard let self else { return }
            if ok {
                self.recording = true
            } else {
                self.selected = nil
                self.info = (L("Aufnahme nicht möglich"), L("Erlaube LumoGo in den iPhone-Einstellungen den Zugriff auf das Mikrofon."))
            }
        }
    }

    func finish() {
        recording = false
        if !recorder.finish() {
            info = (L("Nichts aufgenommen"), L("Es war nichts zu hören. Bitte noch einmal, etwas lauter."))
        }
        selected = nil
        revision += 1
    }

    func cancelRecording() {
        if recorder.isRecording { recorder.cancel() }
        recording = false
        selected = nil
    }

    func play(_ clip: CustomVoiceClip, volume: Float) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        preview = try? AVAudioPlayer(contentsOf: CustomVoiceStore.url(clip.key))
        preview?.volume = volume
        preview?.play()
        selected = nil
    }

    func delete(_ clip: CustomVoiceClip) {
        CustomVoiceStore.delete(clip.key)
        selected = nil
        revision += 1
    }

    func deleteAll() {
        CustomVoiceStore.deleteAll()
        revision += 1
    }
}
