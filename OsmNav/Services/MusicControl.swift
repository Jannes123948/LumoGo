import MediaPlayer
import UIKit

/** Was das Musik-Blatt zeigt. */
struct MusicNowPlaying {
    let id: MPMediaEntityPersistentID
    let title: String
    let artist: String
    let artwork: UIImage?
    let duration: Double
    let isPlaying: Bool
    /** „Als Nächstes“ — nur bekannt, wenn LumoGo die Wiedergabeliste selbst gestartet hat. */
    let next: String?
}

/**
 * Steuert die Musik-App von Apple (Apple Music und Lieder auf dem iPhone) über `systemMusicPlayer` —
 * andere Musik-Apps (Spotify …) lassen sich unter iOS von fremden Apps aus nicht steuern. Die Musik
 * läuft in der Musik-App weiter, auch bei gesperrtem iPhone; das Player-Feld auf dem Sperrbildschirm
 * gehört dann der Musik, die Navigation kommt als Mitteilung.
 *
 * „Als Nächstes“: iOS verrät die Warteschlange der Musik-App nicht. Startet LumoGo ein Album oder eine
 * Playlist selbst, ist die Reihenfolge bekannt (Zufall mischt LumoGo vorher selbst, die Musik-App spielt
 * dann der Reihe nach); passt das laufende Lied nicht mehr dazu, wird „Als Nächstes“ ausgeblendet.
 */
final class MusicControl: NSObject, ObservableObject {
    static let shared = MusicControl()

    private let player = MPMusicPlayerController.systemMusicPlayer
    /** Von LumoGo gestartete Wiedergabeliste in Abspielreihenfolge. */
    private var queue: [MPMediaItem] = []
    private var observing = false
    private var artworkCache: (id: MPMediaEntityPersistentID, image: UIImage?)?
    /** Zählt bei jeder Änderung (Lied, Play/Pause) hoch — damit sich die Oberfläche neu zeichnet. */
    @Published private(set) var revision = 0

    // MARK: Zugriff

    var accessStatus: MPMediaLibraryAuthorizationStatus { MPMediaLibrary.authorizationStatus() }

    /** Fragt beim ersten Mal nach dem Zugriff auf die Mediathek (Titel, Cover, Playlists). */
    func requestAccess(_ done: @escaping (Bool) -> Void) {
        switch MPMediaLibrary.authorizationStatus() {
        case .authorized:
            startObserving()
            done(true)
        case .notDetermined:
            MPMediaLibrary.requestAuthorization { status in
                DispatchQueue.main.async {
                    if status == .authorized { self.startObserving() }
                    self.revision += 1
                    done(status == .authorized)
                }
            }
        default:
            done(false)
        }
    }

    func startObserving() {
        guard !observing else { return }
        observing = true
        player.beginGeneratingPlaybackNotifications()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(changed), name: .MPMusicPlayerControllerNowPlayingItemDidChange, object: player)
        center.addObserver(self, selector: #selector(changed), name: .MPMusicPlayerControllerPlaybackStateDidChange, object: player)
    }

    @objc private func changed() {
        DispatchQueue.main.async { self.revision += 1 }
    }

    // MARK: Zustand

    /** Musik-Knopf im Neuen Widget-Design: Zeile in der Leiste aus-/einblenden. true = es läuft nichts, großen Player öffnen. */
    func toggleBarRow(_ settings: AppSettings) -> Bool {
        let playing = nowPlaying != nil
        settings.barMusicShown = !(settings.barMusicShown && playing)
        return !playing
    }

    var nowPlaying: MusicNowPlaying? {
        guard accessStatus == .authorized, let item = player.nowPlayingItem else { return nil }
        let id = item.persistentID
        let artwork: UIImage?
        if let cached = artworkCache, cached.id == id {
            artwork = cached.image
        } else {
            artwork = item.artwork?.image(at: CGSize(width: 300, height: 300))
            artworkCache = (id, artwork)
        }
        let artist = [item.artist, item.albumTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " – ")
        return MusicNowPlaying(id: id, title: item.title ?? L("Unbekannter Titel"), artist: artist, artwork: artwork,
                               duration: item.playbackDuration, isPlaying: player.playbackState == .playing,
                               next: nextTitle(after: item))
    }

    /** Gespielte Zeit des aktuellen Lieds in Sekunden. */
    var currentTime: Double {
        let time = player.currentPlaybackTime
        return time.isFinite && time >= 0 ? time : 0
    }

    private func nextTitle(after item: MPMediaItem) -> String? {
        guard !queue.isEmpty else { return nil }
        let index = player.indexOfNowPlayingItem
        guard index != NSNotFound, index < queue.count, queue[index].persistentID == item.persistentID else { return nil }
        guard index + 1 < queue.count else { return L("Ende der Liste") }
        let next = queue[index + 1]
        return [next.title, next.artist].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " – ")
    }

    // MARK: Steuern

    func togglePlay() {
        if player.playbackState == .playing { player.pause() } else { player.play() }
        changed()
    }

    func next() {
        player.skipToNextItem()
        changed()
    }

    /** Wie in der Musik-App: nach den ersten Sekunden erst zum Liedanfang, sonst ein Lied zurück. */
    func previous() {
        if currentTime > 3 { player.skipToBeginning() } else { player.skipToPreviousItem() }
        changed()
    }

    /** [seconds] vor (positiv) oder zurück (negativ) spulen. */
    func skip(_ seconds: Double) {
        guard let item = player.nowPlayingItem else { return }
        let end = max(item.playbackDuration - 1, 0)
        player.currentPlaybackTime = min(max(currentTime + seconds, 0), end)
        changed()
    }

    /** Album/Playlist aus LumoGo starten — dann ist „Als Nächstes“ bekannt. */
    func play(_ items: [MPMediaItem], shuffled: Bool) {
        let list = shuffled ? items.shuffled() : items
        guard !list.isEmpty else { return }
        startObserving()
        queue = list
        player.shuffleMode = .off
        player.setQueue(with: MPMediaItemCollection(items: list))
        player.play()
        changed()
    }

    static func playlists() -> [MPMediaItemCollection] {
        (MPMediaQuery.playlists().collections ?? []).filter { !$0.items.isEmpty }
    }

    static func albums() -> [MPMediaItemCollection] {
        (MPMediaQuery.albums().collections ?? []).filter { !$0.items.isEmpty }
    }
}
