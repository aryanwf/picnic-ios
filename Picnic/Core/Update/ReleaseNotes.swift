import Foundation

/// Release notes split into blocks. CI writes markdown like "### ✨ Features\n- **swiper:** size pill", but
/// `AttributedString(markdown:)` only handles inline syntax well, so headings, bullets and blank lines are
/// parsed here line by line and each line's text keeps its inline markdown (bold, italic, `code`, links).
struct ReleaseNotes: Equatable {
    enum Block: Equatable {
        /// `#`...`######`. `level` is the number of hashes.
        case heading(level: Int, text: String)
        /// `- `, `* `, `+ ` or `• `. `depth` is the nesting level from the indent.
        case bullet(depth: Int, text: String)
        /// `1. ` or `1) `.
        case numbered(depth: Int, number: String, text: String)
        case paragraph(String)
        /// One or more blank lines between other blocks.
        case spacer
        /// `---`, `***` or `___`.
        case rule
    }

    let blocks: [Block]

    var isEmpty: Bool { blocks.isEmpty }

    init(markdown: String?) {
        blocks = Self.parse(Self.normalized(markdown ?? ""))
    }

    /// The first list item (or the first paragraph) as plain text, without markers or inline markdown. Used for
    /// one-line previews like the update banner.
    var plainPreview: String? {
        let items = blocks.compactMap { block -> String? in
            switch block {
            case .bullet(_, let text), .numbered(_, _, let text): return text
            default: return nil
            }
        }
        let paragraphs = blocks.compactMap { block -> String? in
            if case .paragraph(let text) = block { return text }
            return nil
        }
        guard let first = items.first ?? paragraphs.first else { return nil }
        let plain = Self.plainText(first)
        return plain.isEmpty ? nil : plain
    }

    /// Number of list items, for "and N more" style summaries.
    var itemCount: Int {
        blocks.reduce(0) { count, block in
            switch block {
            case .bullet, .numbered: return count + 1
            default: return count
            }
        }
    }

    // MARK: Inline markdown

    /// One line's inline markdown, with `#12` and `(abc1234)` linked to the repo. Falls back to the plain text.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if let parsed = try? AttributedString(markdown: linkified(text), options: options) {
            return parsed
        }
        return AttributedString(text)
    }

    /// Inline markdown removed: "**today:** keep `x`" becomes "today: keep x".
    static func plainText(_ text: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let plain: String
        if let parsed = try? AttributedString(markdown: text, options: options) {
            plain = String(parsed.characters)
        } else {
            plain = text.replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
        }
        return plain.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Parsing

    /// Unifies line endings and undoes a JSON-escaped "\n" that made it into the string literally.
    static func normalized(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if !result.contains("\n"), result.contains("\\n") {
            result = result.replacingOccurrences(of: "\\n", with: "\n")
        }
        return result
    }

    private static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if let last = blocks.last, last != .spacer { blocks.append(.spacer) }
                continue
            }
            let indent = line.prefix(while: { $0 == " " }).count
            let depth = min(indent / 2, 3)
            if let headingBlock = heading(trimmed) {
                blocks.append(headingBlock)
            } else if isRule(trimmed) {
                blocks.append(.rule)
            } else if let item = bulletText(trimmed) {
                blocks.append(.bullet(depth: depth, text: item))
            } else if let numbered = numberedText(trimmed) {
                blocks.append(.numbered(depth: depth, number: numbered.number, text: numbered.text))
            } else if case .paragraph(let previous)? = blocks.last {
                // Consecutive text lines form one paragraph, like markdown, but keep the line break.
                blocks[blocks.count - 1] = .paragraph(previous + "\n" + trimmed)
            } else {
                blocks.append(.paragraph(trimmed))
            }
        }
        while blocks.last == .spacer { blocks.removeLast() }
        while blocks.first == .spacer { blocks.removeFirst() }
        return blocks
    }

    private static func heading(_ line: String) -> Block? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // Optional closing hashes: "## Fixes ##".
        while text.hasSuffix("#") { text.removeLast() }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : .heading(level: hashes, text: text)
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func bulletText(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ ", "• "] where line.hasPrefix(marker) {
            let text = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : stripTaskBox(text)
        }
        return nil
    }

    /// "[ ] todo" / "[x] done" become plain items.
    private static func stripTaskBox(_ text: String) -> String {
        for box in ["[ ] ", "[x] ", "[X] "] where text.hasPrefix(box) {
            return String(text.dropFirst(box.count))
        }
        return text
    }

    private static func numberedText(_ line: String) -> (number: String, text: String)? {
        let digits = line.prefix(while: { $0.isASCII && $0.isNumber })
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let delimiter = rest.first, delimiter == "." || delimiter == ")" else { return nil }
        let afterDelimiter = rest.dropFirst()
        guard afterDelimiter.first == " " else { return nil }
        let text = afterDelimiter.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (number: "\(digits).", text: text)
    }

    // MARK: Links

    private static let prReference = try? NSRegularExpression(pattern: "(?<![\\w/&\\[#])#(\\d{1,6})\\b")
    private static let commitReference = try? NSRegularExpression(pattern: "\\(([0-9a-f]{7,40})\\)")

    /// Turns "#12" into a link to the PR and "(abc1234)" into a link to the commit, outside code spans and
    /// existing links.
    static func linkified(_ text: String) -> String {
        let repo = "https://github.com/\(UpdateConfig.repoSlug)"
        // Even segments are outside `code` spans.
        let segments = text.components(separatedBy: "`")
        guard segments.count % 2 == 1 else { return text }
        return segments.enumerated().map { index, segment -> String in
            guard index % 2 == 0, !segment.contains("](") else { return segment }
            var result = segment
            if let prReference {
                let range = NSRange(result.startIndex..., in: result)
                result = prReference.stringByReplacingMatches(in: result, range: range, withTemplate: "[#$1](\(repo)/issues/$1)")
            }
            if let commitReference {
                let range = NSRange(result.startIndex..., in: result)
                result = commitReference.stringByReplacingMatches(in: result, range: range, withTemplate: "([$1](\(repo)/commit/$1))")
            }
            return result
        }
        .joined(separator: "`")
    }
}
