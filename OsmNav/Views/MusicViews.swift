import SwiftUI
import MediaPlayer

/** Wählbare Sprünge beim Vor-/Zurückspulen (Sekunden). */
enum MusicSkip {
    static let options = [5, 10, 15, 30, 60]
}

/** Cover oder rotes Notensymbol als Platzhalter. */
private struct MusicCover: View {
    let image: UIImage?
    let size: CGFloat
    let corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Color(red: 0.98, green: 0.24, blue: 0.35))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/**
 * Mini-Player (runde Leiste unter der Navigationsleiste): Cover, Titel, Spulen, Play/Pause, nächstes Lied.
 * Der Musik-Knopf blendet ihn ein/aus; Tippen auf Cover/Titel öffnet den großen Player. Das Zahnrad öffnet
 * ein Dropdown mit den Sekunden fürs Spulen und „Großer Player“. So bleibt die Route sichtbar.
 */
struct MiniPlayer: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var music = MusicControl.shared
    let onOpen: () -> Void

    var body: some View {
        let _ = music.revision
        let now = music.nowPlaying
        let skip = settings.musicSkipSeconds
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    MusicCover(image: now?.artwork, size: 38, corner: 19)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(now?.title ?? (music.accessStatus == .authorized ? L("Keine Musik") : L("Zugriff auf Musik erlauben")))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(now?.artist ?? L("Tippen für Alben und Playlists"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Group {
                control("gobackward", size: 17) { music.skip(-Double(skip)) }
                    .accessibilityLabel(L("%lld Sekunden zurück", skip))
                control(now?.isPlaying == true ? "pause.fill" : "play.fill", size: 22) { music.togglePlay() }
                    .accessibilityLabel(now?.isPlaying == true ? "Pause" : "Abspielen")
                control("goforward", size: 17) { music.skip(Double(skip)) }
                    .accessibilityLabel(L("%lld Sekunden vor", skip))
                control("forward.end.fill", size: 17) { music.next() }
                    .accessibilityLabel("Nächstes Lied")
            }
            .disabled(now == nil)
            Menu {
                Section("Spulen um") {
                    ForEach(MusicSkip.options, id: \.self) { seconds in
                        Button {
                            settings.musicSkipSeconds = seconds
                        } label: {
                            if settings.musicSkipSeconds == seconds {
                                Label(L("%lld Sekunden", seconds), systemImage: "checkmark")
                            } else {
                                Text(L("%lld Sekunden", seconds))
                            }
                        }
                    }
                }
                Button(action: onOpen) { Label("Großer Player", systemImage: "music.note.list") }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 44)
            }
            .accessibilityLabel("Musik-Einstellungen")
        }
        .padding(.leading, 7)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        // Volle Breite wie Suchleiste und Navi-Leiste (vorher auf 380 pt begrenzt).
        .frame(maxWidth: .infinity)
        .glassSurface(Capsule(), fallback: Color(.secondarySystemBackground), shadowRadius: 6)
        .onAppear { music.requestAccess { _ in } }
    }

    private func control(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 36, height: 44)
        }
        .tint(.accentColor)
    }
}

/**
 * Musikzeile in der Navi-Leiste (Neues Widget-Design): Cover, Titel, Zurück, Play/Pause, Weiter und ein feiner
 * Fortschritt. Nur sichtbar, solange ein Lied läuft oder pausiert ist; Tippen auf den Titel öffnet den großen Player.
 */
struct BarMusicRow: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var music = MusicControl.shared
    let onOpen: () -> Void

    var body: some View {
        let _ = music.revision
        let now = music.nowPlaying
        // Der Stapel bleibt auch leer im Bild: `onAppear` muss die Musik-App beobachten, bevor etwas läuft.
        VStack(spacing: 8) {
            if let now {
                HStack(spacing: 0) {
                    Button(action: onOpen) {
                        HStack(spacing: 10) {
                            MusicCover(image: now.artwork, size: 38, corner: 9)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(verbatim: now.title).font(.subheadline.weight(.bold))
                                if !now.artist.isEmpty { Text(verbatim: now.artist).font(.caption).opacity(0.85) }
                            }
                            .lineLimit(1)
                            Spacer(minLength: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    control("backward.end.fill", size: 16) { music.previous() }
                        .accessibilityLabel("Voriges Lied")
                    control(now.isPlaying ? "pause.fill" : "play.fill", size: 18, filled: true) { music.togglePlay() }
                        .accessibilityLabel(now.isPlaying ? "Pause" : "Abspielen")
                    control("forward.end.fill", size: 16) { music.next() }
                        .accessibilityLabel("Nächstes Lied")
                }
                BarMusicProgress(duration: now.duration, color: settings.hudText)
                    .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(settings.hudText)
        // Nicht mitten in der Fahrt nach dem Zugriff fragen (das macht der Schalter bzw. der große Player).
        .onAppear { if music.accessStatus == .authorized { music.startObserving() } }
    }

    private func control(_ symbol: String, size: CGFloat, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 42, height: 42)
                .background(settings.hudText.opacity(filled ? 0.18 : 0), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/** Feiner Strich: wie weit das Lied ist (eigene Ansicht, damit sich jede Sekunde nur der Strich neu zeichnet). */
private struct BarMusicProgress: View {
    let duration: Double
    let color: Color
    @State private var elapsed = 0.0
    private static let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.25))
                Capsule().fill(color).frame(width: geo.size.width * (duration > 0 ? min(elapsed / duration, 1) : 0))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
        .onAppear { elapsed = MusicControl.shared.currentTime }
        .onReceive(Self.tick) { _ in elapsed = MusicControl.shared.currentTime }
    }
}

/**
 * Großer Player: Cover, Titel, Fortschritt, Lied zurück/vor, Spulen um die eingestellten Sekunden,
 * Play/Pause, „Als Nächstes“; Album oder Playlist aus LumoGo starten. Steuert die Musik-App von Apple.
 */
struct MusicSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var music = MusicControl.shared

    var body: some View {
        let _ = music.revision
        NavigationStack {
            Form {
                switch music.accessStatus {
                case .authorized:
                    Section { MusicNowPlayingView() }
                    Section {
                        NavigationLink { MusicCollectionsList(albums: false) } label: {
                            SettingsRow(title: "Playlists", symbol: "music.note.list", color: .pink)
                        }
                        NavigationLink { MusicCollectionsList(albums: true) } label: {
                            SettingsRow(title: "Alben", symbol: "rectangle.stack.fill", color: .red)
                        }
                        Toggle(isOn: $settings.musicShuffle) {
                            SettingsRow(title: "Zufällige Reihenfolge", symbol: "shuffle", color: .orange)
                        }
                    } header: {
                        Text("Album oder Playlist abspielen")
                    } footer: {
                        Text("Von hier gestartet, zeigt LumoGo auch das nächste Lied. Gespielt wird in der Musik-App, auch bei gesperrtem iPhone.")
                    }
                case .notDetermined:
                    Section {
                        Button { music.requestAccess { _ in } } label: {
                            SettingsRow(title: "Zugriff auf Musik erlauben", symbol: "music.note", color: .pink)
                        }
                    } footer: {
                        Text("LumoGo steuert die Musik-App von Apple (Apple Music und Lieder auf dem iPhone). Dafür braucht es Zugriff auf deine Mediathek.")
                    }
                default:
                    Section {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        } label: {
                            SettingsRow(title: "iPhone-Einstellungen öffnen", symbol: "gearshape.fill", color: .gray)
                        }
                    } footer: {
                        Text("Der Zugriff auf Musik ist aus. In den iPhone-Einstellungen unter LumoGo → „Medien & Apple Music“ erlauben.")
                    }
                }
            }
            .navigationTitle("Musik")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .onAppear { music.requestAccess { _ in } }
    }
}

/** Kopf des großen Players: Cover, Titel, Fortschritt, Knöpfe, „Als Nächstes“. */
private struct MusicNowPlayingView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var music = MusicControl.shared
    @State private var elapsed = 0.0
    private static let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? max(seconds, 0) : 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var body: some View {
        let _ = music.revision
        let now = music.nowPlaying
        let skip = settings.musicSkipSeconds
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                MusicCover(image: now?.artwork, size: 84, corner: 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(now?.title ?? L("Keine Musik")).font(.headline).lineLimit(1)
                    Text(now?.artist ?? L("Lied in der Musik-App starten oder unten ein Album wählen"))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    if let now, now.duration > 0 {
                        ProgressView(value: min(elapsed / now.duration, 1))
                            .padding(.top, 6)
                        HStack {
                            Text(Self.clock(elapsed))
                            Spacer()
                            Text("−" + Self.clock(max(now.duration - elapsed, 0)))
                        }
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                button("backward.end.fill", size: 22) { music.previous() }.accessibilityLabel("Voriges Lied")
                button("gobackward", size: 22, label: " −\(skip)") { music.skip(-Double(skip)); elapsed = music.currentTime }
                    .accessibilityLabel(L("%lld Sekunden zurück", skip))
                button(now?.isPlaying == true ? "pause.fill" : "play.fill", size: 34) { music.togglePlay() }
                    .accessibilityLabel(now?.isPlaying == true ? "Pause" : "Abspielen")
                button("goforward", size: 22, label: " +\(skip)") { music.skip(Double(skip)); elapsed = music.currentTime }
                    .accessibilityLabel(L("%lld Sekunden vor", skip))
                button("forward.end.fill", size: 22) { music.next() }.accessibilityLabel("Nächstes Lied")
            }
            .disabled(now == nil)
            if settings.musicShowNext, let next = now?.next {
                Text(L("Als Nächstes: %@", next))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 6)
        .onAppear { elapsed = music.currentTime }
        .onReceive(Self.tick) { _ in elapsed = music.currentTime }
    }

    private func button(_ symbol: String, size: CGFloat, label: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                if let label { Text(verbatim: label).font(.system(size: 12, weight: .bold)) }
            }
            .frame(maxWidth: .infinity, minHeight: 54)
        }
        .buttonStyle(.borderless)
    }
}

/** Liste der Playlists bzw. Alben; Antippen spielt sie in der Musik-App ab. */
private struct MusicCollectionsList: View {
    let albums: Bool
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var collections: [MPMediaItemCollection] = []

    var body: some View {
        List {
            if collections.isEmpty {
                Text(albums ? "Keine Alben in der Mediathek." : "Keine Playlists in der Mediathek.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(collections.enumerated()), id: \.offset) { _, collection in
                Button {
                    MusicControl.shared.play(collection.items, shuffled: settings.musicShuffle)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name(collection)).foregroundStyle(.primary)
                        Text(detail(collection)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(albums ? "Alben" : "Playlists")
        .onAppear { collections = albums ? MusicControl.albums() : MusicControl.playlists() }
    }

    private func name(_ collection: MPMediaItemCollection) -> String {
        if albums { return collection.representativeItem?.albumTitle ?? L("Unbekanntes Album") }
        return (collection as? MPMediaPlaylist)?.name ?? L("Playlist")
    }

    private func detail(_ collection: MPMediaItemCollection) -> String {
        let count = L("%lld Lieder", collection.count)
        guard albums else { return count }
        let item = collection.representativeItem
        return [item?.albumArtist ?? item?.artist, count].compactMap { $0 }.joined(separator: " · ")
    }
}
