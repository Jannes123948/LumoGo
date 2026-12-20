import AVFoundation

/**
 * Eigene Stimme: Der Nutzer spricht die Ansagen selbst ein (Einstellungen → Sprachausgabe → Eigene Stimme).
 * Die Aufnahmen liegen nur im App-Ordner (Application Support/voice_clips), nirgends sonst.
 * Eine Ansage besteht aus kurzen Bausteinen („In 500 Metern“ + „links abbiegen“); fehlt einer, spricht die
 * normale Sprachausgabe die ganze Ansage.
 */
struct CustomVoiceClip {
    let key: String
    let de: String
    let en: String
    /** Satz, der eingesprochen werden soll (in der App-Sprache). */
    var prompt: String { AppLanguage.isEnglish ? en : de }
}

enum CustomVoiceStore {

    /** Alle Bausteine in der Reihenfolge der Aufnahme-Liste, nach Gruppen. */
    static let groups: [(title: String, clips: [CustomVoiceClip])] = [
        (L("Entfernungen"), [
            CustomVoiceClip(key: "dist.100", de: "In 100 Metern", en: "In 100 meters"),
            CustomVoiceClip(key: "dist.200", de: "In 200 Metern", en: "In 200 meters"),
            CustomVoiceClip(key: "dist.300", de: "In 300 Metern", en: "In 300 meters"),
            CustomVoiceClip(key: "dist.400", de: "In 400 Metern", en: "In 400 meters"),
            CustomVoiceClip(key: "dist.500", de: "In 500 Metern", en: "In 500 meters"),
            CustomVoiceClip(key: "dist.600", de: "In 600 Metern", en: "In 600 meters"),
            CustomVoiceClip(key: "dist.700", de: "In 700 Metern", en: "In 700 meters"),
            CustomVoiceClip(key: "dist.800", de: "In 800 Metern", en: "In 800 meters"),
            CustomVoiceClip(key: "dist.900", de: "In 900 Metern", en: "In 900 meters"),
            CustomVoiceClip(key: "dist.1000", de: "In einem Kilometer", en: "In 1 kilometer"),
            CustomVoiceClip(key: "dist.1500", de: "In eineinhalb Kilometern", en: "In 1.5 kilometers"),
            CustomVoiceClip(key: "dist.2000", de: "In 2 Kilometern", en: "In 2 kilometers"),
        ]),
        (L("Abbiegen"), [
            CustomVoiceClip(key: "now", de: "Jetzt", en: "Now"),
            CustomVoiceClip(key: "then", de: "Danach", en: "Then"),
            CustomVoiceClip(key: "act.left", de: "links abbiegen", en: "turn left"),
            CustomVoiceClip(key: "act.right", de: "rechts abbiegen", en: "turn right"),
            CustomVoiceClip(key: "act.slight_left", de: "leicht links halten", en: "bear slightly left"),
            CustomVoiceClip(key: "act.slight_right", de: "leicht rechts halten", en: "bear slightly right"),
            CustomVoiceClip(key: "act.sharp_left", de: "scharf links abbiegen", en: "turn sharp left"),
            CustomVoiceClip(key: "act.sharp_right", de: "scharf rechts abbiegen", en: "turn sharp right"),
            CustomVoiceClip(key: "act.straight", de: "geradeaus weiter", en: "continue straight"),
            CustomVoiceClip(key: "act.keep_left", de: "links halten", en: "keep left"),
            CustomVoiceClip(key: "act.keep_right", de: "rechts halten", en: "keep right"),
            CustomVoiceClip(key: "act.uturn", de: "wenden", en: "make a U-turn"),
            CustomVoiceClip(key: "act.exit", de: "die Ausfahrt nehmen", en: "take the exit"),
            CustomVoiceClip(key: "act.merge", de: "einfädeln", en: "merge"),
        ]),
        (L("Kreisverkehr"), [
            CustomVoiceClip(key: "act.round1", de: "im Kreisverkehr die erste Ausfahrt nehmen", en: "at the roundabout take the first exit"),
            CustomVoiceClip(key: "act.round2", de: "im Kreisverkehr die zweite Ausfahrt nehmen", en: "at the roundabout take the second exit"),
            CustomVoiceClip(key: "act.round3", de: "im Kreisverkehr die dritte Ausfahrt nehmen", en: "at the roundabout take the third exit"),
            CustomVoiceClip(key: "act.round4", de: "im Kreisverkehr die vierte Ausfahrt nehmen", en: "at the roundabout take the fourth exit"),
        ]),
        (L("Meldungen"), [
            CustomVoiceClip(key: "act.arrive", de: "erreichen Sie Ihr Ziel", en: "you will reach your destination"),
            CustomVoiceClip(key: "msg.arrived", de: "Sie haben Ihr Ziel erreicht", en: "You have reached your destination"),
            CustomVoiceClip(key: "msg.start", de: "Los geht's", en: "Let's go"),
            CustomVoiceClip(key: "msg.reroute", de: "Route wird neu berechnet", en: "Recalculating route"),
            CustomVoiceClip(key: "msg.newroute", de: "Neue Route berechnet", en: "New route calculated"),
        ]),
    ]

    static var allClips: [CustomVoiceClip] { groups.flatMap(\.clips) }

    private static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("voice_clips", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func url(_ key: String) -> URL { directory.appendingPathComponent("\(key).wav") }
    static func exists(_ key: String) -> Bool { FileManager.default.fileExists(atPath: url(key).path) }
    static func delete(_ key: String) { try? FileManager.default.removeItem(at: url(key)) }
    static func deleteAll() { allClips.forEach { delete($0.key) } }
    static var recordedCount: Int { allClips.filter { exists($0.key) }.count }

    /** Dateien für die Bausteine; nil, wenn auch nur einer fehlt (dann spricht die normale Stimme). */
    static func urls(_ keys: [String]) -> [URL]? {
        guard !keys.isEmpty else { return nil }
        var result: [URL] = []
        for key in keys {
            guard exists(key) else { return nil }
            result.append(url(key))
        }
        return result
    }

    // MARK: Bausteine für eine Ansage

    /** Baustein für die Entfernung („In 500 Metern“); nil = keiner passend (z. B. 2,5 km). */
    static func distanceKey(_ meters: Double) -> String? {
        if meters < 1000 {
            let hundreds = Int((meters / 100).rounded()) * 100
            return hundreds >= 100 ? "dist.\(hundreds)" : nil
        }
        switch Int(meters.rounded()) {
        case 1000: return "dist.1000"
        case 1500: return "dist.1500"
        case 2000: return "dist.2000"
        default: return nil
        }
    }

    /** Baustein für die Aktion eines Schritts; nil = keiner (z. B. „losfahren“). */
    static func actionKey(type: String, modifier: String?, exit: Int?) -> String? {
        let left = modifier?.contains("left") ?? false
        let right = modifier?.contains("right") ?? false
        switch type {
        case "arrive": return "act.arrive"
        case "depart": return nil
        case "roundabout", "rotary": return "act.round\(min(max(exit ?? 1, 1), 4))"
        case "off ramp": return "act.exit"
        case "merge": return "act.merge"
        case "fork": return left ? "act.keep_left" : (right ? "act.keep_right" : "act.straight")
        default:
            if modifier == "uturn" { return "act.uturn" }
            switch modifier {
            case "slight left": return "act.slight_left"
            case "slight right": return "act.slight_right"
            case "sharp left": return "act.sharp_left"
            case "sharp right": return "act.sharp_right"
            case "left": return "act.left"
            case "right": return "act.right"
            default: return "act.straight"
            }
        }
    }
}

/**
 * Nimmt einen Baustein auf (16 bit, 22 kHz, mono) und schneidet Stille am Anfang und Ende ab, damit die
 * Bausteine später ohne Lücken aneinanderpassen.
 */
final class ClipRecorder {
    private var recorder: AVAudioRecorder?
    private var currentKey: String?
    private let temp = FileManager.default.temporaryDirectory.appendingPathComponent("voice_recording.wav")

    var isRecording: Bool { recorder?.isRecording ?? false }

    /** Startet die Aufnahme; [completion] meldet false, wenn das Mikrofon nicht erlaubt ist oder nicht startet. */
    func start(key: String, completion: @escaping (Bool) -> Void) {
        let session = AVAudioSession.sharedInstance()
        session.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self, granted else { completion(false); return }
                do {
                    try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                    try session.setActive(true)
                    let settings: [String: Any] = [
                        AVFormatIDKey: Int(kAudioFormatLinearPCM),
                        AVSampleRateKey: 22050,
                        AVNumberOfChannelsKey: 1,
                        AVLinearPCMBitDepthKey: 16,
                        AVLinearPCMIsFloatKey: false,
                        AVLinearPCMIsBigEndianKey: false,
                    ]
                    try? FileManager.default.removeItem(at: self.temp)
                    let recorder = try AVAudioRecorder(url: self.temp, settings: settings)
                    guard recorder.record() else { completion(false); return }
                    self.recorder = recorder
                    self.currentKey = key
                    completion(true)
                } catch {
                    completion(false)
                }
            }
        }
    }

    /** Beendet die Aufnahme und legt sie als Baustein ab; false = nichts Brauchbares aufgenommen. */
    @discardableResult
    func finish() -> Bool {
        guard let recorder = recorder, let key = currentKey else { return false }
        recorder.stop()
        self.recorder = nil
        currentKey = nil
        restoreSession()
        guard Self.trimSilence(at: temp), let size = try? FileManager.default.attributesOfItem(atPath: temp.path)[.size] as? Int, size > 2000 else {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
        let target = CustomVoiceStore.url(key)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: temp, to: target)
            return true
        } catch {
            return false
        }
    }

    func cancel() {
        recorder?.stop()
        recorder = nil
        currentKey = nil
        try? FileManager.default.removeItem(at: temp)
        restoreSession()
    }

    private func restoreSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    /** Schneidet leise Stellen vorn/hinten ab (Schwelle 2 %, 40 ms Rand). false = ganz still. */
    private static func trimSilence(at url: URL) -> Bool {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil, let channel = buffer.floatChannelData?[0] else { return false }
        let count = Int(buffer.frameLength)
        let threshold: Float = 0.02
        guard let first = (0..<count).first(where: { abs(channel[$0]) > threshold }),
              let last = (0..<count).reversed().first(where: { abs(channel[$0]) > threshold }) else { return false }
        let margin = Int(file.processingFormat.sampleRate * 0.04)
        let start = max(0, first - margin)
        let end = min(count - 1, last + margin)
        let length = end - start + 1
        guard let trimmed = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(length)),
              let target = trimmed.floatChannelData?[0] else { return false }
        for i in 0..<length { target[i] = channel[start + i] }
        trimmed.frameLength = AVAudioFrameCount(length)
        let settings = file.fileFormat.settings
        let output = url.deletingLastPathComponent().appendingPathComponent("voice_trimmed.wav")
        try? FileManager.default.removeItem(at: output)
        do {
            // Eigener Block: die Datei wird erst beim Verlassen geschlossen (Kopfdaten), dann erst verschieben.
            do {
                let outFile = try AVAudioFile(forWriting: output, settings: settings)
                try outFile.write(from: trimmed)
            }
            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: output, to: url)
            return true
        } catch {
            return false
        }
    }
}
