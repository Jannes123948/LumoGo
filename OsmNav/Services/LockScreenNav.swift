import UIKit
import SwiftUI
import AVFoundation
import MediaPlayer
import UserNotifications

/** Wie die Navigation zusätzlich zur Live-Aktivität auf dem Sperrbildschirm erscheint. */
enum LockScreenMode: String, CaseIterable {
    case off, notification, player

    var label: String {
        switch self {
        case .off: return L("Aus")
        case .notification: return L("Mitteilung")
        case .player: return L("Wie Musik-Player")
        }
    }
}

/**
 * Navigation auf dem Sperrbildschirm, zwei Wege:
 *  - **Mitteilung:** eine Mitteilung, die bei jedem neuen Abbiegehinweis ersetzt wird (gleiche Kennung,
 *    keine Liste). Nur, wenn eine Abbiegung bevorsteht (≤ 1 km), nicht auf langen Geraden. Geht auch neben
 *    Musik; der Bildschirm geht dabei kurz an. Nur wenn die App nicht vorne ist.
 *  - **Wie Musik-Player:** die App wird zur „aktuellen Wiedergabe“ (stilles Audio in Schleife) und zeigt
 *    Pfeil, Hinweis und Ankunft im Player-Feld — weckt den Bildschirm nicht. Läuft beim Start schon
 *    Musik, würde das die Musik anhalten → dann für diese Fahrt stattdessen die Mitteilung.
 */
final class LockScreenNav: NSObject {
    static let shared = LockScreenNav()

    /** Player-Modus läuft: die Sprachausgabe darf die Audio-Session dann weder mischen noch freigeben. */
    private(set) var playerActive = false

    private static let notificationId = "lumogo.navigation"
    private var activeMode: LockScreenMode = .off
    private var lastNotified = ""
    private var lastPlayerKey = ""
    private var lastArtworkKey: String?
    private var artwork: MPMediaItemArtwork?
    private var silence: AVAudioPlayer?
    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var authorizationRequested = false
    /** Hinweis für die Oberfläche (AppModel zeigt ihn als Meldung). */
    var onNotice: ((String) -> Void)?
    /** Player-Start ging schief (nicht wegen Musik): später noch einmal versuchen. */
    private var playerRetryAt: Date?
    private var playerRetries = 0

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(didBecomeActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
    }

    // MARK: Steuerung (vom AppModel)

    /** Je HUD-Aktualisierung während der Navigation. */
    func update(mode: LockScreenMode, hud: NavHudState, arrival: Date?) {
        if mode != requestedMode {
            requestedMode = mode
            start(mode)
        } else if let retryAt = playerRetryAt, Date() >= retryAt {
            retryPlayer()
        }
        // Bewusst nur das Nötigste (wie Apple Karten): Abbiegepfeil und Entfernung bis zur Abbiegung.
        let title = Self.compactTitle(hud)
        switch activeMode {
        case .off:
            break
        case .notification:
            // Nur, wenn eine Abbiegung bevorsteht — auf langen Geraden keine Mitteilungen (jede schaltet
            // den Bildschirm ein). Ist die Abbiegung vorbei und die nächste noch weit, verschwindet sie.
            if Self.turnAhead(hud) {
                notify(title: title, body: "", key: title, urgent: Self.glyph(hud.icon) != lastGlyph)
            } else if !lastNotified.isEmpty {
                removeNotification()
                lastNotified = ""
            }
            lastGlyph = Self.glyph(hud.icon)
        case .player:
            showInPlayer(hud, title: title)
        }
    }

    private var lastGlyph = ""
    private var lastNotifiedAt = Date.distantPast

    /** Ab dieser Entfernung zur nächsten Abbiegung kommt die Mitteilung. */
    private static let turnNoticeMeters = 1000.0

    /** Steht eine echte Abbiegung (nicht nur „geradeaus weiter“) in höchstens [turnNoticeMeters] bevor? */
    private static func turnAhead(_ hud: NavHudState) -> Bool {
        guard hud.distanceMeters.isFinite, hud.distanceMeters <= turnNoticeMeters else { return false }
        return glyph(hud.icon) != "↑"
    }

    /** „↱ 300 m“ — Pfeil als Zeichen, damit auch Auto-Displays (Titelzeile) ihn zeigen. */
    private static func compactTitle(_ hud: NavHudState) -> String {
        "\(glyph(hud.icon)) \(distanceText(hud.distanceMeters, fallback: hud.distanceText))"
    }

    /** Feinere Stufen als im Hauptbildschirm (10 m statt 50 m), damit der Zähler öfter weiterläuft. */
    private static func distanceText(_ meters: Double, fallback: String) -> String {
        guard meters.isFinite else { return fallback }
        let rounded = max(10, Int((meters / 10).rounded()) * 10)
        if meters >= 1000 || rounded >= 1000 { return FormatUtils.formatDistance(max(meters, 1000)) }
        return "\(rounded) m"
    }

    private static func glyph(_ icon: ManeuverIconResolver.Icon) -> String {
        switch icon.symbolName {
        case "arrow.turn.up.left": return icon.rotationDegrees < 0 ? "↙" : "↰"
        case "arrow.turn.up.right": return icon.rotationDegrees > 0 ? "↘" : "↱"
        case "arrow.up.left": return "↖"
        case "arrow.up.right": return "↗"
        case "arrow.uturn.down": return "↩"
        case "flag.checkered": return "⚑"
        case "arrow.triangle.turn.up.right.circle": return "↻"
        case "arrow.triangle.merge": return "⇈"
        default: return "↑"
        }
    }

    /** Navigation zu Ende; [arrived] = am Ziel (Mitteilung zeigt dann „Angekommen“). */
    func stop(arrived: Bool) {
        if activeMode == .notification || fellBack {
            if arrived, !isInForeground {
                notify(title: L("Angekommen"), body: "", key: "arrived", force: true)
            } else {
                removeNotification()
            }
        }
        stopPlayer()
        activeMode = .off
        requestedMode = .off
        fellBack = false
        playerRetryAt = nil
        playerRetries = 0
        lastNotified = ""
        lastPlayerKey = ""
    }

    /** Für diese Fahrt von Player auf Mitteilung ausgewichen (beim Start lief schon Musik). */
    private var fellBack = false
    /** Eingestellter Modus dieser Fahrt (aktiv kann wegen [fellBack] die Mitteilung sein). */
    private var requestedMode: LockScreenMode = .off

    private func start(_ mode: LockScreenMode) {
        stopPlayer()
        if activeMode == .notification, mode != .notification { removeNotification() }
        activeMode = mode
        fellBack = false
        playerRetryAt = nil
        playerRetries = 0
        lastNotified = ""
        lastPlayerKey = ""
        switch mode {
        case .off:
            removeNotification()
        case .notification:
            requestAuthorization()
        case .player:
            if AVAudioSession.sharedInstance().isOtherAudioPlaying {
                // Das Player-Feld gibt es nur einmal — es zu übernehmen hielte die Musik an.
                fallBackToNotification()
                onNotice?(L("Musik läuft – die Navigation steht auf dem Sperrbildschirm als Mitteilung, die Musik bleibt im Player."))
            } else if !startPlayer() {
                // Oft nur kurz belegt (z. B. während der ersten Ansage) → gleich noch einmal versuchen.
                fallBackToNotification()
                playerRetryAt = Date().addingTimeInterval(3)
            }
        }
    }

    private func fallBackToNotification() {
        activeMode = .notification
        fellBack = true
        requestAuthorization()
    }

    /** Erneuter Player-Start nach einem Fehlschlag (höchstens 5-mal je Fahrt; nicht, wenn inzwischen Musik läuft). */
    private func retryPlayer() {
        playerRetryAt = nil
        guard requestedMode == .player, fellBack, !AVAudioSession.sharedInstance().isOtherAudioPlaying else { return }
        if startPlayer() {
            removeNotification()
            activeMode = .player
            fellBack = false
            lastNotified = ""
            lastPlayerKey = ""
        } else if playerRetries < 5 {
            playerRetries += 1
            playerRetryAt = Date().addingTimeInterval(5)
        } else {
            onNotice?(L("Das Player-Feld ließ sich nicht starten – die Navigation steht als Mitteilung auf dem Sperrbildschirm."))
        }
    }

    // MARK: Mitteilung

    private func requestAuthorization() {
        guard !authorizationRequested else { return }
        authorizationRequested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    private var isInForeground: Bool { UIApplication.shared.applicationState == .active }

    private func notify(title: String, body: String, key: String, force: Bool = false, urgent: Bool = false) {
        // Bei offener App zeigt die App selbst alles; neu erst beim nächsten Hinweis.
        guard !isInForeground else {
            lastNotified = ""
            return
        }
        // Nur bei einem neuen Hinweis ersetzen — jede Mitteilung schaltet den Bildschirm kurz ein.
        guard force || key != lastNotified else { return }
        // Jede Mitteilung schaltet den Bildschirm kurz ein → höchstens alle 2 s, außer bei neuem Pfeil.
        guard force || urgent || Date().timeIntervalSince(lastNotifiedAt) >= 2 else { return }
        lastNotified = key
        lastNotifiedAt = Date()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = nil
        content.threadIdentifier = Self.notificationId
        let request = UNNotificationRequest(identifier: Self.notificationId, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    private func removeNotification() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationId])
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationId])
    }

    /** App wieder vorne: die Mitteilung ist überflüssig (Navigation bzw. Ankunft ist ja sichtbar). */
    @objc private func didBecomeActive() {
        guard activeMode != .player else { return }
        removeNotification()
        lastNotified = ""
    }

    // MARK: Wie Musik-Player

    /** Stilles Audio in Schleife (ohne Mischen) macht die App zur „aktuellen Wiedergabe“. */
    private func startPlayer() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silentWav())
            player.numberOfLoops = -1
            // Die Datei ist reine Stille; Lautstärke 0 lässt iOS die App eventuell nicht als Wiedergabe gelten.
            player.volume = 1
            guard player.play() else { return false }
            silence = player
        } catch {
            return false
        }
        playerActive = true
        UIApplication.shared.beginReceivingRemoteControlEvents()
        // Ohne Befehle zeigt iOS das Player-Feld nicht an; Tippen ändert nichts an der Navigation.
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand] {
            command.isEnabled = true
            let target = command.addTarget { _ in .success }
            commandTargets.append((command, target))
        }
        for command in [center.nextTrackCommand, center.previousTrackCommand, center.skipForwardCommand,
                        center.skipBackwardCommand, center.seekForwardCommand, center.seekBackwardCommand,
                        center.changePlaybackPositionCommand] {
            command.isEnabled = false
        }
        return true
    }

    private func stopPlayer() {
        guard playerActive || silence != nil else { return }
        silence?.stop()
        silence = nil
        playerActive = false
        for (command, target) in commandTargets { command.removeTarget(target) }
        commandTargets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        UIApplication.shared.endReceivingRemoteControlEvents()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        artwork = nil
        lastArtworkKey = nil
    }

    /** Player-Feld: Titel = „↱ 300 m“, Bild = großer Pfeil. Sonst nichts — nichts steht doppelt (auch nicht im Auto-Display). */
    private func showInPlayer(_ hud: NavHudState, title: String) {
        guard title != lastPlayerKey else { return }
        lastPlayerKey = title
        let artworkKey = "\(hud.icon.symbolName)|\(hud.icon.rotationDegrees)|\(hud.icon.mirrored)|\(hud.icon.roundaboutAngle ?? -1)|\(hud.icon.roundaboutExit ?? 0)"
        if artworkKey != lastArtworkKey {
            lastArtworkKey = artworkKey
            let image = Self.arrowImage(hud.icon, distance: "")
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let artwork = artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /** Anruf o. ä. hat das stille Audio unterbrochen — danach weiterspielen, sonst verschwindet das Feld. */
    @objc private func audioInterrupted(_ note: Notification) {
        guard playerActive, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        silence?.play()
    }

    /** Abbiegepfeil und Entfernung auf Akzentfarbe als Bild für das Player-Feld (so groß wie möglich lesbar). */
    private static func arrowImage(_ icon: ManeuverIconResolver.Icon, distance: String) -> UIImage {
        let size = CGSize(width: 300, height: 300)
        let symbol = UIImage(systemName: icon.symbolName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 150, weight: .bold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal) ?? UIImage()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(hex: Self.accentHex).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            if !distance.isEmpty {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 56, weight: .heavy),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: paragraph,
                ]
                (distance as NSString).draw(in: CGRect(x: 6, y: 214, width: size.width - 12, height: 76), withAttributes: attributes)
            }
            let cg = context.cgContext
            if let angle = icon.roundaboutAngle {
                // Eigenes Kreisverkehr-Symbol (wie in der App), weiß auf Akzentfarbe.
                let box = CGRect(x: size.width / 2 - 95, y: (distance.isEmpty ? size.height / 2 : 110) - 95, width: 190, height: 190)
                let p = RoundaboutGlyph.paths(in: box, angle: angle)
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.4).cgColor)
                cg.setLineWidth(p.ringWidth)
                cg.addPath(p.ring.cgPath)
                cg.strokePath()
                cg.setStrokeColor(UIColor.white.cgColor)
                cg.setFillColor(UIColor.white.cgColor)
                cg.setLineWidth(p.lineWidth)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                cg.addPath(p.route.cgPath)
                cg.strokePath()
                cg.addPath(p.head.cgPath)
                cg.fillPath()
                if let exit = icon.roundaboutExit {
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.alignment = .center
                    let font = UIFont.systemFont(ofSize: p.radius * 1.05, weight: .heavy)
                    let text = "\(exit)" as NSString
                    text.draw(in: CGRect(x: box.midX - p.radius, y: box.midY - font.lineHeight / 2, width: 2 * p.radius, height: font.lineHeight),
                              withAttributes: [.font: font, .foregroundColor: UIColor.white, .paragraphStyle: paragraph])
                }
                return
            }
            cg.translateBy(x: size.width / 2, y: distance.isEmpty ? size.height / 2 : 110)
            cg.rotate(by: CGFloat(icon.rotationDegrees * .pi / 180))
            if icon.mirrored { cg.scaleBy(x: -1, y: 1) }
            symbol.draw(in: CGRect(x: -symbol.size.width / 2, y: -symbol.size.height / 2,
                                   width: symbol.size.width, height: symbol.size.height))
        }
    }

    /** Akzentfarbe aus den Einstellungen (gleicher Schlüssel wie `AppSettings.accentHex`). */
    private static var accentHex: UInt32 {
        let stored = UserDefaults.standard.object(forKey: ColorKeys.accent) as? Int
        return UInt32(truncatingIfNeeded: stored ?? Int(ColorKeys.defaultAccent))
    }

    /** 1 s Stille als WAV (8 kHz, 16 bit, mono). */
    private static func silentWav() -> Data {
        let sampleRate: UInt32 = 8000
        let samples = Int(sampleRate)
        let dataSize = UInt32(samples * 2)
        var data = Data()
        func append<T>(_ value: T) { var v = value; data.append(Data(bytes: &v, count: MemoryLayout<T>.size)) }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + dataSize).littleEndian)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian); append(UInt16(1).littleEndian)
        append(sampleRate.littleEndian); append((sampleRate * 2).littleEndian)
        append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
        data.append(contentsOf: Array("data".utf8)); append(dataSize.littleEndian)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}
