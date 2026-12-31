import Foundation

/** Themen des Reiseführers — jedes einzeln abschaltbar. */
enum GuideCategory: String, CaseIterable, Codable, Identifiable {
    case village, city, river, canal, castle, church, lake, mountain, museum, sight, bridge
    var id: String { rawValue }

    var label: String {
        switch self {
        case .village: return L("Dörfer & Ortsteile")
        case .city: return L("Städte")
        case .river: return L("Flüsse")
        case .canal: return L("Kanäle")
        case .castle: return L("Burgen & Schlösser")
        case .church: return L("Kirchen & Klöster")
        case .lake: return L("Seen & Talsperren")
        case .mountain: return L("Berge")
        case .museum: return L("Museen")
        case .sight: return L("Sehenswürdigkeiten")
        case .bridge: return L("Brücken & Türme")
        }
    }

    var symbol: String {
        switch self {
        case .village: return "house.fill"
        case .city: return "building.2.fill"
        case .river: return "water.waves"
        case .canal: return "ferry.fill"
        case .castle: return "crown.fill"
        case .church: return "bell.fill"
        case .lake: return "drop.fill"
        case .mountain: return "mountain.2.fill"
        case .museum: return "building.columns.fill"
        case .sight: return "star.fill"
        case .bridge: return "arrow.up.and.down.and.arrow.left.and.right"
        }
    }

    var colorHex: UInt32 {
        switch self {
        case .village: return 0x2E7D32
        case .city: return 0x455A64
        case .river: return 0x1565C0
        case .canal: return 0x00838F
        case .castle: return 0x6A35C9
        case .church: return 0x795548
        case .lake: return 0x0277BD
        case .mountain: return 0x5D4037
        case .museum: return 0xAD1457
        case .sight: return 0xF57C00
        case .bridge: return 0x546E7A
        }
    }

    var isWater: Bool { self == .river || self == .canal }

    /** Aus den OSM-Tags; nil = kein Thema des Reiseführers. */
    init?(tags: [String: String]) {
        if let waterway = tags["waterway"] {
            self = waterway == "canal" ? .canal : .river
            return
        }
        switch tags["place"] {
        case "city", "town": self = .city; return
        case "village", "hamlet", "suburb": self = .village; return
        default: break
        }
        switch tags["historic"] {
        case "castle", "palace", "manor", "fort", "city_gate": self = .castle; return
        case "monastery": self = .church; return
        case "ruins": self = tags["amenity"] == nil ? .castle : .church; return
        default: break
        }
        if ["place_of_worship", "monastery"].contains(tags["amenity"] ?? "") { self = .church; return }
        if tags["tourism"] == "museum" { self = .museum; return }
        if tags["natural"] == "peak" { self = .mountain; return }
        if tags["man_made"] != nil { self = .bridge; return }
        if tags["natural"] == "water", tags["tourism"] == nil {
            // Flussflächen haben ihre Geschichte schon über den Verlauf.
            if ["river", "canal", "stream", "fountain"].contains(tags["water"] ?? "") || tags["amenity"] == "fountain" { return nil }
            self = .lake
            return
        }
        if tags["tourism"] != nil || tags["historic"] != nil || tags["natural"] == "cave_entrance" { self = .sight; return }
        return nil
    }
}

enum GuideLength: String, CaseIterable, Identifiable {
    case short, medium, long
    var id: String { rawValue }
    var label: String {
        switch self {
        case .short: return L("Kurz")
        case .medium: return L("Mittel")
        case .long: return L("Ausführlich")
        }
    }
    /** Sätze der Einleitung und Zeichen der Geschichte (≈ 14 Zeichen je Sekunde). */
    var introSentences: Int { self == .short ? 1 : 2 }
    var storyCharacters: Int { self == .short ? 220 : (self == .medium ? 550 : 1200) }
}

/**
 * Macht aus einem Wikipedia-Artikel eine kurze Geschichte zum Vorlesen: ein, zwei Sätze Einleitung,
 * dann der spannendste Abschnitt (Sage/Legende vor Geschichte, Name, Verlauf …), gekürzt auf ganze Sätze.
 */
enum GuideText {

    struct Section { let heading: String; let text: String }

    /** Reintext-Extrakt (`exsectionformat=wiki`) → Einleitung + Abschnitte; Unterabschnitte zählen auch zum Oberabschnitt. */
    static func parse(_ extract: String) -> (intro: String, sections: [Section]) {
        var intro: [String] = []
        var open: [(level: Int, heading: String, lines: [String], order: Int)] = []
        var done: [(order: Int, section: Section)] = []
        var order = 0
        func close(downTo level: Int) {
            while let last = open.last, last.level >= level {
                done.append((last.order, Section(heading: last.heading, text: last.lines.joined(separator: "\n"))))
                open.removeLast()
            }
        }
        for line in extract.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("=="), trimmed.hasSuffix("=="), trimmed.count > 4 {
                let level = trimmed.prefix { $0 == "=" }.count
                close(downTo: level)
                open.append((level, trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "= ")), [], order))
                order += 1
            } else if !trimmed.isEmpty {
                if open.isEmpty { intro.append(trimmed) }
                for i in open.indices { open[i].lines.append(trimmed) }
            }
        }
        close(downTo: 0)
        return (intro.joined(separator: "\n"), done.sorted { $0.order < $1.order }.map(\.section))
    }

    private static let legend = #"\bsagen?\b|sagenhaft|legende|mythos|volksmund|\blegends?\b|folklore"#
    private static let history = #"geschichte|historisch|history|\bbau und\b"#
    private static let name = #"^name\b|namens|etymolog|^names?\b|toponymy"#
    private static let excluded = #"einwohner|eingemeindung|literatur|einzelnachweise|weblinks|politik|demograph|population|references|external"#

    private static func patterns(_ category: GuideCategory) -> [String] {
        switch category {
        case .village, .city, .castle, .church: return [legend, history, name]
        case .river, .canal, .lake: return [legend, history, name, #"verlauf|flusslauf|course|entstehung"#]
        case .mountain: return [legend, history, name, #"beschreibung|geologie|description|geology"#]
        case .museum, .sight, .bridge: return [legend, history, #"beschreibung|ausstellung|architektur|description|exhibit"#]
        }
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /** Einleitung und Geschichte als Sätze; nil = der Artikel gibt nichts Erzählbares her. */
    static func story(_ extract: String, category: GuideCategory, length: GuideLength, english: Bool) -> (intro: [String], story: [String])? {
        let (introText, sections) = parse(extract)
        let intro = Array(sentences(introText, english: english).prefix(length.introSentences))
        var story: [String] = []
        search: for pattern in patterns(category) {
            for section in sections where matches(section.heading, pattern) && !matches(section.heading, excluded) {
                let all = sentences(section.text, english: english)
                guard all.reduce(0, { $0 + $1.count }) >= 80 else { continue }
                var used = 0
                for sentence in all {
                    if used > 0, used + sentence.count > length.storyCharacters { break }
                    story.append(sentence)
                    used += sentence.count
                }
                break search
            }
        }
        // Ohne passenden Abschnitt erzählt die (oft längere) Einleitung weiter.
        if story.isEmpty {
            var used = 0
            for sentence in sentences(introText, english: english).dropFirst(intro.count) {
                if used + sentence.count > length.storyCharacters { break }
                story.append(sentence)
                used += sentence.count
            }
        }
        guard !intro.isEmpty || !story.isEmpty else { return nil }
        return (intro, story)
    }

    // MARK: - Aufräumen für die Stimme

    private static let german: [(String, String)] = [
        (#"\bu\.\s?a\."#, "unter anderem"), (#"\bz\.\s?B\."#, "zum Beispiel"), (#"\bd\.\s?h\."#, "das heißt"),
        (#"\bz\.\s?T\."#, "zum Teil"), (#"\bv\.\s?Chr\."#, "vor Christus"), (#"\bn\.\s?Chr\."#, "nach Christus"),
        (#"\bJhs?\."#, "Jahrhundert"), (#"\bJhd\."#, "Jahrhundert"), (#"\bca\."#, "circa"), (#"\bbzw\."#, "beziehungsweise"),
        (#"\busw\."#, "und so weiter"), (#"\betc\."#, "und so weiter"), (#"\bsog\."#, "sogenannte"), (#"\binkl\."#, "inklusive"),
        (#"\bggf\."#, "gegebenenfalls"), (#"\bMio\."#, "Millionen"), (#"\bMrd\."#, "Milliarden"), (#"\bNr\."#, "Nummer"),
        (#"\bDr\."#, "Doktor"), (#"\bProf\."#, "Professor"), (#"\b[Hh]l\."#, "heiligen"), (#"\bSt\. "#, "Sankt "),
        (#"\bgeb\."#, "geboren"), (#"\bgest\."#, "gestorben"), (#"\burspr\."#, "ursprünglich"),
        (#"\bv\.\s?a\."#, "vor allem"), (#"\bi\.\s?d\.\s?R\."#, "in der Regel"), (#"\bvgl\."#, "vergleiche"), (#"\behem\."#, "ehemals"),
        (#"\binsb(es)?\."#, "insbesondere"), (#"\b[Ee]v(ang)?\.(-luth\.)?(?=\s\p{Lu})"#, "evangelische"), (#"\b[Kk]ath\.(?=\s\p{Lu})"#, "katholische"),
        (#"\blat\."#, "lateinisch"), (#"\bmhd\."#, "mittelhochdeutsch"), (#"\bahd\."#, "althochdeutsch"), (#"\bTsd\."#, "Tausend"),
        (#"\b(nörd|süd|öst|west)l\."#, "$1lich"), (#"\bmax\."#, "maximal"), (#"\bmind\."#, "mindestens"),
        (#"\s*(m )?ü\.\s?(NHN|NN|M\.|MSL)"#, " Meter über dem Meer"),
        (#"m³/s"#, "Kubikmeter pro Sekunde"), (#"km²"#, "Quadratkilometer"), (#"m²"#, "Quadratmeter"), (#"(\d) ha\b"#, "$1 Hektar"),
        (#"(\d) km\b"#, "$1 Kilometer"), (#"(\d) m\b"#, "$1 Meter"),
    ]
    private static let englishRules: [(String, String)] = [
        (#"\bc\. ?(\d)"#, "circa $1"), (#"\bca\."#, "circa"), (#"\bSt\. "#, "Saint "), (#"\be\.\s?g\."#, "for example"), (#"\bi\.\s?e\."#, "that is"),
        (#"\bDr\."#, "Doctor"), (#"km²|\bkm2\b"#, "square kilometres"), (#"m³/s"#, "cubic metres per second"), (#"(\d) km\b"#, "$1 kilometres"), (#"(\d) m\b"#, "$1 metres"),
    ]

    static func clean(_ text: String, english: Bool) -> String {
        var result = text
        // Klammern (Aussprache, Jahreszahlen, Koordinaten) liest niemand gern vor; verschachtelt → mehrmals.
        for _ in 0..<4 {
            let next = result.replacingOccurrences(of: #"\s*\([^()]*\)|\s*\[[^\[\]]*\]"#, with: "", options: .regularExpression)
            if next == result { break }
            result = next
        }
        for (pattern, template) in english ? englishRules : german {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        result = result.replacingOccurrences(of: #"\s+([,.;:])"#, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: #",\s*,"#, with: ",", options: .regularExpression)
        return result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /** Ganze, vorlesbare Sätze: keine Listen, keine Bruchstücke, keine Formeln. */
    static func sentences(_ text: String, english: Bool) -> [String] {
        text.components(separatedBy: "\n").flatMap { line -> [String] in
            guard !line.contains("\\displaystyle") else { return [] }
            return split(clean(line, english: english))
        }
        .filter { $0.count >= 25 && $0.count <= 420 }
    }

    /** Trennt an . ! ? — aber nicht nach Ordnungszahlen („7. Juli“, „19. Jahrhundert“) und Initialen („J. S. Bach“). */
    static func split(_ text: String) -> [String] {
        let chars = Array(text)
        var result: [String] = [], start = 0, i = 0
        while i < chars.count {
            guard ".!?".contains(chars[i]) else { i += 1; continue }
            var end = i
            while end + 1 < chars.count, "“”\"»«'’".contains(chars[end + 1]) { end += 1 }
            let atEnd = end + 1 >= chars.count
            guard atEnd || chars[end + 1] == " " else { i += 1; continue }
            if chars[i] == ".", !atEnd {
                var w = i
                while w > start, !" (-–/„\"".contains(chars[w - 1]) { w -= 1 }
                let word = chars[w..<i]
                let ordinal = !word.isEmpty && word.count <= 2 && word.allSatisfy(\.isNumber)
                let initial = word.count == 1 && word.first?.isLetter == true
                let next = chars[min(end + 2, chars.count - 1)]
                if ordinal || initial || next.isLowercase { i += 1; continue }
            }
            result.append(String(chars[start...end]).trimmingCharacters(in: .whitespaces))
            start = end + 1
            i = end + 1
        }
        // Rest ohne Satzzeichen (Listeneintrag, Überschrift) fällt weg.
        return result.filter { !$0.isEmpty }
    }

    // MARK: - Einstieg

    enum Side: Equatable { case ahead, left, right, here, crossing }

    /** Artikel aus dem Anfang des Wikipedia-Textes: „Der Neckar ist …“ → der. */
    static func article(name: String, intro: String) -> String? {
        for word in ["Der", "Die", "Das"] where intro.hasPrefix("\(word) \(name)") { return word.lowercased() }
        return nil
    }

    /** „Gleich überquerst du den Neckar.“, „Rechts von dir liegt Burg Eltz.“ */
    static func opening(name: String, category: GuideCategory, side: Side, intro: String, english: Bool) -> String {
        if english {
            switch side {
            case .crossing: return "You are about to cross the \(name)."
            case .ahead: return "Coming up: \(name)."
            case .left: return "On your left: \(name)."
            case .right: return "On your right: \(name)."
            case .here: return "You are at \(name)."
            }
        }
        let article = article(name: name, intro: intro)
        let subject = article.map { "\($0) \(name)" } ?? name
        let verb = category.isWater ? "fließt" : "liegt"
        switch side {
        case .crossing:
            if let article { return "Gleich überquerst du \(article == "der" ? "den" : article) \(name)." }
            return category == .canal ? "Gleich überquerst du einen Kanal: \(name)." : "Gleich überquerst du einen Fluss: \(name)."
        case .ahead: return "Vor dir \(verb) \(subject)."
        case .left: return "Links von dir \(verb) \(subject)."
        case .right: return "Rechts von dir \(verb) \(subject)."
        case .here:
            if category == .village || category == .city { return "Du bist gerade in \(name)." }
            return "Ganz in deiner Nähe \(verb) \(subject)."
        }
    }

    /** Überleitung zur Geschichte; wechselt, damit es nicht immer gleich klingt. */
    static func bridge(_ number: Int, english: Bool) -> String {
        let lines = english ? ["And here is the story:", "A look into the past:", "This is how it went:"]
                            : ["Und jetzt die Geschichte dazu:", "Ein Blick in die Vergangenheit:", "Und das steckt dahinter:"]
        return lines[abs(number) % lines.count]
    }
}
