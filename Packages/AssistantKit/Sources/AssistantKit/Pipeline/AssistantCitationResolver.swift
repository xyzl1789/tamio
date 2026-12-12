//
//  AssistantCitationResolver.swift
//  AssistantKit
//
//  Zero-dependency Markdown-aware citation post-processor:
//  - Resolves `[^1]` and multi-citation markers (`[^1, 2]`, `[^1, ^2]`) against
//    session-registered reference URLs into clickable Markdown links `[^1](url)`.
//  - Removes dangling unresolved citations while preserving genuine Markdown
//    footnotes (`[^label]: definition`) and already-linked citations `[^1](url)`.
//  - Strictly skips fenced code blocks, inline code spans, and LaTeX math
//    (`$$...$$`, `$...$`, `\[...\]`, `\(...\)`).
//

import Foundation

public nonisolated enum AssistantCitationResolver {
    /// Resolves citation markers in `markdown` against `references` (1-based index -> URL string).
    /// - Parameters:
    ///   - markdown: Assistant reply Markdown text.
    ///   - references: Map of citation indices to target URLs.
    ///   - stripUnresolved: When `true`, removes dangling citation markers that neither match
    ///     `references` nor have a Markdown footnote definition (`[^label]: ...`).
    /// - Returns: Rewritten Markdown with resolved links and untouched code/math/footnote regions.
    public static func resolve(
        in markdown: String,
        references: [Int: String],
        stripUnresolved: Bool = true
    ) -> String {
        guard !markdown.isEmpty, markdown.contains("[^") else { return markdown }

        let definedFootnotes = definedFootnoteLabels(in: markdown)
        let lines = splitPreservingLineEndings(markdown)
        var output = ""
        output.reserveCapacity(markdown.count + 64)

        var activeFenceChar: Character?
        var activeFenceLen = 0
        var inDisplayDollarMath = false
        var inDisplayBracketMath = false

        for line in lines {
            let (content, ending) = stripLineEnding(line)

            // 1. Track fenced code blocks (``` or ~~~)
            if let fence = parseFenceLine(content) {
                if let current = activeFenceChar {
                    if fence.char == current && fence.length >= activeFenceLen && fence.info.isEmpty {
                        activeFenceChar = nil
                        activeFenceLen = 0
                    }
                    output.append(line)
                    continue
                } else if !inDisplayDollarMath && !inDisplayBracketMath {
                    activeFenceChar = fence.char
                    activeFenceLen = fence.length
                    output.append(line)
                    continue
                }
            }

            if activeFenceChar != nil {
                output.append(line)
                continue
            }

            // 2. Preserve Markdown footnote definition lines (`[^label]: ...`) verbatim at line start
            if isFootnoteDefinitionLine(content) {
                output.append(line)
                continue
            }

            // 3. Rewrite inline outside code spans & math spans
            let rewritten = rewriteInline(
                content,
                references: references,
                definedFootnotes: definedFootnotes,
                stripUnresolved: stripUnresolved,
                inDisplayDollarMath: &inDisplayDollarMath,
                inDisplayBracketMath: &inDisplayBracketMath
            )
            output.append(rewritten)
            output.append(ending)
        }

        return output
    }

    /// Scans `markdown` (outside fenced code blocks) for Markdown footnote definitions
    /// (`[^label]: ...`) and returns the set of defined labels.
    public static func definedFootnoteLabels(in markdown: String) -> Set<String> {
        var labels = Set<String>()
        var activeFenceChar: Character?
        var activeFenceLen = 0

        for rawLine in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : String(rawLine)
            if let fence = parseFenceLine(line) {
                if let current = activeFenceChar {
                    if fence.char == current && fence.length >= activeFenceLen && fence.info.isEmpty {
                        activeFenceChar = nil
                        activeFenceLen = 0
                    }
                } else {
                    activeFenceChar = fence.char
                    activeFenceLen = fence.length
                }
                continue
            }
            guard activeFenceChar == nil else { continue }
            if let label = extractFootnoteDefinitionLabel(line) {
                labels.insert(label)
            }
        }
        return labels
    }

    // MARK: - Inline Scanner

    private static func rewriteInline(
        _ line: String,
        references: [Int: String],
        definedFootnotes: Set<String>,
        stripUnresolved: Bool,
        inDisplayDollarMath: inout Bool,
        inDisplayBracketMath: inout Bool
    ) -> String {
        let chars = Array(line)
        let count = chars.count
        var result = ""
        result.reserveCapacity(count)

        var i = 0
        var inInlineParenMath = false

        while i < count {
            // Inside multi-line $$ ... $$ display math
            if inDisplayDollarMath {
                if chars[i] == "\\", i + 1 < count {
                    result.append(chars[i])
                    result.append(chars[i + 1])
                    i += 2
                    continue
                }
                if chars[i] == "$", i + 1 < count, chars[i + 1] == "$" {
                    result.append("$$")
                    inDisplayDollarMath = false
                    i += 2
                    continue
                }
                result.append(chars[i])
                i += 1
                continue
            }

            // Inside multi-line \[ ... \] display math
            if inDisplayBracketMath {
                if chars[i] == "\\", i + 1 < count, chars[i + 1] == "]" {
                    result.append("\\]")
                    inDisplayBracketMath = false
                    i += 2
                    continue
                }
                result.append(chars[i])
                i += 1
                continue
            }

            // Inside inline \( ... \) math
            if inInlineParenMath {
                if chars[i] == "\\", i + 1 < count, chars[i + 1] == ")" {
                    result.append("\\)")
                    inInlineParenMath = false
                    i += 2
                    continue
                }
                result.append(chars[i])
                i += 1
                continue
            }

            let ch = chars[i]

            // Escaped character
            if ch == "\\", i + 1 < count {
                let next = chars[i + 1]
                if next == "[" {
                    inDisplayBracketMath = true
                    result.append("\\[")
                    i += 2
                    continue
                }
                if next == "(" {
                    inInlineParenMath = true
                    result.append("\\(")
                    i += 2
                    continue
                }
                result.append(ch)
                result.append(next)
                i += 2
                continue
            }

            // Inline backtick code span (`...` or ``...``)
            if ch == "`" {
                var ticks = 0
                while i + ticks < count, chars[i + ticks] == "`" {
                    ticks += 1
                }
                if let closeStart = findClosingBackticks(in: chars, from: i + ticks, length: ticks) {
                    let closeEnd = closeStart + ticks
                    result.append(contentsOf: chars[i ..< closeEnd])
                    i = closeEnd
                    continue
                } else {
                    result.append(contentsOf: chars[i ..< (i + ticks)])
                    i += ticks
                    continue
                }
            }

            // Display math `$$` or single-line inline math `$...$`
            if ch == "$" {
                if i + 1 < count, chars[i + 1] == "$" {
                    inDisplayDollarMath = true
                    result.append("$$")
                    i += 2
                    continue
                }
                if let closeIdx = findClosingInlineDollar(in: chars, openingIndex: i) {
                    result.append(contentsOf: chars[i ... closeIdx])
                    i = closeIdx + 1
                    continue
                }
                result.append("$")
                i += 1
                continue
            }

            // Potential citation `[^...]`
            if ch == "[", i + 1 < count, chars[i + 1] == "^" {
                if let closeBracket = findClosingBracket(in: chars, from: i + 2) {
                    let nextIdx = closeBracket + 1
                    // Leave already-linked Markdown `[^1](url)` or reference links `[^1][ref]` untouched.
                    if nextIdx < count && (chars[nextIdx] == "(" || chars[nextIdx] == "[") {
                        result.append(contentsOf: chars[i ... closeBracket])
                        i = nextIdx
                        continue
                    }

                    let inner = String(chars[(i + 2) ..< closeBracket])
                    if let replacement = resolveCitationToken(
                        inner: inner,
                        references: references,
                        definedFootnotes: definedFootnotes,
                        stripUnresolved: stripUnresolved
                    ) {
                        if replacement.isEmpty {
                            // Trim a single redundant space before punctuation when stripping a citation.
                            if result.hasSuffix(" "), nextIdx < count, isClosingPunctuation(chars[nextIdx]) {
                                result.removeLast()
                            }
                        } else {
                            result.append(replacement)
                        }
                        i = nextIdx
                        continue
                    }
                }
            }

            result.append(ch)
            i += 1
        }

        return result
    }

    private static func resolveCitationToken(
        inner: String,
        references: [Int: String],
        definedFootnotes: Set<String>,
        stripUnresolved: Bool
    ) -> String? {
        let trimmed = inner.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        // Preserve defined Markdown footnotes verbatim.
        if definedFootnotes.contains(trimmed) {
            return nil
        }

        // Split multi-citations like `1, 2` or `1, ^2` or `1; 3`.
        let rawParts = trimmed
            .split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { part -> String in
                var s = part.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("^") { s.removeFirst() }
                return s.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }

        guard !rawParts.isEmpty else { return nil }

        // If every part is a positive integer index, resolve against `references`.
        let numericIndices = rawParts.compactMap { Int($0) }
        if numericIndices.count == rawParts.count {
            var linked: [String] = []
            for idx in numericIndices {
                if let urlString = references[idx], isSafeReferenceURL(urlString) {
                    linked.append("[^\(idx)](\(escapeMarkdownDestination(urlString)))")
                }
            }
            if !linked.isEmpty {
                return linked.joined(separator: " ")
            }
            return stripUnresolved ? "" : nil
        }

        // Non-numeric citation-like identifier (e.g. `[^src_1]`) without a footnote definition.
        if stripUnresolved && isCitationIdentifier(trimmed) {
            return ""
        }
        return nil
    }

    // MARK: - Helpers

    private static func isSafeReferenceURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return false }
        return true
    }

    private static func escapeMarkdownDestination(_ url: String) -> String {
        url
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
            .replacingOccurrences(of: " ", with: "%20")
    }

    private static func isCitationIdentifier(_ token: String) -> Bool {
        guard !token.isEmpty, token.count <= 48 else { return false }
        return token.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-" || scalar == "."
        }
    }

    private static func isClosingPunctuation(_ ch: Character) -> Bool {
        ch == "." || ch == "," || ch == ";" || ch == ":" || ch == "!" || ch == "?" || ch == ")" || ch == "]" || ch == "。" || ch == "，" || ch == "；" || ch == "！" || ch == "？"
    }

    private static func findClosingBracket(in chars: [Character], from start: Int) -> Int? {
        var idx = start
        while idx < chars.count {
            let c = chars[idx]
            if c == "]" { return idx }
            if c == "[" || c == "\n" || c == "\r" { return nil }
            idx += 1
        }
        return nil
    }

    private static func findClosingBackticks(in chars: [Character], from start: Int, length: Int) -> Int? {
        var idx = start
        while idx < chars.count {
            if chars[idx] == "`" {
                var run = 0
                while idx + run < chars.count, chars[idx + run] == "`" {
                    run += 1
                }
                if run == length {
                    return idx
                }
                idx += run
            } else {
                idx += 1
            }
        }
        return nil
    }

    private static func findClosingInlineDollar(in chars: [Character], openingIndex: Int) -> Int? {
        let next = openingIndex + 1
        guard next < chars.count, !chars[next].isWhitespace else { return nil }
        var idx = next
        while idx < chars.count {
            if chars[idx] == "\\", idx + 1 < chars.count {
                idx += 2
                continue
            }
            if chars[idx] == "$" {
                if idx > openingIndex + 1, !chars[idx - 1].isWhitespace {
                    // Reject `$$` closing a single `$`
                    if idx + 1 < chars.count, chars[idx + 1] == "$" {
                        return nil
                    }
                    return idx
                }
                return nil
            }
            idx += 1
        }
        return nil
    }

    private struct FenceInfo {
        let char: Character
        let length: Int
        let info: String
    }

    private static func parseFenceLine(_ line: String) -> FenceInfo? {
        var rest = line[...]
        // Allow optional blockquote prefixes and up to 3 leading spaces.
        while true {
            var leadingSpaces = 0
            while rest.first == " ", leadingSpaces < 3 {
                rest = rest.dropFirst()
                leadingSpaces += 1
            }
            if rest.first == ">" {
                rest = rest.dropFirst()
                if rest.first == " " { rest = rest.dropFirst() }
            } else {
                break
            }
        }
        guard let first = rest.first, first == "`" || first == "~" else { return nil }
        var count = 0
        while rest.first == first {
            rest = rest.dropFirst()
            count += 1
        }
        guard count >= 3 else { return nil }
        let info = rest.trimmingCharacters(in: .whitespaces)
        // Backtick fences cannot contain backticks in the info string.
        if first == "`", info.contains("`") { return nil }
        return FenceInfo(char: first, length: count, info: info)
    }

    private static func extractFootnoteDefinitionLabel(_ line: String) -> String? {
        var rest = line[...]
        var spaces = 0
        while rest.first == " ", spaces < 3 {
            rest = rest.dropFirst()
            spaces += 1
        }
        guard rest.hasPrefix("[^") else { return nil }
        rest = rest.dropFirst(2)
        guard let closeIdx = rest.firstIndex(of: "]") else { return nil }
        let afterClose = rest.index(after: closeIdx)
        guard afterClose < rest.endIndex, rest[afterClose] == ":" else { return nil }
        let label = String(rest[..<closeIdx]).trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? nil : label
    }

    private static func isFootnoteDefinitionLine(_ line: String) -> Bool {
        extractFootnoteDefinitionLabel(line) != nil
    }

    private static func splitPreservingLineEndings(_ text: String) -> [String] {
        var lines: [String] = []
        var start = text.startIndex
        var idx = start
        while idx < text.endIndex {
            if text[idx] == "\n" {
                let next = text.index(after: idx)
                lines.append(String(text[start ..< next]))
                start = next
                idx = next
            } else {
                idx = text.index(after: idx)
            }
        }
        if start < text.endIndex {
            lines.append(String(text[start...]))
        }
        return lines
    }

    private static func stripLineEnding(_ line: String) -> (content: String, ending: String) {
        if line.hasSuffix("\r\n") {
            return (String(line.dropLast(2)), "\r\n")
        }
        if line.hasSuffix("\n") {
            return (String(line.dropLast()), "\n")
        }
        return (line, "")
    }
}
