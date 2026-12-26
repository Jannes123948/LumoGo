import AVFoundation

/** Eine auswählbare Stimme (in der App-Sprache) für die Einstellungen. */
struct VoiceOption: Identifiable, Hashable {
    let id: String
    let name: String
    let quality: AVSpeechSynthesisVoiceQuality

    var qualityLabel: String {
        switch quality {
        case .premium: return String(localized: "Premium")
        case .enhanced: return String(localized: "Erweitert")
        default: return String(localized: "Standard")
        }
    }
}

/**
 * Deutsche Sprachausgabe (Pendant zu Androids TextToSpeech). Die Audio-Session wird nur fürs
 * Sprechen aktiviert und senkt andere Audioquellen (Musik) währenddessen ab ("ducking").
 *
 * Ohne eigene Wahl wird die BESTE installierte deutsche Stimme genommen (Premium > Erweitert >
 * Standard) — `AVSpeechSynthesisVoice(language: "de-DE")` liefert sonst meist die blecherne
 * "kompakte" Variante, auch wenn bessere Stimmen auf dem Gerät liegen.
 *
 * `@MainActor`: `AVSpeechSynthesizerDelegate` macht die Klasse implizit `Sendable`, der
 * Synthesizer selbst ist es aber nicht — ohne feste Actor-Bindung meldet der Compiler das
 * (in Swift 6 als Fehler). Der Delegate-Callback ist `nonisolated` und nutzt nur seine Parameter.
 */
@MainActor
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {

    /** Standard-Sprechtempo — etwas zügiger als iOS' Vorgabe (0,5), wirkt beim Fahren natürlicher. */
    nonisolated static let defaultRate: Float = 0.52

    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
        storySynthesizer.delegate = self
    }

    /** Bevorzugte Sprachvariante: Deutsch = de-DE; Englisch = die des iPhones, falls englisch, sonst en-US. */
    private static var preferredLanguage: String {
        guard AppLanguage.isEnglish else { return "de-DE" }
        let system = AVSpeechSynthesisVoice.currentLanguageCode()
        return system.hasPrefix("en") ? system : "en-US"
    }

    /** Alle installierten Stimmen in der App-Sprache, beste Qualität zuerst. Siri-Stimmen sind für
     *  Apps nicht verfügbar und tauchen hier deshalb nicht auf. */
    static func voices() -> [VoiceOption] {
        let preferred = preferredLanguage
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(AppLanguage.code) }
            .sorted {
                if $0.quality.rawValue != $1.quality.rawValue { return $0.quality.rawValue > $1.quality.rawValue }
                if $0.language != $1.language { return $0.language == preferred }
                return $0.name < $1.name
            }
            .map { VoiceOption(id: $0.identifier, name: $0.language == preferred ? $0.name : "\($0.name) (\($0.language))", quality: $0.quality) }
    }

    /** Gewählte Stimme (nur wenn sie zur App-Sprache passt), sonst die beste installierte. */
    static func resolveVoice(_ identifier: String?) -> AVSpeechSynthesisVoice? {
        if let identifier, let voice = AVSpeechSynthesisVoice(identifier: identifier), voice.language.hasPrefix(AppLanguage.code) {
            return voice
        }
        if let best = voices().first { return AVSpeechSynthesisVoice(identifier: best.id) }
        return AVSpeechSynthesisVoice(language: preferredLanguage)
    }

    /**
     * Text für die Stimme aufräumen, damit es weniger „vorgelesen“ klingt: Abkürzungen ausschreiben
     * („Hauptstr.“ → „Hauptstraße“), Klammern/Striche als Pause, „A7“ → „A 7“, „km/h“ ausgesprochen.
     */
    static func polished(_ text: String) -> String {
        var result = text
        let rules: [(String, String)] = [
            (#"(?i)str\."#, "straße"),
            (#"\bDr\."#, "Doktor"),
            (#"\bProf\."#, "Professor"),
            (#"\bSt\. "#, "Sankt "),
            (#"\b([ABLK])\s?(\d{1,4})\b"#, "$1 $2"),
            (#"km/h"#, "Kilometer pro Stunde"),
            (#"\s*[()]\s*"#, ", "),
            (#"\s+[–—-]\s+"#, ", "),
            (#",\s*,"#, ","),
            (#",\s*\."#, "."),
        ]
        for (pattern, template) in rules {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
    }

    /** [interrupt] = laufende/wartende Ansagen verwerfen (z.B. Neuberechnung, Hörprobe); sonst
     *  wird eingereiht, damit "Jetzt …" und eine direkt folgende Vorankündigung sich nicht
     *  gegenseitig abschneiden. */
    func speak(_ text: String, voiceIdentifier: String? = nil, rate: Float = SpeechService.defaultRate,
               volume: Float = 1, duckOthers: Bool = true, interrupt: Bool = false) {
        releaseGeneration += 1
        holdStory()
        if interrupt && synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        if interrupt {
            clipQueue.removeAll()
            clipPlayer?.stop()
            clipPlayer = nil
        }
        activateSession(duckOthers: duckOthers)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.resolveVoice(voiceIdentifier)
        utterance.rate = rate
        utterance.volume = volume
        utterance.prefersAssistiveTechnologySettings = false
        synthesizer.speak(utterance)
    }

    /** [duckOthers] = Musik während der Ansage leiser, sonst nur darüber mischen. */
    private func activateSession(duckOthers: Bool) {
        let options: AVAudioSession.CategoryOptions = duckOthers
            ? [.duckOthers, .interruptSpokenAudioAndMixWithOthers]
            : [.mixWithOthers, .interruptSpokenAudioAndMixWithOthers]
        // Sperrbildschirm „Wie Musik-Player“: die App ist die aktuelle Wiedergabe — nicht mischen
        // (sonst verschwindet das Player-Feld), Kategorie bleibt wie von LockScreenNav gesetzt.
        if !LockScreenNav.shared.playerActive {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: options)
        }
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    // MARK: - Geschichten (Reiseführer)

    /** Eigene Stimme für Geschichten: Navi-Ansagen gehen immer vor, die Geschichte wartet und macht mit dem
     *  unterbrochenen Satz weiter. */
    private let storySynthesizer = AVSpeechSynthesizer()

    private struct Story {
        let sentences: [String]
        let voiceIdentifier: String?
        let rate: Float
        let volume: Float
        let duckOthers: Bool
        let completion: (Bool) -> Void
        var index = 0
    }
    private var story: Story?
    private var storyHeld = false
    /** Gerade gesprochener Satz; Rückmeldungen älterer Sätze zählen nicht. */
    private var storyUtterance: AVSpeechUtterance?

    /** [completion] meldet true, wenn bis zum Ende erzählt wurde. */
    func tellStory(_ sentences: [String], voiceIdentifier: String?, rate: Float, volume: Float, duckOthers: Bool,
                   completion: @escaping (Bool) -> Void) {
        stopStory()
        guard !sentences.isEmpty else { return completion(false) }
        story = Story(sentences: sentences, voiceIdentifier: voiceIdentifier, rate: rate, volume: volume, duckOthers: duckOthers, completion: completion)
        if synthesizer.isSpeaking || clipPlayer != nil {
            storyHeld = true
            scheduleStoryResume()
        } else {
            speakStorySentence()
        }
    }

    func stopStory() {
        guard let stopped = story else { return }
        story = nil
        storyHeld = false
        storyUtterance = nil
        storySynthesizer.stopSpeaking(at: .immediate)
        scheduleRelease()
        stopped.completion(false)
    }

    private func speakStorySentence() {
        guard let current = story, current.index < current.sentences.count else { return }
        activateSession(duckOthers: current.duckOthers)
        let utterance = AVSpeechUtterance(string: Self.polished(current.sentences[current.index]))
        utterance.voice = Self.resolveVoice(current.voiceIdentifier)
        utterance.rate = current.rate
        utterance.volume = current.volume
        utterance.prefersAssistiveTechnologySettings = false
        utterance.postUtteranceDelay = 0.15
        storyUtterance = utterance
        storySynthesizer.speak(utterance)
    }

    /** Navi-Ansage beginnt: Geschichte sofort anhalten. */
    private func holdStory() {
        guard story != nil, !storyHeld else { return }
        storyHeld = true
        storyUtterance = nil
        storySynthesizer.stopSpeaking(at: .immediate)
    }

    private func storySentenceDone(_ utterance: ObjectIdentifier) {
        guard let spoken = storyUtterance, ObjectIdentifier(spoken) == utterance, var current = story else { return }
        current.index += 1
        story = current
        if current.index < current.sentences.count {
            speakStorySentence()
        } else {
            story = nil
            storyUtterance = nil
            scheduleRelease()
            current.completion(true)
        }
    }

    /** Nach einer Navi-Ansage weitererzählen, sobald wirklich Ruhe ist (`isSpeaking` hinkt hinterher). */
    private func scheduleStoryResume() {
        guard storyHeld else { return }
        let generation = releaseGeneration
        Task { @MainActor in
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 700_000_000)
                // Neue Ansage: deren Ende plant selbst neu.
                guard self.storyHeld, self.story != nil, generation == self.releaseGeneration else { return }
                if !self.synthesizer.isSpeaking, self.clipPlayer == nil {
                    self.storyHeld = false
                    self.speakStorySentence()
                    return
                }
            }
            self.stopStory()
        }
    }

    // MARK: - Eigene Stimme (aufgenommene Bausteine)

    private var clipQueue: [URL] = []
    private var clipPlayer: AVAudioPlayer?
    private var clipVolume: Float = 1

    /** Spielt aufgenommene Bausteine nacheinander ab (statt der Computerstimme); gleiche Audio-Session-Regeln wie [speak]. */
    func speakClips(_ urls: [URL], volume: Float = 1, duckOthers: Bool = true, interrupt: Bool = false) {
        releaseGeneration += 1
        holdStory()
        if interrupt {
            if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
            clipQueue.removeAll()
            clipPlayer?.stop()
            clipPlayer = nil
        }
        activateSession(duckOthers: duckOthers)
        clipVolume = volume
        clipQueue.append(contentsOf: urls)
        if clipPlayer == nil { playNextClip() }
    }

    private func playNextClip() {
        while !clipQueue.isEmpty {
            let url = clipQueue.removeFirst()
            guard let player = try? AVAudioPlayer(contentsOf: url) else { continue }
            player.delegate = self
            player.volume = clipVolume
            if player.play() {
                clipPlayer = player
                return
            }
        }
        clipPlayer = nil
        scheduleRelease()
        scheduleStoryResume()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.clipPlayer = nil
            self.playNextClip()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let source = ObjectIdentifier(synthesizer), spoken = ObjectIdentifier(utterance)
        Task { @MainActor in
            if source == ObjectIdentifier(self.storySynthesizer) {
                self.storySentenceDone(spoken)
            } else {
                self.scheduleRelease()
                self.scheduleStoryResume()
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let source = ObjectIdentifier(synthesizer)
        Task { @MainActor in
            self.scheduleRelease()
            if source != ObjectIdentifier(self.storySynthesizer) { self.scheduleStoryResume() }
        }
    }

    // MARK: - Musik wieder lauter

    /** Zählt hoch bei jeder neuen Ansage — eine geplante Freigabe gilt nur, wenn seitdem nichts kam. */
    private var releaseGeneration = 0

    /**
     * Audio-Session freigeben, damit die Musik wieder lauter wird. NICHT direkt im didFinish: dort
     * meldet `isSpeaking` oft noch true (Freigabe wurde übersprungen → Musik blieb leise,
     * Nutzermeldung), und `setActive(false)` scheitert, solange die Ausgabe noch läuft. Deshalb kurz
     * warten, dann prüfen; scheitert es trotzdem, noch zweimal versuchen.
     */
    private func scheduleRelease(attempt: Int = 0) {
        let generation = releaseGeneration
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: attempt == 0 ? 300_000_000 : 700_000_000)
            guard generation == self.releaseGeneration, !self.synthesizer.isSpeaking, self.clipPlayer == nil, self.story == nil,
                  !LockScreenNav.shared.playerActive else { return }
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            } catch {
                if attempt < 2 { self.scheduleRelease(attempt: attempt + 1) }
            }
        }
    }
}
