import Foundation

public enum SpeechTextFormatter {
    private static let spellOutLock = NSLock()
    private static let spellOutFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .spellOut
        return formatter
    }()

    public static func spokenText(from markdown: String) -> String {
        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }

        // 1. Replace complete fenced code blocks with a brief spoken note.
        var working = replaceCompleteCodeFences(in: markdown)

        // 2. Process line by line for headings, tables, blockquotes, lists, and horizontal rules.
        let rawLines = working.components(separatedBy: .newlines)
        var cleanedLines: [String] = []
        cleanedLines.reserveCapacity(rawLines.count)

        for rawLine in rawLines {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                cleanedLines.append("")
                continue
            }

            if isThematicBreak(line) || isTableSeparator(line) {
                continue
            }

            // Strip blockquote markers (`> `)
            while line.hasPrefix(">") {
                line.removeFirst()
                line = line.trimmingCharacters(in: .whitespaces)
            }

            // Strip ATX headings (`### Heading`)
            if let headingText = stripHeadingHashes(line) {
                let cleanHeading = cleanInlineMarkdown(headingText)
                if !cleanHeading.isEmpty {
                    cleanedLines.append(ensureSentenceEnding(cleanHeading))
                }
                continue
            }

            // Table row (`| col1 | col2 |`)
            if line.contains("|") && (line.hasPrefix("|") || line.filter({ $0 == "|" }).count >= 2) {
                let cells = line
                    .split(separator: "|")
                    .map { cleanInlineMarkdown(String($0).trimmingCharacters(in: .whitespaces)) }
                    .filter { !$0.isEmpty }
                if !cells.isEmpty {
                    cleanedLines.append(ensureSentenceEnding(cells.joined(separator: ", ")))
                }
                continue
            }

            // Bullet list prefix (`- `, `* `, `+ `, `• `, `1. `)
            let (strippedLine, isListItem) = stripListPrefix(line)

            let inlineCleaned = cleanInlineMarkdown(strippedLine)
            if !inlineCleaned.isEmpty {
                cleanedLines.append(isListItem ? ensureSentenceEnding(inlineCleaned) : inlineCleaned)
            }
        }

        working = collapseLinesToSpokenParagraphs(cleanedLines)
        return normalizeForNeuralTTS(working)
    }

    public static func spokenSummary(from markdown: String, maxCharacters: Int = 210) -> String {
        let fullSpoken = spokenText(from: markdown)
        guard !fullSpoken.isEmpty else { return "" }
        if fullSpoken.count <= maxCharacters {
            return fullSpoken
        }

        if let listSummary = summarizeListReply(from: markdown) {
            return normalizeForNeuralTTS(listSummary)
        }

        let sentences = splitSentences(fullSpoken)
        var summary = ""
        for sentence in sentences {
            if summary.isEmpty {
                summary = sentence
            } else if summary.count + 1 + sentence.count <= maxCharacters {
                summary += " " + sentence
            } else {
                break
            }
        }

        if summary.isEmpty {
            summary = fullSpoken
        }

        if summary.count > maxCharacters {
            summary = clipCleanlyForSpeech(summary, maxLength: maxCharacters)
        }

        if fullSpoken.count > summary.count + 45 {
            summary = ensureSentenceEnding(summary) + " The full details are in the chat."
        }
        return normalizeForNeuralTTS(summary)
    }

    private static func summarizeListReply(from markdown: String) -> String? {
        let withoutFences = replaceCompleteCodeFences(in: markdown)
        let rawLines = withoutFences.components(separatedBy: .newlines)

        var introCandidate: String?
        var itemNames: [String] = []
        var sawList = false

        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || isThematicBreak(line) || isTableSeparator(line) {
                continue
            }

            let (stripped, isListItem) = stripListPrefix(line)
            if isListItem {
                sawList = true
                if let lead = extractListItemHeadline(from: stripped) {
                    itemNames.append(lead)
                }
            } else if !sawList && introCandidate == nil {
                var candidate = line
                while candidate.hasPrefix(">") {
                    candidate.removeFirst()
                    candidate = candidate.trimmingCharacters(in: .whitespaces)
                }
                if let heading = stripHeadingHashes(candidate) {
                    candidate = heading
                }
                let cleaned = cleanInlineMarkdown(candidate)
                if !cleaned.isEmpty {
                    introCandidate = cleaned
                }
            }
        }

        guard itemNames.count >= 2 else { return nil }

        let topNames = Array(itemNames.prefix(3))
        let formattedNames: String
        if topNames.count == 2 {
            formattedNames = "\(topNames[0]) and \(topNames[1])"
        } else {
            formattedNames = "\(topNames[0]), \(topNames[1]), and \(topNames[2])"
        }

        if var intro = introCandidate {
            intro = intro.trimmingCharacters(in: CharacterSet(charactersIn: ".:; "))
            for suffix in [" that you can check on Apple Maps", " you can check on Apple Maps"] {
                if intro.lowercased().hasSuffix(suffix.lowercased()) {
                    intro = String(intro.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            if !intro.isEmpty && intro.count <= 110 {
                return "\(intro), including \(formattedNames). The full details are in the chat."
            }
        }

        return "I found \(itemNames.count) options, including \(formattedNames). The full details are in the chat."
    }

    private static func extractListItemHeadline(from itemText: String) -> String? {
        var text = itemText
        for separator in [" — ", " – ", " · ", " - ", ": "] {
            if let range = text.range(of: separator) {
                text = String(text[..<range.lowerBound])
                break
            }
        }
        let cleaned = cleanInlineMarkdown(text).trimmingCharacters(in: CharacterSet(charactersIn: ".,:; "))
        guard !cleaned.isEmpty, cleaned.count <= 45, !cleaned.allSatisfy(\.isNumber) else {
            return nil
        }
        return cleaned
    }

    private static let usStateNames: [String: String] = [
        "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas",
        "CA": "California", "CO": "Colorado", "CT": "Connecticut", "DE": "Delaware",
        "DC": "D.C.", "FL": "Florida", "GA": "Georgia", "HI": "Hawaii",
        "ID": "Idaho", "IL": "Illinois", "IN": "Indiana", "IA": "Iowa",
        "KS": "Kansas", "KY": "Kentucky", "LA": "Louisiana", "ME": "Maine",
        "MD": "Maryland", "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota",
        "MS": "Mississippi", "MO": "Missouri", "MT": "Montana", "NE": "Nebraska",
        "NV": "Nevada", "NH": "New Hampshire", "NJ": "New Jersey", "NM": "New Mexico",
        "NY": "New York", "NC": "North Carolina", "ND": "North Dakota", "OH": "Ohio",
        "OK": "Oklahoma", "OR": "Oregon", "PA": "Pennsylvania", "RI": "Rhode Island",
        "SC": "South Carolina", "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas",
        "UT": "Utah", "VT": "Vermont", "VA": "Virginia", "WA": "Washington",
        "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming"
    ]

    public static func normalizeForNeuralTTS(_ text: String) -> String {
        var s = text

        // 1. Strip North American phone numbers before numeric-range or integer expansion.
        s = replaceRegex(
            in: s,
            pattern: #"(?:\+?1[\s.-]?)?(?:\(\d{3}\)|\d{3})[\s.-]?\d{3}[\s.-]?\d{4}"#,
            template: ""
        )

        // 2. Expand menu arrows before stripping bracket symbols.
        s = replaceRegex(in: s, pattern: #"\s*(?:→|->|=>)\s*"#, template: ", then ")
        s = replaceRegex(in: s, pattern: #"(?<=\S)\s+>\s+(?=\S)"#, template: ", then ")

        // 3. Expand Latin abbreviations and common file extensions.
        s = replaceRegex(in: s, pattern: #"(?i)\be\.g\.,?"#, template: "for example,")
        s = replaceRegex(in: s, pattern: #"(?i)\bi\.e\.,?"#, template: "that is,")
        let extensionMap: [(String, String)] = [
            (#"(?i)(?<![a-z0-9])\.(?:jpe?g)\b"#, " JPEG"),
            (#"(?i)(?<![a-z0-9])\.png\b"#, " P N G"),
            (#"(?i)(?<![a-z0-9])\.pdf\b"#, " P D F"),
            (#"(?i)(?<![a-z0-9])\.heic\b"#, " H E I C"),
            (#"(?i)(?<![a-z0-9])\.mov\b"#, " M O V"),
            (#"(?i)(?<![a-z0-9])\.mp4\b"#, " M P four"),
            (#"(?i)(?<![a-z0-9])\.csv\b"#, " C S V"),
            (#"(?i)(?<![a-z0-9])\.zip\b"#, " zip"),
            (#"(?i)(?<![a-z0-9])\.txt\b"#, " text"),
            (#"(?i)(?<![a-z0-9])\.docx\b"#, " Word doc")
        ]
        for (pattern, spokenExt) in extensionMap {
            s = replaceRegex(in: s, pattern: pattern, template: spokenExt)
        }

        // 4. Expand clock times (`7:30 PM` -> `seven thirty P M`, `7:00 AM` -> `seven A M`).
        s = expandClockTimes(in: s)

        // 5. Expand temperatures (`59°F` / `1°C` -> `59 degrees` / `1 degree`).
        s = replaceSingularPluralRegex(
            in: s,
            pattern: #"(\d+(?:\.\d+)?)\s*°\s*[FC]\b"#,
            singular: "degree",
            plural: "degrees"
        )
        s = replaceSingularPluralRegex(
            in: s,
            pattern: #"(\d+(?:\.\d+)?)\s*°"#,
            singular: "degree",
            plural: "degrees"
        )
        s = s.replacingOccurrences(of: "°", with: " degrees")

        // 6. Expand percentages (`94%` -> `94 percent`).
        s = replaceRegex(in: s, pattern: #"(\d+(?:\.\d+)?)\s*%"#, template: "$1 percent")
        s = s.replacingOccurrences(of: "%", with: " percent")

        // 7. Expand currency (`$332.67` -> `332 dollars and 67 cents`, `$1` -> `1 dollar`).
        if let dollarCentRegex = try? NSRegularExpression(pattern: #"\$(\d+(?:,\d{3})*)\.(\d{2})\b"#) {
            let ns = s as NSString
            let matches = dollarCentRegex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let mutable = NSMutableString(string: s)
                for match in matches.reversed() {
                    let dollars = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
                    let cents = ns.substring(with: match.range(at: 2))
                    let dollarUnit = dollars == "1" ? "dollar" : "dollars"
                    let phrase: String
                    if cents == "00" {
                        phrase = "\(dollars) \(dollarUnit)"
                    } else if cents == "01" {
                        phrase = "\(dollars) \(dollarUnit) and 1 cent"
                    } else {
                        phrase = "\(dollars) \(dollarUnit) and \(cents) cents"
                    }
                    mutable.replaceCharacters(in: match.range, with: phrase)
                }
                s = mutable as String
            }
        }
        s = replaceSingularPluralUnit(in: s, pattern: #"\$(\d+(?:,\d{3})*)\b"#, singular: "dollar", plural: "dollars")

        // 8. Expand speed, weather, and everyday unit abbreviations.
        s = replaceRegex(in: s, pattern: #"(?i)\b(\d+(?:\.\d+)?)\s*mph\b"#, template: "$1 miles per hour")
        s = replaceRegex(in: s, pattern: #"(?i)\b(\d+(?:\.\d+)?)\s*(?:km/h|kph)\b"#, template: "$1 kilometers per hour")
        s = replaceRegex(in: s, pattern: #"\bUV\b"#, template: "U V")
        s = replaceRegex(in: s, pattern: #"(?i)\b(\d+(?:\.\d+)?)\s*mi\b"#, template: "$1 miles")
        s = replaceSingularPluralUnit(in: s, pattern: #"(?i)\b(\d+)\s*hrs?\b"#, singular: "hour", plural: "hours")
        s = replaceSingularPluralUnit(in: s, pattern: #"(?i)\b(\d+)\s*mins?\b"#, singular: "minute", plural: "minutes")
        s = replaceRegex(in: s, pattern: #"(?i)\b(\d+(?:\.\d+)?)\s*ft\b"#, template: "$1 feet")
        s = replaceRegex(in: s, pattern: #"(?i)\b(\d+(?:\.\d+)?)\s*lbs?\b"#, template: "$1 pounds")
        s = replaceRegex(in: s, pattern: #"(?i)\b(\d+(?:\.\d+)?)\s*oz\b"#, template: "$1 ounces")

        // 9. Expand numeric ranges (`6–8` -> `6 to 8`) without touching ISO dates or `I-35`.
        s = replaceRegex(in: s, pattern: #"(?<![\d-])\b(\d+)\s*[–-]\s*(\d+)\b(?![\d-])"#, template: "$1 to $2")
        s = replaceRegex(in: s, pattern: #"(?i)\b(\w+)/day\b"#, template: "$1 a day")
        s = replaceRegex(in: s, pattern: #"(?i)\b(\w+)/hr\b"#, template: "$1 an hour")
        s = replaceRegex(in: s, pattern: #"(?i)\b(\w+)/week\b"#, template: "$1 a week")

        // 10. Expand compass directionals immediately after street numbers (e.g. `110 E 2nd St` -> `110 East 2nd St`).
        if let dirRegex = try? NSRegularExpression(pattern: #"\b(\d+)\s+([NSEW])\b"#) {
            let ns = s as NSString
            let matches = dirRegex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let mutable = NSMutableString(string: s)
                for match in matches.reversed() {
                    let numStr = ns.substring(with: match.range(at: 1))
                    let dirChar = ns.substring(with: match.range(at: 2))
                    let expandedDir: String
                    switch dirChar {
                    case "N": expandedDir = "North"
                    case "S": expandedDir = "South"
                    case "E": expandedDir = "East"
                    case "W": expandedDir = "West"
                    default: expandedDir = dirChar
                    }
                    mutable.replaceCharacters(in: match.range, with: "\(numStr) \(expandedDir)")
                }
                s = mutable as String
            }
        }

        // 11. Expand street suffixes (`Ave`, `Blvd`, `St`, etc.) without breaking `St. Louis`.
        let suffixPatterns: [(String, String)] = [
            (#"\bAve\.?(?=[,\s.]|$)"#, "Avenue"),
            (#"\bBlvd\.?(?=[,\s.]|$)"#, "Boulevard"),
            (#"\bPkwy\.?(?=[,\s.]|$)"#, "Parkway"),
            (#"\bHwy\.?(?=[,\s.]|$)"#, "Highway"),
            (#"\bRd\.?(?=[,\s.]|$)"#, "Road"),
            (#"\bLn\.?(?=[,\s.]|$)"#, "Lane"),
            (#"\bCt\.?(?=[,\s.]|$)"#, "Court"),
            (#"(\b(?:\d+(?:st|nd|rd|th)|[A-Z][a-z]+)\s+)St\.?(?=[,\s.]|$)"#, "$1Street")
        ]
        for (pattern, template) in suffixPatterns {
            s = replaceRegex(in: s, pattern: pattern, template: template)
        }

        // 12. Expand uppercase two-letter US state codes after a comma (e.g. `, TX` -> `, Texas`).
        if let stateRegex = try? NSRegularExpression(pattern: #",\s*([A-Z]{2})(?=[,\s.;!?]|$)"#) {
            let ns = s as NSString
            let matches = stateRegex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let mutable = NSMutableString(string: s)
                for match in matches.reversed() {
                    let code = ns.substring(with: match.range(at: 1))
                    if let fullName = usStateNames[code] {
                        mutable.replaceCharacters(in: match.range, with: ", \(fullName)")
                    }
                }
                s = mutable as String
            }
        }

        // 13. Spell out ordinals (`2nd` -> `second`), decimals (`3.14` -> `three point one four`), years, and remaining integers.
        s = expandOrdinals(in: s)
        s = expandDecimals(in: s)
        s = expandYears(in: s)
        s = expandIntegers(in: s)

        let replacements: [(String, String)] = [
            ("⌘", "Command "),
            ("⇧", "Shift "),
            ("⌥", "Option "),
            ("⌃", "Control "),
            (" · ", ", "),
            ("·", ", "),
            (" — ", ", "),
            ("—", ", "),
            (" – ", ", "),
            ("–", ", "),
            (" & ", " and ")
        ]
        for (target, replacement) in replacements {
            s = s.replacingOccurrences(of: target, with: replacement)
        }
        for stray in ["[", "]", "{", "}", "<", ">", "^", "~", "|"] {
            s = s.replacingOccurrences(of: stray, with: "")
        }

        // 14. Tidy up punctuation & leftover commas after stripping phone numbers.
        s = s
            .replacingOccurrences(of: #"(,\s*){2,}"#, with: ", ", options: .regularExpression)
            .replacingOccurrences(of: #",\s*([.!?])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #":\s*([.!?])"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\.{2,}"#, with: ".", options: .regularExpression)
            .replacingOccurrences(of: #"!{2,}"#, with: "!", options: .regularExpression)
            .replacingOccurrences(of: #"\?{2,}"#, with: "?", options: .regularExpression)
            .replacingOccurrences(of: #",\s*$"#, with: "", options: .regularExpression)
        return collapseSpaces(s)
    }

    private static func spellOutInteger(_ value: Int) -> String {
        if value < 0 {
            if value == Int.min || abs(value) > 999_999_999 {
                return String(value)
            }
            return "minus " + spellOutInteger(abs(value))
        }
        guard value <= 999_999_999 else {
            return String(value)
        }
        spellOutLock.lock()
        let formatted = spellOutFormatter.string(from: NSNumber(value: value))
        spellOutLock.unlock()
        return formatted ?? String(value)
    }

    private static func spellOutOrdinal(_ value: Int) -> String {
        guard value > 0 && value <= 999_999_999 else {
            return spellOutInteger(value)
        }
        let cardinal = spellOutInteger(value)
        let irregulars: [String: String] = [
            "one": "first",
            "two": "second",
            "three": "third",
            "five": "fifth",
            "eight": "eighth",
            "nine": "ninth",
            "twelve": "twelfth"
        ]
        let splitIdx = cardinal.lastIndex(where: { $0 == " " || $0 == "-" })
        let prefix = splitIdx.map { String(cardinal[...$0]) } ?? ""
        let tail = splitIdx.map { String(cardinal[cardinal.index(after: $0)...]) } ?? cardinal

        let ordinalTail: String
        if let irregular = irregulars[tail] {
            ordinalTail = irregular
        } else if tail.hasSuffix("y") {
            ordinalTail = String(tail.dropLast()) + "ieth"
        } else {
            ordinalTail = tail + "th"
        }
        return prefix + ordinalTail
    }

    private static func spellOutYear(_ year: Int) -> String {
        if (2000...2009).contains(year) {
            return spellOutInteger(year)
        }
        if (2010...2099).contains(year) {
            return "twenty " + spellOutInteger(year - 2000)
        }
        if (1900...1999).contains(year) {
            let rem = year - 1900
            if rem == 0 {
                return "nineteen hundred"
            } else if rem < 10 {
                return "nineteen oh " + spellOutInteger(rem)
            } else {
                return "nineteen " + spellOutInteger(rem)
            }
        }
        return spellOutInteger(year)
    }

    private static func spellOutDecimal(integerPart: String, fractionalPart: String, isNegative: Bool) -> String {
        let cleanInt = integerPart.replacingOccurrences(of: ",", with: "")
        guard let intVal = Int(cleanInt), intVal <= 999_999_999 else {
            return (isNegative ? "-" : "") + integerPart + "." + fractionalPart
        }
        let digitNames = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
        let fracWords = fractionalPart.compactMap { ch -> String? in
            guard let digit = ch.wholeNumberValue, (0...9).contains(digit) else { return nil }
            return digitNames[digit]
        }
        guard fracWords.count == fractionalPart.count else {
            return (isNegative ? "-" : "") + integerPart + "." + fractionalPart
        }
        let intWords = spellOutInteger(intVal)
        let prefix = isNegative ? "minus " : ""
        return prefix + intWords + " point " + fracWords.joined(separator: " ")
    }

    private static func expandClockTimes(in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?i)\b(\d{1,2}):(\d{2})(?:\s*([ap])\.?(m)\.?)?\b"#) else {
            return text
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let hourStr = ns.substring(with: match.range(at: 1))
            let minStr = ns.substring(with: match.range(at: 2))
            guard let hour = Int(hourStr), let minute = Int(minStr),
                  (0...23).contains(hour), (0...59).contains(minute) else {
                continue
            }

            let meridiemRange = match.range(at: 3)
            let meridiemWords: String
            if meridiemRange.location != NSNotFound {
                let letter = ns.substring(with: meridiemRange).lowercased()
                meridiemWords = letter == "a" ? "A M" : "P M"
            } else {
                meridiemWords = ""
            }

            let hourWords = spellOutInteger(hour)
            let minWords: String
            if minute == 0 {
                minWords = meridiemWords.isEmpty ? "o'clock" : ""
            } else if minute < 10 {
                minWords = "oh " + spellOutInteger(minute)
            } else {
                minWords = spellOutInteger(minute)
            }

            let spoken = [hourWords, minWords, meridiemWords]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            mutable.replaceCharacters(in: match.range, with: spoken)
        }
        return mutable as String
    }

    private static func expandOrdinals(in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?i)\b(\d+)(?:st|nd|rd|th)\b"#) else {
            return text
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let numStr = ns.substring(with: match.range(at: 1))
            guard let value = Int(numStr), value > 0, value <= 999_999_999 else { continue }
            mutable.replaceCharacters(in: match.range, with: spellOutOrdinal(value))
        }
        return mutable as String
    }

    private static func expandDecimals(in text: String) -> String {
        var result = text
        if let negRegex = try? NSRegularExpression(pattern: #"(?:^|(?<=[\s(\[:]))-(\d+(?:,\d{3})*)\.(\d+)\b"#) {
            let ns = result as NSString
            let matches = negRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let mutable = NSMutableString(string: result)
                for match in matches.reversed() {
                    let intStr = ns.substring(with: match.range(at: 1))
                    let fracStr = ns.substring(with: match.range(at: 2))
                    mutable.replaceCharacters(
                        in: match.range,
                        with: spellOutDecimal(integerPart: intStr, fractionalPart: fracStr, isNegative: true)
                    )
                }
                result = mutable as String
            }
        }
        if let posRegex = try? NSRegularExpression(pattern: #"\b(\d+(?:,\d{3})*)\.(\d+)\b"#) {
            let ns = result as NSString
            let matches = posRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let mutable = NSMutableString(string: result)
                for match in matches.reversed() {
                    let intStr = ns.substring(with: match.range(at: 1))
                    let fracStr = ns.substring(with: match.range(at: 2))
                    mutable.replaceCharacters(
                        in: match.range,
                        with: spellOutDecimal(integerPart: intStr, fractionalPart: fracStr, isNegative: false)
                    )
                }
                result = mutable as String
            }
        }
        return result
    }

    private static func expandYears(in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\b(19\d{2}|20\d{2})\b"#) else {
            return text
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let yearStr = ns.substring(with: match.range(at: 1))
            guard let year = Int(yearStr) else { continue }
            mutable.replaceCharacters(in: match.range, with: spellOutYear(year))
        }
        return mutable as String
    }

    private static func expandIntegers(in text: String) -> String {
        var result = text
        if let hyphenAlphaRegex = try? NSRegularExpression(pattern: #"(?i)\b([A-Za-z]+)-(\d+)\b"#) {
            let ns = result as NSString
            let matches = hyphenAlphaRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let mutable = NSMutableString(string: result)
                for match in matches.reversed() {
                    let prefix = ns.substring(with: match.range(at: 1))
                    let numStr = ns.substring(with: match.range(at: 2))
                    guard let value = Int(numStr), value <= 999_999_999 else { continue }
                    mutable.replaceCharacters(in: match.range, with: "\(prefix) \(spellOutInteger(value))")
                }
                result = mutable as String
            }
        }

        if let negRegex = try? NSRegularExpression(pattern: #"(?:^|(?<=[\s(\[:]))-(\d+(?:,\d{3})*)\b"#) {
            let ns = result as NSString
            let matches = negRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let mutable = NSMutableString(string: result)
                for match in matches.reversed() {
                    let clean = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
                    guard let value = Int(clean), value <= 999_999_999 else { continue }
                    mutable.replaceCharacters(in: match.range, with: spellOutInteger(-value))
                }
                result = mutable as String
            }
        }

        if let intRegex = try? NSRegularExpression(pattern: #"\b(\d+(?:,\d{3})*)\b"#) {
            let ns = result as NSString
            let matches = intRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                let mutable = NSMutableString(string: result)
                for match in matches.reversed() {
                    let clean = ns.substring(with: match.range(at: 1)).replacingOccurrences(of: ",", with: "")
                    guard let value = Int(clean), value <= 999_999_999 else { continue }
                    mutable.replaceCharacters(in: match.range, with: spellOutInteger(value))
                }
                result = mutable as String
            }
        }
        return result
    }

    private static func replaceSingularPluralRegex(
        in text: String,
        pattern: String,
        singular: String,
        plural: String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let numStr = ns.substring(with: match.range(at: 1))
            let unit = (numStr == "1" || numStr == "1.0") ? singular : plural
            mutable.replaceCharacters(in: match.range, with: "\(numStr) \(unit)")
        }
        return mutable as String
    }

    private static func replaceRegex(in text: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: template
        )
    }

    private static func replaceSingularPluralUnit(
        in text: String,
        pattern: String,
        singular: String,
        plural: String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let numStr = ns.substring(with: match.range(at: 1))
            let unit = numStr == "1" ? singular : plural
            mutable.replaceCharacters(in: match.range, with: "\(numStr) \(unit)")
        }
        return mutable as String
    }

    public static func splitIntoSpokenChunks(
        _ text: String,
        maxChunkLength: Int = 260,
        firstChunkMaxLength: Int? = nil
    ) -> [String] {
        let cleaned = collapseSpaces(text)
        guard !cleaned.isEmpty else { return [] }
        if firstChunkMaxLength == nil && cleaned.count <= maxChunkLength {
            return [cleaned]
        }

        let sentences = splitSentences(cleaned)
        if let firstMax = firstChunkMaxLength {
            guard !sentences.isEmpty else { return [] }

            var chunks: [String] = []
            let firstSentence = sentences[0]
            if firstSentence.count > firstMax {
                chunks.append(contentsOf: hardSplitLongClause(firstSentence, maxLength: firstMax))
            } else {
                chunks.append(firstSentence)
            }

            var current = ""
            for sentence in sentences.dropFirst() {
                if current.isEmpty {
                    current = sentence
                } else if current.count + 1 + sentence.count <= maxChunkLength {
                    current += " " + sentence
                } else {
                    chunks.append(current)
                    current = sentence
                }
            }
            if !current.isEmpty {
                chunks.append(current)
            }

            return chunks.enumerated().flatMap { idx, chunk in
                let limit = (idx == 0) ? firstMax : maxChunkLength
                return chunk.count > limit ? hardSplitLongClause(chunk, maxLength: limit) : [chunk]
            }
        }

        var chunks: [String] = []
        var current = ""

        for sentence in sentences {
            if current.isEmpty {
                current = sentence
            } else if current.count + 1 + sentence.count <= maxChunkLength {
                current += " " + sentence
            } else {
                chunks.append(current)
                current = sentence
            }
        }

        if !current.isEmpty {
            chunks.append(current)
        }

        return chunks.flatMap { chunk in
            chunk.count > maxChunkLength ? hardSplitLongClause(chunk, maxLength: maxChunkLength) : [chunk]
        }
    }

    private static func splitSentences(_ cleaned: String) -> [String] {
        var sentences: [String] = []
        var segmentStart = cleaned.startIndex
        var idx = cleaned.startIndex

        while idx < cleaned.endIndex {
            let ch = cleaned[idx]
            let nextIdx = cleaned.index(after: idx)
            let isBoundary = (ch == "." || ch == "!" || ch == "?")
                && (nextIdx == cleaned.endIndex || cleaned[nextIdx].isWhitespace)
                && !isNonSentencePeriod(in: cleaned, periodIndex: idx)

            if isBoundary {
                let sentence = String(cleaned[segmentStart...idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty {
                    sentences.append(sentence)
                }
                segmentStart = nextIdx
                while segmentStart < cleaned.endIndex && cleaned[segmentStart].isWhitespace {
                    segmentStart = cleaned.index(after: segmentStart)
                }
                idx = segmentStart
                continue
            }
            idx = nextIdx
        }

        if segmentStart < cleaned.endIndex {
            let tail = String(cleaned[segmentStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                sentences.append(tail)
            }
        }
        return sentences
    }

    private static func clipCleanlyForSpeech(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let limitIdx = text.index(text.startIndex, offsetBy: maxLength)
        let prefix = text[..<limitIdx]
        if let punctIdx = prefix.lastIndex(where: { $0 == "," || $0 == ";" || $0 == ":" }) {
            let clipped = String(prefix[..<punctIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            if clipped.count >= maxLength / 2 {
                return ensureSentenceEnding(clipped)
            }
        }
        if let spaceIdx = prefix.lastIndex(of: " ") {
            let clipped = String(prefix[..<spaceIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !clipped.isEmpty {
                return ensureSentenceEnding(clipped)
            }
        }
        return ensureSentenceEnding(String(prefix).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func isNonSentencePeriod(in text: String, periodIndex: String.Index) -> Bool {
        guard text[periodIndex] == "." else { return false }

        // Decimal or version number (digit before AND digit after, e.g. 3.14, $332.67)
        if periodIndex > text.startIndex {
            let prev = text[text.index(before: periodIndex)]
            let nextIdx = text.index(after: periodIndex)
            if prev.isNumber && nextIdx < text.endIndex && text[nextIdx].isNumber {
                return true
            }
        }

        // Ordered list number at start of line or after newline/space: `1. `
        var wordStart = periodIndex
        while wordStart > text.startIndex {
            let prevIdx = text.index(before: wordStart)
            let prevChar = text[prevIdx]
            if prevChar.isWhitespace {
                break
            }
            wordStart = prevIdx
        }
        let tokenBeforePeriod = String(text[wordStart..<periodIndex])
        if !tokenBeforePeriod.isEmpty && tokenBeforePeriod.allSatisfy(\.isNumber) {
            return true
        }

        // Common abbreviations
        let lowerToken = tokenBeforePeriod.lowercased()
        let abbreviations: Set<String> = [
            "dr", "mr", "mrs", "ms", "prof", "sr", "jr",
            "st", "ave", "blvd", "rd", "vs", "etc",
            "e.g", "i.e", "u.s", "u.k", "a.m", "p.m",
            "fig", "no", "vol"
        ]
        if abbreviations.contains(lowerToken) {
            return true
        }

        // Initials like "U.S." where previous char was "." + single letter
        if lowerToken.count == 1 && lowerToken.first?.isLetter == true {
            return true
        }

        return false
    }

    private static func replaceCompleteCodeFences(in text: String) -> String {
        var result = ""
        var searchStart = text.startIndex
        while let openRange = text.range(of: "```", range: searchStart..<text.endIndex) {
            result.append(contentsOf: text[searchStart..<openRange.lowerBound])
            // Skip language identifier line up to newline
            let afterOpen = openRange.upperBound
            if let closeRange = text.range(of: "```", range: afterOpen..<text.endIndex) {
                result.append(" Code snippet shown in chat. ")
                searchStart = closeRange.upperBound
            } else {
                // Unclosed code fence — drop raw code content rather than reading syntax aloud
                searchStart = text.endIndex
                break
            }
        }
        if searchStart < text.endIndex {
            result.append(contentsOf: text[searchStart..<text.endIndex])
        }
        return result
    }

    private static func isThematicBreak(_ line: String) -> Bool {
        let stripped = line.filter { !$0.isWhitespace }
        guard stripped.count >= 3 else { return false }
        let chars = Set(stripped)
        return chars == ["-"] || chars == ["*"] || chars == ["_"]
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        guard line.contains("-") && line.contains("|") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return line.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func stripHeadingHashes(_ line: String) -> String? {
        var idx = line.startIndex
        var count = 0
        while idx < line.endIndex && line[idx] == "#" && count < 6 {
            count += 1
            idx = line.index(after: idx)
        }
        guard count > 0, idx < line.endIndex, line[idx] == " " else {
            return nil
        }
        return String(line[idx...]).trimmingCharacters(in: .whitespaces)
    }

    private static func stripListPrefix(_ line: String) -> (text: String, isListItem: Bool) {
        let bulletPrefixes = ["- ", "* ", "+ ", "• "]
        for prefix in bulletPrefixes where line.hasPrefix(prefix) {
            return (String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces), true)
        }
        // Ordered list like `1. Item`
        if let dotRange = line.range(of: ". ") {
            let prefix = line[..<dotRange.lowerBound]
            if !prefix.isEmpty && prefix.count <= 3 && prefix.allSatisfy(\.isNumber) {
                return (String(line[dotRange.upperBound...]).trimmingCharacters(in: .whitespaces), true)
            }
        }
        return (line, false)
    }

    private static func cleanInlineMarkdown(_ text: String) -> String {
        var s = text

        // Markdown images: ![alt](url) -> alt
        if let imgRegex = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\([^)]+\)"#) {
            s = imgRegex.stringByReplacingMatches(
                in: s,
                range: NSRange(s.startIndex..., in: s),
                withTemplate: "$1"
            )
        }

        // Markdown links: [label](url) -> label
        if let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#) {
            s = linkRegex.stringByReplacingMatches(
                in: s,
                range: NSRange(s.startIndex..., in: s),
                withTemplate: "$1"
            )
        }

        // Bare URLs -> remove so TTS doesn't spell out https://...
        if let urlRegex = try? NSRegularExpression(pattern: #"https?://\S+"#, options: [.caseInsensitive]) {
            s = urlRegex.stringByReplacingMatches(
                in: s,
                range: NSRange(s.startIndex..., in: s),
                withTemplate: ""
            )
        }

        // Inline markdown formatting markers
        for token in ["***", "___", "**", "__", "~~", "`"] {
            s = s.replacingOccurrences(of: token, with: "")
        }

        // Remaining single emphasis `*word*` or `_word_`
        if let starRegex = try? NSRegularExpression(pattern: #"(?<!\w)\*([^*]+)\*(?!\w)"#) {
            s = starRegex.stringByReplacingMatches(
                in: s,
                range: NSRange(s.startIndex..., in: s),
                withTemplate: "$1"
            )
        }
        if let underRegex = try? NSRegularExpression(pattern: #"(?<!\w)_([^_]+)_(?!\w)"#) {
            s = underRegex.stringByReplacingMatches(
                in: s,
                range: NSRange(s.startIndex..., in: s),
                withTemplate: "$1"
            )
        }

        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func ensureSentenceEnding(_ text: String) -> String {
        guard let last = text.last else { return text }
        if ".!?:;".contains(last) {
            return text
        }
        return text + "."
    }

    private static func collapseLinesToSpokenParagraphs(_ lines: [String]) -> String {
        var output: [String] = []
        for line in lines {
            if line.isEmpty {
                continue
            }
            output.append(line)
        }
        return output.joined(separator: " ")
    }

    private static func collapseSpaces(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: " .", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hardSplitLongClause(_ text: String, maxLength: Int) -> [String] {
        var result: [String] = []
        var remaining = text
        while remaining.count > maxLength {
            let limitIdx = remaining.index(remaining.startIndex, offsetBy: maxLength)
            if let spaceIdx = remaining[..<limitIdx].lastIndex(of: " ") {
                let part = String(remaining[..<spaceIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !part.isEmpty {
                    result.append(part)
                }
                remaining = String(remaining[remaining.index(after: spaceIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                let part = String(remaining[..<limitIdx])
                result.append(part)
                remaining = String(remaining[limitIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if !remaining.isEmpty {
            result.append(remaining)
        }
        return result
    }
}

public struct StreamingSpeechChunker {
    private var consumedCount: Int = 0
    private let minimumChunkCharacters: Int

    public init(minimumChunkCharacters: Int = 20) {
        self.minimumChunkCharacters = minimumChunkCharacters
    }

    public mutating func consume(fullMarkdown: String) -> [String] {
        guard fullMarkdown.count > consumedCount else { return [] }
        let startIdx = fullMarkdown.index(fullMarkdown.startIndex, offsetBy: consumedCount)
        let unconsumed = String(fullMarkdown[startIdx...])

        // If an unclosed code fence starts in the unconsumed region, emit only text before it (if any) and wait.
        let safeEndLimit: String.Index
        if hasUnclosedFence(in: fullMarkdown) {
            if let lastFence = unconsumed.range(of: "```", options: .backwards) {
                safeEndLimit = lastFence.lowerBound
            } else {
                return []
            }
        } else {
            safeEndLimit = unconsumed.endIndex
        }

        let candidateSlice = unconsumed[..<safeEndLimit]
        guard !candidateSlice.isEmpty else { return [] }

        var emitted: [String] = []
        var sliceStart = candidateSlice.startIndex
        var idx = candidateSlice.startIndex

        while idx < candidateSlice.endIndex {
            let ch = candidateSlice[idx]
            let nextIdx = candidateSlice.index(after: idx)

            // Paragraph break `\n\n`
            if ch == "\n" && nextIdx < candidateSlice.endIndex && candidateSlice[nextIdx] == "\n" {
                let afterBreak = candidateSlice.index(after: nextIdx)
                let rawChunk = String(candidateSlice[sliceStart..<afterBreak])
                let spoken = SpeechTextFormatter.spokenText(from: rawChunk)
                if !spoken.isEmpty {
                    emitted.append(spoken)
                }
                sliceStart = afterBreak
                idx = afterBreak
                continue
            }

            // Sentence boundary `.`, `!`, `?` followed by whitespace or newline
            let isPunct = (ch == "." || ch == "!" || ch == "?")
            if isPunct && nextIdx < candidateSlice.endIndex && candidateSlice[nextIdx].isWhitespace {
                let fullIndex = unconsumed.index(idx, offsetBy: 0)
                if ch == "." && SpeechTextFormatter.isNonSentencePeriod(in: unconsumed, periodIndex: fullIndex) {
                    idx = nextIdx
                    continue
                }
                let rawChunk = String(candidateSlice[sliceStart...idx])
                let spoken = SpeechTextFormatter.spokenText(from: rawChunk)
                if spoken.count >= minimumChunkCharacters {
                    emitted.append(spoken)
                    sliceStart = candidateSlice.index(after: nextIdx)
                    while sliceStart < candidateSlice.endIndex && candidateSlice[sliceStart].isWhitespace {
                        sliceStart = candidateSlice.index(after: sliceStart)
                    }
                    idx = sliceStart
                    continue
                }
            }

            idx = nextIdx
        }

        let newlyConsumed = unconsumed.distance(from: unconsumed.startIndex, to: sliceStart)
        consumedCount += newlyConsumed
        return emitted
    }

    public mutating func flush(fullMarkdown: String) -> [String] {
        guard fullMarkdown.count > consumedCount else { return [] }
        let startIdx = fullMarkdown.index(fullMarkdown.startIndex, offsetBy: consumedCount)
        let remaining = String(fullMarkdown[startIdx...])
        consumedCount = fullMarkdown.count
        let spoken = SpeechTextFormatter.spokenText(from: remaining)
        guard !spoken.isEmpty else { return [] }
        return SpeechTextFormatter.splitIntoSpokenChunks(spoken)
    }

    private func hasUnclosedFence(in text: String) -> Bool {
        var count = 0
        var searchStart = text.startIndex
        while let range = text.range(of: "```", range: searchStart..<text.endIndex) {
            count += 1
            searchStart = range.upperBound
        }
        return count % 2 == 1
    }
}
