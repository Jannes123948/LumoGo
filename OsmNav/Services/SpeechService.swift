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
    /** Geschichten erzählt die Stimme ruhiger als Ansagen. */
    nonisolated static let defaultStoryRate: Float = 0.48

    override init() {
        super.init()
        synthesizer.delegate = self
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
                // Die Roboterstimmen „Eddy“, „Flo“, „Grandma“ … nie automatisch vor „Anna“ nehmen.
                if isRobotic($0) != isRobotic($1) { return isRobotic($1) }
                if $0.language != $1.language { return $0.language == preferred }
                return $0.name < $1.name
            }
            .map { VoiceOption(id: $0.identifier, name: $0.language == preferred ? $0.name : "\($0.name) (\($0.language))", quality: $0.quality) }
    }

    private static func isRobotic(_ voice: AVSpeechSynthesisVoice) -> Bool {
        voice.identifier.contains("eloquence") || voice.identifier.contains("speech.synthesis.voice")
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

    // MARK: - Eine Warteschlange für alles

    /**
     * Es spricht immer nur EINER: Ansagen, aufgenommene Bausteine und Geschichten laufen durch [next]. Vorher hatten
     * Geschichten einen eigenen Synthesizer — iOS überhört `stopSpeaking`, solange ein Satz gerade erst beginnt, dann
     * redeten beide gleichzeitig (Nutzermeldung). Das Nächste beginnt deshalb erst, wenn das Ende wirklich gemeldet ist.
     */
    private struct Announcement {
        /** nil = aufgenommene Bausteine ([clips]). */
        var utterance: AVSpeechUtterance?
        var clips: [URL] = []
        let volume: Float
        let duckOthers: Bool
    }

    private struct Spoken {
        let utterance: AVSpeechUtterance
        /** Nummer der Geschichte; nil = Navi-Ansage. */
        let story: Int?
        let since = Date()
    }

    private var synthesizer = AVSpeechSynthesizer()
    private var announcements: [Announcement] = []
    private var spoken: Spoken?
    private var stopping = false
    /** Zählt bei jedem Wechsel hoch — geplante Pausen und Freigaben gelten nur, wenn seitdem nichts kam. */
    private var turn = 0

    /** [interrupt] = laufende/wartende Ansagen verwerfen (z.B. Neuberechnung, Hörprobe); sonst
     *  wird eingereiht, damit "Jetzt …" und eine direkt folgende Vorankündigung sich nicht
     *  gegenseitig abschneiden. Eine laufende Geschichte macht immer Platz. */
    func speak(_ text: String, voiceIdentifier: String? = nil, rate: Float = SpeechService.defaultRate,
               volume: Float = 1, duckOthers: Bool = true, interrupt: Bool = false) {
        if interrupt { discardAnnouncements() }
        let utterance = Self.utterance(text, voiceIdentifier: voiceIdentifier, rate: rate, volume: volume)
        announcements.append(Announcement(utterance: utterance, volume: volume, duckOthers: duckOthers))
        next()
    }

    /** Spielt aufgenommene Bausteine nacheinander ab (statt der Computerstimme); gleiche Regeln wie [speak]. */
    func speakClips(_ urls: [URL], volume: Float = 1, duckOthers: Bool = true, interrupt: Bool = false) {
        if interrupt { discardAnnouncements() }
        announcements.append(Announcement(utterance: nil, clips: urls, volume: volume, duckOthers: duckOthers))
        next()
    }

    private static func utterance(_ text: String, voiceIdentifier: String?, rate: Float, volume: Float) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = resolveVoice(voiceIdentifier)
        utterance.rate = rate
        utterance.volume = volume
        utterance.prefersAssistiveTechnologySettings = false
        return utterance
    }

    private func discardAnnouncements() {
        announcements.removeAll()
        clipQueue.removeAll()
        clipPlayer?.stop()
        clipPlayer = nil
        if let current = spoken, current.story == nil { stopSpoken(at: .immediate) }
    }

    /** Startet das Nächste, sobald nichts mehr läuft: Bausteine der laufenden Ansage, Ansagen, dann die Geschichte. */
    private func next() {
        guard spoken == nil, clipPlayer == nil else {
            // Ansage wartet: Die Geschichte hört nach dem laufenden Wort auf.
            if !announcements.isEmpty, spoken?.story != nil { stopSpoken(at: .word) }
            return
        }
        turn += 1
        if !clipQueue.isEmpty, playNextClip() { return }
        while !announcements.isEmpty {
            let announcement = announcements.removeFirst()
            storyPause = 0.8
            activateSession(duckOthers: announcement.duckOthers)
            if let utterance = announcement.utterance {
                start(utterance, story: nil)
                return
            }
            clipVolume = announcement.volume
            clipQueue = announcement.clips
            if playNextClip() { return }
        }
        guard story != nil else { return scheduleRelease() }
        let planned = turn
        after(storyPause) { [weak self] in
            guard let self, planned == self.turn else { return }
            self.speakStorySentence()
        }
    }

    private func start(_ utterance: AVSpeechUtterance, story: Int?) {
        spoken = Spoken(utterance: utterance, story: story)
        stopping = false
        synthesizer.speak(utterance)
        watch(ObjectIdentifier(utterance), idle: 0)
    }

    private func stopSpoken(at boundary: AVSpeechBoundary) {
        guard let current = spoken, !stopping || boundary == .immediate else { return }
        let first = !stopping
        stopping = true
        synthesizer.stopSpeaking(at: boundary)
        if first { enforceStop(ObjectIdentifier(current.utterance), attempt: 0) }
    }

    /** Kommt keine Rückmeldung, noch einmal hart stoppen, danach den Synthesizer austauschen. */
    private func enforceStop(_ utterance: ObjectIdentifier, attempt: Int) {
        after(attempt == 0 ? 0.5 : 0.4) { [weak self] in
            guard let self, self.isSpoken(utterance) else { return }
            if attempt == 0 {
                self.synthesizer.stopSpeaking(at: .immediate)
                self.enforceStop(utterance, attempt: 1)
            } else {
                self.replaceSynthesizer()
            }
        }
    }

    private func isSpoken(_ utterance: ObjectIdentifier) -> Bool {
        spoken.map { ObjectIdentifier($0.utterance) == utterance } ?? false
    }

    /** Sicherheitsnetz: Geht eine Rückmeldung verloren (Anruf, andere App), darf nicht alles stumm bleiben. */
    private func watch(_ utterance: ObjectIdentifier, idle: Int) {
        after(1) { [weak self] in
            guard let self, self.isSpoken(utterance), let current = self.spoken else { return }
            let limit = 12 + Double(current.utterance.speechString.count) / 5
            let silent = self.synthesizer.isSpeaking ? 0 : idle + 1
            if silent >= 4 || Date().timeIntervalSince(current.since) > limit {
                self.replaceSynthesizer()
            } else {
                self.watch(utterance, idle: silent)
            }
        }
    }

    private func replaceSynthesizer() {
        let wasStory = spoken?.story != nil && !stopping
        synthesizer.delegate = nil
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        spoken = nil
        stopping = false
        if wasStory {
            storyFailures += 1
            // Ton ist gerade nicht zu bekommen: Geschichte aufgeben statt endlos zu wiederholen.
            if storyFailures >= 3 { return stopStory() }
        }
        next()
    }

    private func ended(_ utterance: ObjectIdentifier, finished: Bool) {
        guard isSpoken(utterance), let current = spoken else { return }
        spoken = nil
        stopping = false
        if finished, let number = current.story, var running = story, running.number == number {
            running.index += 1
            story = running
            storyFailures = 0
            storyPause = 0.35
            if running.index >= running.sentences.count {
                story = nil
                running.completion(true)
            }
        }
        next()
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

    private struct Story {
        let number: Int
        let sentences: [String]
        let voiceIdentifier: String?
        let rate: Float
        let volume: Float
        let duckOthers: Bool
        let completion: (Bool) -> Void
        var index = 0
    }
    private var story: Story?
    private var storyCount = 0
    private var storyFailures = 0
    /** Ruhe vor dem nächsten Satz (nach einer Navi-Ansage länger). */
    private var storyPause = 0.0

    /** Navi-Ansagen gehen immer vor, danach beginnt die Geschichte mit dem unterbrochenen Satz neu.
     *  [completion] meldet true, wenn bis zum Ende erzählt wurde. */
    func tellStory(_ sentences: [String], voiceIdentifier: String?, rate: Float, volume: Float, duckOthers: Bool,
                   completion: @escaping (Bool) -> Void) {
        stopStory()
        guard !sentences.isEmpty else { return completion(false) }
        storyCount += 1
        storyFailures = 0
        storyPause = 0
        story = Story(number: storyCount, sentences: sentences, voiceIdentifier: voiceIdentifier, rate: rate, volume: volume,
                      duckOthers: duckOthers, completion: completion)
        next()
    }

    func stopStory() {
        guard let stopped = story else { return }
        story = nil
        if spoken?.story != nil { stopSpoken(at: .immediate) } else { next() }
        stopped.completion(false)
    }

    private func speakStorySentence() {
        guard spoken == nil, clipPlayer == nil, let current = story, current.index < current.sentences.count else { return }
        activateSession(duckOthers: current.duckOthers)
        let text = Self.polished(GuideSpeech.spoken(current.sentences[current.index], english: AppLanguage.isEnglish))
        start(Self.utterance(text, voiceIdentifier: current.voiceIdentifier, rate: current.rate, volume: current.volume), story: current.number)
    }

    // MARK: - Eigene Stimme (aufgenommene Bausteine)

    private var clipQueue: [URL] = []
    private var clipPlayer: AVAudioPlayer?
    private var clipVolume: Float = 1

    /** false = kein abspielbarer Baustein mehr. */
    private func playNextClip() -> Bool {
        while !clipQueue.isEmpty {
            let url = clipQueue.removeFirst()
            guard let player = try? AVAudioPlayer(contentsOf: url) else { continue }
            player.delegate = self
            player.volume = clipVolume
            if player.play() {
                clipPlayer = player
                watchClip(ObjectIdentifier(player), idle: 0)
                return true
            }
        }
        return false
    }

    private func clipEnded(_ player: ObjectIdentifier) {
        guard let current = clipPlayer, ObjectIdentifier(current) == player else { return }
        clipPlayer = nil
        next()
    }

    /** Wie [watch]: Ein vom System angehaltener Baustein meldet kein Ende. */
    private func watchClip(_ player: ObjectIdentifier, idle: Int) {
        after(1) { [weak self] in
            guard let self, let current = self.clipPlayer, ObjectIdentifier(current) == player else { return }
            let silent = current.isPlaying ? 0 : idle + 1
            if silent >= 2 { self.clipEnded(player) } else { self.watchClip(player, idle: silent) }
        }
    }

    // MARK: - Rückmeldungen

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let ended = ObjectIdentifier(player)
        Task { @MainActor in self.clipEnded(ended) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let ended = ObjectIdentifier(utterance)
        Task { @MainActor in self.ended(ended, finished: true) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let ended = ObjectIdentifier(utterance)
        Task { @MainActor in self.ended(ended, finished: false) }
    }

    private func after(_ seconds: Double, _ run: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            run()
        }
    }

    // MARK: - Musik wieder lauter

    /**
     * Audio-Session freigeben, damit die Musik wieder lauter wird. NICHT direkt im didFinish: dort
     * meldet `isSpeaking` oft noch true (Freigabe wurde übersprungen → Musik blieb leise,
     * Nutzermeldung), und `setActive(false)` scheitert, solange die Ausgabe noch läuft. Deshalb kurz
     * warten, dann prüfen; scheitert es trotzdem, noch zweimal versuchen.
     */
    private func scheduleRelease(attempt: Int = 0) {
        let planned = turn
        after(attempt == 0 ? 0.3 : 0.7) { [weak self] in
            guard let self, planned == self.turn, self.spoken == nil, self.clipPlayer == nil, self.story == nil,
                  !LockScreenNav.shared.playerActive else { return }
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            } catch {
                if attempt < 2 { self.scheduleRelease(attempt: attempt + 1) }
            }
        }
    }
}
