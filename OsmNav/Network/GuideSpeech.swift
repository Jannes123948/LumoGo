import Foundation

/**
 * Schreibt eine Geschichte so um, dass die Apple-Stimmen sie flüssig lesen. Nur für die Ausgabe — angezeigt wird
 * der normale Text. „Im 19. Jahrhundert“ klang wie ein Satzende, „1842–1845“ und „Friedrich II.“ wurden falsch gelesen.
 */
enum GuideSpeech {

    static func spoken(_ text: String, english: Bool) -> String {
        var result = text
        for (pattern, template) in common + (english ? englishRules : germanRules) {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        if !english {
            result = rulers(result)
            result = ordinals(result)
            result = years(result)
        }
        result = result.replacingOccurrences(of: #"\s+([,.;:!?])"#, with: "$1", options: .regularExpression)
        return result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private static let common: [(String, String)] = [
        (#"[„“”"»«‚‘*#_]"#, ""),
    ]
    private static let germanRules: [(String, String)] = [
        // Tausenderpunkte: „12.500“ → „12500“ (zweimal für Millionen).
        (#"(\d)\.(\d{3})(?!\d)"#, "$1$2"), (#"(\d)\.(\d{3})(?!\d)"#, "$1$2"),
        (#"(\d{4})\s?/\s?(\d{2,4})(?!\d)"#, "$1 $2"),
        (#"(\d)\s*[–—-]\s*(\d)"#, "$1 bis $2"),
        (#"\s[–—]\s"#, ", "), (#"\s?\bkm/h\b"#, " Kilometer pro Stunde"),
        (#"\bund/oder\b"#, "und oder"), (#"(\p{L})\s?/\s?(\p{L})"#, "$1, $2"),
        (#"\s?°\s?C\b"#, " Grad Celsius"), (#"\s?°"#, " Grad"), (#"\s?%"#, " Prozent"), (#"\s?€"#, " Euro"),
        (#"\s?&\s?"#, " und "), (#"§\s?"#, "Paragraf "), (#"†\s?"#, "gestorben "),
        (#"(\d) cm\b"#, "$1 Zentimeter"), (#"(\d) mm\b"#, "$1 Millimeter"), (#"(\d) kW\b"#, "$1 Kilowatt"),
        (#"(\d) MW\b"#, "$1 Megawatt"), (#"(\d) t\b"#, "$1 Tonnen"),
    ]
    private static let englishRules: [(String, String)] = [
        (#"(\d)\s*[–—-]\s*(\d)"#, "$1 to $2"), (#"\s?%"#, " percent"), (#"\s?&\s?"#, " and "), (#"\s?°\s?C\b"#, " degrees Celsius"),
    ]

    // MARK: - Zahlwörter

    private static let small = ["", "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf",
                                "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn", "achtzehn", "neunzehn"]
    private static let tens = ["", "", "zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig", "achtzig", "neunzig"]

    /** 1…99 als Wort. */
    static func number(_ n: Int) -> String {
        guard n > 19, n < 100 else { return small.indices.contains(n) ? small[n] : String(n) }
        let unit = n % 10
        return (unit == 0 ? "" : (unit == 1 ? "ein" : small[unit]) + "und") + tens[n / 10]
    }

    /** 1…99 als Ordnungszahl ohne Endung: „erst“, „siebt“, „neunzehnt“, „einundzwanzigst“. */
    static func ordinal(_ n: Int) -> String {
        switch n {
        case 1: return "erst"
        case 3: return "dritt"
        case 7: return "siebt"
        case 8: return "acht"
        default: return number(n) + (n < 20 ? "t" : "st")
        }
    }

    /** „1842“ → „achtzehnhundert zweiundvierzig“, auch „1920er“. Maße und Mengen bleiben Zahlen. */
    private static func years(_ text: String) -> String {
        let unit = "Meter|Kilometer|Zentimeter|Millimeter|Hektar|Quadrat|Kubik|Tonnen|Euro|Mark|Einwohner|Kilowatt|Megawatt|Grad|Prozent|Millionen|Milliarden"
        return replace(text, #"(?<![\d,.])(1[1-9])(\d\d)(?!\d|[.,]\d|\s(?:"# + unit + "))") { groups in
            let rest = Int(groups[2]) ?? 0
            return number(Int(groups[1]) ?? 0) + "hundert" + (rest == 0 ? "" : " " + number(rest))
        }
    }

    private static let months = "Januar|Februar|März|April|Mai|Juni|Juli|August|September|Oktober|November|Dezember"

    /** „im 19. Jahrhundert“ → „im neunzehnten Jahrhundert“, „der 7. Juli“ → „der siebte Juli“. */
    private static func ordinals(_ text: String) -> String {
        let nouns = "Jahrhundert|Jahrtausend|Lebensjahr|Hälfte|Viertel|Stock|Mal|" + months
        // Erster Teil von „vom 12. bis 14. Jahrhundert“, „im 17. und 18. Jahrhundert“.
        let result = replace(text, #"\b(\d{1,2})\.(?=\s(?:bis|und|oder)\s(?:zum\s|ins\s)?\d{1,2}\.\s(?:"# + nouns + "))") { ordinal(Int($0[1]) ?? 0) + "en" }
        return replace(result, #"\b(?:((?i:das|die|der))\s)?(\d{1,2})\.\s(?=("# + nouns + "))") { groups in
            let article = groups[1].lowercased()
            // „in der 2. Hälfte“ ist Dativ, „der 7. Juli“ nicht.
            let nominative = article == "das" || article == "die" || article == "der" && (groups[3] == "Stock" || months.contains(groups[3]))
            let start = groups[1].isEmpty ? "" : groups[1] + " "
            return start + ordinal(Int(groups[2]) ?? 0) + (nominative ? "e " : "en ")
        }
    }

    private static let roman = ["I": 1, "II": 2, "III": 3, "IV": 4, "V": 5, "VI": 6, "VII": 7, "VIII": 8, "IX": 9, "X": 10, "XI": 11,
                                "XII": 12, "XIII": 13, "XIV": 14, "XV": 15, "XVI": 16, "XVII": 17, "XVIII": 18, "XIX": 19, "XX": 20,
                                "XXI": 21, "XXII": 22, "XXIII": 23]
    private static let women = "Katharina|Elisabeth|Margarethe|Maria|Anna|Sophia"
    private static let men = "Friedrich|Wilhelm|Karl|Ludwig|Heinrich|Otto|Konrad|Johann|Johannes|Georg|August|Ernst|Albrecht|Leopold|Maximilian|"
        + "Rudolf|Franz|Joseph|Josef|Philipp|Christian|Gustav|Adolf|Adolph|Ferdinand|Napoleon|Pius|Innozenz|Clemens|Gregor|Paul|Benedikt|"
        + "Urban|Leo|Alexander|Nikolaus|Eberhard|Ulrich|Christoph|Bernhard|Hermann|Dietrich|Moritz|Sigismund|Wenzel|Adalbert|Berthold|"
        + "Gebhard|Günther|Robert|Richard|Eduard|Peter|Viktor|Waldemar|Erich|Balduin|Gerhard|Engelbert|Reinhard|Simon|Stephan|"
        + "Bonifatius|Coelestin|Eugen|Lothar|Boleslaw|Kasimir|Magnus|Barnim|Bogislaw|Joachim"

    /** „Friedrich II.“ → „Friedrich der Zweite“, „unter Kaiser Karl V.“ → „unter Kaiser Karl dem Fünften“, „im II. Weltkrieg“. */
    private static func rulers(_ text: String) -> String {
        let wars = replace(text, #"\b(?:([Dd]er)\s)?(I{1,2})\.\s(?=Weltkrieg)"#) { groups in
            let start = groups[1].isEmpty ? "" : groups[1] + " "
            return start + capital(ordinal(groups[2].count)) + (start.isEmpty ? "en " : "e ")
        }
        let titles = "König|Kaiser|Kurfürst|Kurfürsten|Herzog|Graf|Grafen|Fürst|Fürsten|Markgraf|Markgrafen|Landgraf|Landgrafen|Pfalzgraf|"
            + "Pfalzgrafen|Großherzog|Papst|Bischof|Erzbischof|Abt|Zar|Zarin|Kaiserin|Königin|Herzogin"
        let numerals = roman.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        let before = #"(\b(?i:unter|von|vom|mit|bei|nach|zu|zum|zur|dem|der|seit|durch|für|gegen|den|des)\s(?:(?:"# + titles + #")\s)?)?"#
        let names = men + "|" + women
        let name = #"\b((?:(?:"# + names + #")\s)*)("# + names + #")(s?)\s("#
        let pattern = before + name + numerals + #")(?![\p{L}\d])(\.?)(\s*)(?=(.?))"#
        return replace(wars, pattern) { groups in
            guard let value = roman[groups[5]] else { return groups[0] }
            let word = groups[1].components(separatedBy: " ").first?.lowercased() ?? ""
            let woman = women.components(separatedBy: "|").contains(groups[3])
            let title: String
            if !groups[4].isEmpty || word == "des" {
                title = woman ? "der " + capital(ordinal(value)) + "en" : "des " + capital(ordinal(value)) + "en"
            } else if ["durch", "für", "gegen", "den"].contains(word) {
                title = woman ? "die " + capital(ordinal(value)) + "e" : "den " + capital(ordinal(value)) + "en"
            } else if !word.isEmpty, word != "der" || woman {
                title = (woman ? "der " : "dem ") + capital(ordinal(value)) + "en"
            } else {
                title = (woman ? "die " : "der ") + capital(ordinal(value)) + "e"
            }
            // Punkt behalten, wenn dort auch der Satz endet (nicht bei „Friedrichs II. Truppen“).
            let next = groups[8].first
            let sentenceEnd = !groups[6].isEmpty && (next == nil || groups[4].isEmpty && next?.isUppercase == true)
            let name = groups[1...4].joined()
            return name + " " + title + (sentenceEnd ? "." : "") + groups[7]
        }
    }

    private static func capital(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst() }

    /** Ersetzt jeden Treffer durch das Ergebnis von [make] (Gruppe 0 = ganzer Treffer, fehlende Gruppen = ""). */
    private static func replace(_ text: String, _ pattern: String, _ make: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let source = text as NSString
        var result = "", position = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let groups = (0..<match.numberOfRanges).map { index -> String in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            result += source.substring(with: NSRange(location: position, length: match.range.location - position)) + make(groups)
            position = match.range.location + match.range.length
        }
        return result + source.substring(from: position)
    }
}
