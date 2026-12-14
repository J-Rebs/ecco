import Foundation

public struct MarkdownListItem: Equatable {
    public let indent: Int
    public let text: String
    public let checked: Bool?

    public init(indent: Int, text: String, checked: Bool? = nil) {
        self.indent = indent
        self.text = text
        self.checked = checked
    }
}

public struct MarkdownOrderedItem: Equatable {
    public let indent: Int
    public let number: String
    public let text: String

    public init(indent: Int, number: String, text: String) {
        self.indent = indent
        self.number = number
        self.text = text
    }
}

public enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case bulletList(items: [MarkdownListItem])
    case orderedList(items: [MarkdownOrderedItem])
    case codeBlock(language: String?, code: String)
    case table(headers: [String], rows: [[String]])
    case blockquote(text: String)
    case thematicBreak
}

public enum MarkdownParser {
    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            // 1. Fenced code block (``` or ~~~), including unclosed fences during streaming
            if let fence = parseFenceOpener(line) {
                var codeLines: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index]
                    if isFenceCloser(candidate, markerChar: fence.markerChar, minCount: fence.markerCount) {
                        index += 1
                        break
                    }
                    codeLines.append(candidate)
                    index += 1
                }
                let code = codeLines.joined(separator: "\n")
                blocks.append(.codeBlock(language: fence.language, code: code))
                continue
            }

            // 2. ATX Heading (# ... ######)
            if let heading = parseHeading(line) {
                blocks.append(heading)
                index += 1
                continue
            }

            // 3. Thematic break (---, ***, ___)
            if isThematicBreak(trimmed) {
                blocks.append(.thematicBreak)
                index += 1
                continue
            }

            // 4. GFM Pipe Table (header line with '|' + separator line)
            if index + 1 < lines.count,
               line.contains("|"),
               isTableSeparator(lines[index + 1]) {
                let rawHeaders = splitTableRow(line)
                let colCount = rawHeaders.count
                if colCount > 0 {
                    index += 2
                    var rows: [[String]] = []
                    while index < lines.count {
                        let rowLine = lines[index]
                        let rowTrimmed = rowLine.trimmingCharacters(in: .whitespaces)
                        if rowTrimmed.isEmpty || !rowLine.contains("|") {
                            break
                        }
                        if parseFenceOpener(rowLine) != nil || parseHeading(rowLine) != nil {
                            break
                        }
                        var cells = splitTableRow(rowLine)
                        if cells.count < colCount {
                            cells.append(contentsOf: repeatElement("", count: colCount - cells.count))
                        } else if cells.count > colCount {
                            cells = Array(cells.prefix(colCount))
                        }
                        rows.append(cells)
                        index += 1
                    }
                    blocks.append(.table(headers: rawHeaders, rows: rows))
                    continue
                }
            }

            // 5. Blockquote (> ...)
            if isBlockquoteLine(line) {
                var quoteLines: [String] = []
                while index < lines.count, isBlockquoteLine(lines[index]) {
                    quoteLines.append(stripBlockquotePrefix(lines[index]))
                    index += 1
                }
                let text = quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    blocks.append(.blockquote(text: text))
                }
                continue
            }

            // 6. Bullet list (- , * , + , • )
            if parseBulletLine(line) != nil {
                var items: [MarkdownListItem] = []
                while index < lines.count {
                    let cur = lines[index]
                    if let parsed = parseBulletLine(cur) {
                        items.append(parsed)
                        index += 1
                    } else if let last = items.last, isListContinuation(cur, baseIndent: last.indent) {
                        let cont = cur.trimmingCharacters(in: .whitespaces)
                        items[items.count - 1] = MarkdownListItem(
                            indent: last.indent,
                            text: last.text + " " + cont,
                            checked: last.checked
                        )
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(.bulletList(items: items))
                continue
            }

            // 7. Ordered list (1. , 2) )
            if parseOrderedLine(line) != nil {
                var items: [MarkdownOrderedItem] = []
                while index < lines.count {
                    let cur = lines[index]
                    if let parsed = parseOrderedLine(cur) {
                        items.append(parsed)
                        index += 1
                    } else if let last = items.last, isListContinuation(cur, baseIndent: last.indent) {
                        let cont = cur.trimmingCharacters(in: .whitespaces)
                        items[items.count - 1] = MarkdownOrderedItem(
                            indent: last.indent,
                            number: last.number,
                            text: last.text + " " + cont
                        )
                        index += 1
                    } else {
                        break
                    }
                }
                blocks.append(.orderedList(items: items))
                continue
            }

            // 8. Paragraph (group consecutive non-empty lines that don't start another block)
            var paraLines: [String] = []
            while index < lines.count {
                let cur = lines[index]
                let curTrimmed = cur.trimmingCharacters(in: .whitespaces)
                if curTrimmed.isEmpty {
                    break
                }
                if !paraLines.isEmpty && startsBlock(lines: lines, at: index) {
                    break
                }
                paraLines.append(curTrimmed)
                index += 1
            }
            let text = paraLines.joined(separator: "\n")
            if !text.isEmpty {
                blocks.append(.paragraph(text: text))
            }
        }

        return blocks
    }

    public static func prepareInlineForStreaming(_ text: String, isStreaming: Bool) -> String {
        guard isStreaming, !text.isEmpty else { return text }
        var result = text

        // Count unescaped inline backticks
        var backtickCount = 0
        var prevChar: Character? = nil
        for ch in result {
            if ch == "`" && prevChar != "\\" {
                backtickCount += 1
            }
            prevChar = ch
        }
        if backtickCount % 2 == 1 {
            result.append("`")
        }

        // Count occurrences of "**" outside backticks
        var boldCount = 0
        var inCode = false
        var idx = result.startIndex
        var lastWasBackslash = false
        while idx < result.endIndex {
            let ch = result[idx]
            if ch == "`" && !lastWasBackslash {
                inCode.toggle()
                lastWasBackslash = false
                idx = result.index(after: idx)
                continue
            }
            if !inCode && !lastWasBackslash && ch == "*" {
                let next = result.index(after: idx)
                if next < result.endIndex && result[next] == "*" {
                    boldCount += 1
                    idx = result.index(after: next)
                    lastWasBackslash = false
                    continue
                }
            }
            lastWasBackslash = (ch == "\\") && !lastWasBackslash
            idx = result.index(after: idx)
        }
        if boldCount % 2 == 1 {
            result.append("**")
        }

        return result
    }

    // MARK: - Block helpers

    private static func startsBlock(lines: [String], at index: Int) -> Bool {
        let line = lines[index]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if parseFenceOpener(line) != nil { return true }
        if parseHeading(line) != nil { return true }
        if isThematicBreak(trimmed) { return true }
        if isBlockquoteLine(line) { return true }
        if parseBulletLine(line) != nil { return true }
        if parseOrderedLine(line) != nil { return true }
        if index + 1 < lines.count && line.contains("|") && isTableSeparator(lines[index + 1]) {
            return true
        }
        return false
    }

    private struct FenceOpener {
        let markerChar: Character
        let markerCount: Int
        let language: String?
    }

    private static func parseFenceOpener(_ line: String) -> FenceOpener? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmed {
            if ch == first {
                count += 1
            } else {
                break
            }
        }
        guard count >= 3 else { return nil }
        let rest = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        // Backtick info strings cannot contain another backtick (would be inline code)
        if first == "`" && rest.contains("`") {
            return nil
        }
        let lang = rest.isEmpty ? nil : rest.split(separator: " ").first.map(String.init)
        return FenceOpener(markerChar: first, markerCount: count, language: lang)
    }

    private static func isFenceCloser(_ line: String, markerChar: Character, minCount: Int) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        var count = 0
        for ch in trimmed {
            if ch == markerChar {
                count += 1
            } else {
                return false
            }
        }
        return count >= minCount
    }

    private static func parseHeading(_ line: String) -> MarkdownBlock? {
        let leadingTrimmed = String(line.drop(while: { $0 == " " }))
        guard leadingTrimmed.hasPrefix("#") else { return nil }
        var level = 0
        for ch in leadingTrimmed {
            if ch == "#" {
                level += 1
            } else {
                break
            }
        }
        guard (1...6).contains(level) else { return nil }
        let afterHashes = leadingTrimmed.dropFirst(level)
        guard let first = afterHashes.first, first == " " || first == "\t" else {
            return nil
        }
        var content = afterHashes.trimmingCharacters(in: .whitespaces)
        // Strip optional trailing closing #'s preceded by whitespace
        while content.hasSuffix("#") {
            let withoutLast = content.dropLast()
            if withoutLast.hasSuffix(" ") || withoutLast.hasSuffix("\t") || withoutLast.hasSuffix("#") {
                content = String(withoutLast)
            } else {
                break
            }
        }
        content = content.trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return .heading(level: level, text: content)
    }

    private static func isThematicBreak(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let first = compact.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        guard line.contains("|") || line.contains("-") else { return false }
        let cells = splitTableRow(line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let s = cell.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty else { return false }
            var hyphens = 0
            for (i, ch) in s.enumerated() {
                if ch == "-" {
                    hyphens += 1
                } else if ch == ":" && (i == 0 || i == s.count - 1) {
                    continue
                } else {
                    return false
                }
            }
            return hyphens >= 2 || (s.count == 1 && hyphens == 1) || hyphens >= 3
        }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }

    private static func isBlockquoteLine(_ line: String) -> Bool {
        let leading = line.drop(while: { $0 == " " })
        return leading.hasPrefix(">")
    }

    private static func stripBlockquotePrefix(_ line: String) -> String {
        let leading = line.drop(while: { $0 == " " })
        guard leading.hasPrefix(">") else { return line }
        let after = leading.dropFirst()
        if after.hasPrefix(" ") {
            return String(after.dropFirst())
        }
        return String(after)
    }

    private static func parseBulletLine(_ line: String) -> MarkdownListItem? {
        let spaces = line.prefix(while: { $0 == " " }).count
        let rest = line.dropFirst(spaces)
        guard rest.count >= 2 else { return nil }
        let marker = rest.first!
        let afterMarker = rest.dropFirst()
        guard (marker == "-" || marker == "*" || marker == "+" || marker == "•"),
              let sep = afterMarker.first, sep == " " || sep == "\t" else {
            return nil
        }

        var text = afterMarker.dropFirst().trimmingCharacters(in: .whitespaces)
        var checked: Bool? = nil
        if text.hasPrefix("[ ] ") {
            checked = false
            text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        } else if text == "[ ]" {
            checked = false
            text = ""
        } else if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
            checked = true
            text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        } else if text == "[x]" || text == "[X]" {
            checked = true
            text = ""
        }

        let indent = min(spaces / 2, 3)
        return MarkdownListItem(indent: indent, text: text, checked: checked)
    }

    private static func parseOrderedLine(_ line: String) -> MarkdownOrderedItem? {
        let spaces = line.prefix(while: { $0 == " " }).count
        let rest = line.dropFirst(spaces)
        let digits = rest.prefix(while: { $0.isNumber })
        guard !digits.isEmpty, digits.count <= 4 else { return nil }
        let afterDigits = rest.dropFirst(digits.count)
        guard let punct = afterDigits.first, punct == "." || punct == ")" else { return nil }
        let afterPunct = afterDigits.dropFirst()
        guard let sep = afterPunct.first, sep == " " || sep == "\t" else { return nil }

        let text = afterPunct.dropFirst().trimmingCharacters(in: .whitespaces)
        let indent = min(spaces / 2, 3)
        return MarkdownOrderedItem(indent: indent, number: String(digits), text: text)
    }

    private static func isListContinuation(_ line: String, baseIndent: Int) -> Bool {
        let spaces = line.prefix(while: { $0 == " " }).count
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, spaces >= max(2, (baseIndent + 1) * 2) else { return false }
        if parseBulletLine(line) != nil || parseOrderedLine(line) != nil { return false }
        if parseFenceOpener(line) != nil || parseHeading(line) != nil || isBlockquoteLine(line) { return false }
        return true
    }
}
