import Foundation

/// Renders game prose for a channel: reflowed to a column width for the
/// full-screen terminal, folded for every plain one. Pure and side-effect-free
/// so it can be unit-tested without a live terminal.
///
/// The whole transcript is re-wrapped at the current width on every render, so
/// this is the one place the "smart reflow on resize" behavior actually lives.
///
/// Text is treated by Markdown's paragraph rule: a **single** newline inside a
/// paragraph is a soft break that folds to a space, and only a **blank line**
/// starts a new paragraph. Game prose is authored as multi-line `"""` literals
/// wrapped for source readability, so honoring those incidental newlines as
/// hard breaks would shatter the layout whenever the window is narrower than
/// the width the author happened to wrap at (dangling "This", "and", …).
/// Folding them makes the layout depend on the channel and never on the column
/// the author happened to type at.
///
/// **Both** channels apply that rule, which is the whole point of this type.
/// They used to disagree: the reflowing one folded and ``plain(_:)`` did not,
/// so a literal printed at the source's wrap column on the one channel that
/// transcripts, CI and every play-test artifact are read in — and at *two*
/// columns the moment a clause was concatenated onto it. That is what made a
/// trailing `\` on every prose line look like a convention. It never was one;
/// it was a workaround for this, and there is nothing left for it to work
/// around.
///
/// Three ways to say something other than "this is running prose":
///
/// - A **blank line** starts a new paragraph.
/// - The ``lineBreak`` marker `<br>` is a hard break *within* a paragraph, for
///   a banner's title over its tagline. Non-whitespace, so unlike a trailing
///   double space it survives editors and formatters that trim line endings.
/// - **Indentation** makes a **form**: an inscription, a map legend, a ring of
///   letters cut round a shaft, a scrap of verse. Both channels read it as
///   Markdown reads it — a literal block, never folded and never
///   re-packed. That is a description of what this package's authors already
///   did, not a rule imposed on them: every such block in every game target is
///   indented, and nothing else in a game target is.
///
/// One internal `fold` is the single implementation of all of that, and both
/// ``plain(_:)`` and the reflowing renderer are built on it, so the two channels
/// cannot drift apart again about what a paragraph is.
///
/// Front ends share ``plain(_:)`` for stream output and ``wrap(_:width:)`` for
/// character-cell rendering. Both honor ``lineBreak`` and the same paragraph
/// rules, so transcript text and reflowed terminal text preserve one meaning.
public enum TextWrap {
    /// The in-band hard line-break marker (as in Markdown/HTML): a break within
    /// a paragraph, no blank line, formatter-proof. The full-screen renderer
    /// honors it through the fold; plain output turns it into a newline via
    /// ``plain(_:)`` so it never shows literally.
    public static let lineBreak = "<br>"

    /// Renders game text for a plain, non-reflowing channel: folds the
    /// paragraph's soft breaks, then turns the hard-break marker into a real
    /// newline.
    ///
    /// The fold runs **first**. The other order would turn `<br>` into a newline
    /// that the fold then eats, silently downgrading a hard break to a space.
    ///
    /// A paragraph therefore arrives as one line, however the author happened to
    /// wrap the literal. That is the whole point: a plain channel has no column
    /// to reflow to, so the alternative is printing at whatever width the source
    /// was typed at — and printing at *two* widths the moment a clause is
    /// interpolated onto a wrapped literal. The terminal the output lands in
    /// wraps a long line; it cannot un-wrap a short one.
    ///
    /// - Parameter text: the game text to render.
    /// - Returns: the text folded, with every `<br>` replaced by a newline.
    public static func plain(_ text: String) -> String {
        fold(text).split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                let (isForm, parts) = segments(of: line)
                // A form keeps every space it was written with, on both sides
                // of the marker — the reflowing channel never de-indents one.
                guard !isForm, parts.count > 1 else { return parts.joined(separator: "\n") }
                return parts.enumerated()
                    .map { index, part in
                        // Trim only the whitespace flanking a marker, the way
                        // `wrap` drops it when it splits a segment into words —
                        // so a marker written at the end of a source line does
                        // not leave the next line indented by the space the
                        // fold joined on. Text away from a marker is never
                        // touched.
                        var part = Substring(part)
                        if index > 0 { part = part.drop(while: { $0 == " " || $0 == "\t" }) }
                        if index < parts.count - 1 {
                            while part.last == " " || part.last == "\t" { part = part.dropLast() }
                        }
                        return String(part)
                    }
                    .joined(separator: "\n")
            }
            .joined(separator: "\n")
    }

    /// One folded line as both channels read it: whether it is a form, and
    /// its hard-break segments — the pieces between `<br>` markers, which lay
    /// out independently but stay adjacent. The one place that decides both,
    /// so ``plain(_:)`` and the reflowing renderer cannot disagree about
    /// where a line breaks or whether it keeps its indent.
    static func segments(of line: Substring) -> (isForm: Bool, parts: [String]) {
        (isIndented(line), line.components(separatedBy: lineBreak))
    }

    /// Whether a line is **preformatted** — indented past the paragraph margin,
    /// which Markdown reads as a literal block and which this package's prose
    /// already uses for inscriptions, map legends, diagrams and verse. A
    /// preformatted line is never folded into its neighbors, never re-packed,
    /// and never de-indented.
    ///
    /// The rule: a line is preformatted when it starts with two spaces or with
    /// a tab and is not blank. One leading space is prose, and a line of only
    /// whitespace is a blank line, which both channels read as a paragraph
    /// break. ``plain(_:)`` and ``wrap(_:width:)`` decide which non-blank lines
    /// are forms with the same indent test this function uses.
    ///
    /// Two spaces, because that is the smallest extra indent any game target
    /// uses (the Hades inscription, `Prose+Temple.swift`) and because nothing
    /// else in a game target is indented at all — so the threshold has no false
    /// positives to trade against.
    ///
    /// - Parameter line: one line of the text, with its indentation intact.
    /// - Returns: `true` when the line is a literal block rather than prose.
    public static func isPreformatted(_ line: some StringProtocol) -> Bool {
        isIndented(line) && !line.allSatisfy(\.isWhitespace)
    }

    /// The indent half of ``isPreformatted(_:)``. The internal callers use it
    /// because the blank check would be repeated work for them: `isSoftBreak`
    /// and `wrap` set blank lines aside first, and in ``plain(_:)`` a blank
    /// line has no `<br>` to split, so its answer changes nothing.
    private static func isIndented(_ line: some StringProtocol) -> Bool {
        line.hasPrefix("  ") || line.hasPrefix("\t")
    }

    /// Folds Markdown's soft breaks: a newline between two non-blank,
    /// non-preformatted lines becomes one space.
    ///
    /// Every other newline survives byte for byte — blank lines, runs of them,
    /// leading and trailing ones, and any seam that touches a preformatted
    /// line. That verbatim promise is load-bearing rather than tidy: the REPL
    /// hands ``plain(_:)`` a turn's output already terminated by `"\n\n"`, the
    /// transcript recorder appends its own, and the status footer joins on one,
    /// so a paragraph-model round-trip that normalized blank runs would fuse
    /// turn blocks together and break every consumer that slices on them.
    ///
    /// - Parameter text: the text to fold.
    /// - Returns: the text with its soft breaks folded to spaces.
    static func fold(_ text: String) -> String {
        let normalized = text.contains("\r") ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        guard var folded = lines.first.map(String.init) else { return normalized }
        var previous = lines[0]
        for line in lines.dropFirst() {
            if isSoftBreak(between: previous, and: line) {
                // Trim the seam from both sides, because `wrap` collapses seam
                // whitespace unconditionally when it splits on spaces. Without
                // this the two paths could disagree about a line that ends or
                // begins with a space.
                while folded.last == " " || folded.last == "\t" { folded.removeLast() }
                folded += " " + line.drop(while: { $0 == " " || $0 == "\t" })
            } else {
                folded += "\n" + line
            }
            previous = line
        }
        return folded
    }

    /// Whether the newline between two adjacent lines is a soft break — the
    /// single question ``fold(_:)``, ``plain(_:)`` and ``wrap(_:width:)`` all
    /// ask, asked in one place.
    private static func isSoftBreak(between previous: Substring, and next: Substring) -> Bool {
        !previous.allSatisfy(\.isWhitespace)
            && !next.allSatisfy(\.isWhitespace)
            && !isIndented(previous)
            && !isIndented(next)
    }

    /// Reflows `text` into visual lines no wider than `width` columns.
    ///
    /// Newlines within a paragraph fold to spaces; blank lines separate
    /// paragraphs and are rendered as a single empty line between them (runs of
    /// blank lines collapse to one). The ``lineBreak`` marker `<br>` forces a
    /// break without starting a new paragraph, for the rare intentional break.
    /// Every marker ends a line, as it does in ``plain(_:)``, so a run of two
    /// leaves an empty line between them and a marker at either end of a line
    /// adds an empty line on that side. Words are packed greedily and broken
    /// only at spaces; a word longer than `width` (a URL, a long identifier) is
    /// hard-split into `width`-sized chunks rather than overflowing. A
    /// preformatted line keeps its own shape and its indentation, and is only
    /// ever chopped if it is wider than the column.
    ///
    /// - Parameters:
    ///   - text: the prose to reflow; single newlines are soft, blank lines are
    ///     paragraph breaks, `<br>` is a hard break, an indented line is a form.
    ///   - width: the column width to wrap to; values below 1 are treated as 1.
    /// - Returns: the visual lines, top to bottom (empty if `text` is blank).
    public static func wrap(_ text: String, width: Int) -> [String] {
        let width = max(1, width)

        // After the fold, every non-blank line is either one whole paragraph or
        // one line of a form, so there is nothing left to group.
        var lines: [String] = []
        var pendingSeparator = false
        for line in fold(text).split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy(\.isWhitespace) {
                pendingSeparator = !lines.isEmpty  // never leads, never trails
                continue
            }
            if pendingSeparator {
                lines.append("")  // one blank line between paragraphs
                pendingSeparator = false
            }

            let (preformatted, parts) = segments(of: line)
            for segment in parts {
                if preformatted {
                    lines += hardSplit(Substring(segment), width: width)
                } else {
                    let words = segment.split(
                        whereSeparator: { $0 == " " || $0 == "\t" })
                    lines += wrapWords(words, width: width)
                }
            }
        }
        return lines
    }

    /// Greedily packs `words` into lines of at most `width` columns, hard-
    /// splitting any single word that is itself wider than the column. All
    /// width comparisons are in terminal columns (``DisplayWidth``), not Swift
    /// `Character` counts, so CJK and emoji pack correctly.
    ///
    /// No words is one empty line, the same as ``hardSplit(_:width:)`` gives
    /// empty text, so an empty `<br>` segment takes a line in prose as it does
    /// in a form.
    private static func wrapWords(_ words: [Substring], width: Int) -> [String] {
        var lines: [String] = []
        var current = ""
        var currentWidth = 0
        for word in words {
            let wordWidth = DisplayWidth.columns(of: word)
            if wordWidth > width {
                if !current.isEmpty {
                    lines.append(current)
                    current = ""
                    currentWidth = 0
                }
                // Emit the full-width chunks and carry the remainder, so the
                // next word can still pack onto that trailing partial line.
                let chunks = hardSplit(word, width: width)
                lines += chunks.dropLast()
                current = chunks.last ?? ""
                currentWidth = DisplayWidth.columns(of: current)
                continue
            }

            if current.isEmpty {
                current = String(word)
                currentWidth = wordWidth
            } else if currentWidth + 1 + wordWidth <= width {
                current += " " + word
                currentWidth += 1 + wordWidth
            } else {
                lines.append(current)
                current = String(word)
                currentWidth = wordWidth
            }
        }
        if !current.isEmpty || lines.isEmpty { lines.append(current) }
        return lines
    }

    /// The character offsets at which each visual line begins when `text` is
    /// hard-wrapped to `width` columns — always `[0]` for the first line, plus
    /// one entry per subsequent line. A glyph never straddles the boundary: a
    /// wide glyph that cannot finish on the current line slides whole to the
    /// next, leaving a blank trailing cell, exactly as a terminal renders it.
    ///
    /// This is the single source of truth shared by ``hardSplit(_:width:)`` and
    /// ``caretPosition(in:charOffset:width:)`` so the input line's layout and
    /// its caret can never disagree.
    static func lineStarts(of text: Substring, width: Int) -> [Int] {
        let width = max(1, width)
        var starts = [0]
        var column = 0
        for (offset, character) in text.enumerated() {
            let glyphWidth = DisplayWidth.columns(of: character)
            if column != 0, column + glyphWidth > width {
                starts.append(offset)
                column = 0
            }
            column += glyphWidth
        }
        return starts
    }

    /// Splits `text` into consecutive chunks that each fit within `width`
    /// columns, preserving every character (no space collapsing) — the
    /// primitive behind both the prose long-word split above and the terminal's
    /// input line, where exact caret positions must survive.
    ///
    /// - Parameters:
    ///   - text: the text to chunk.
    ///   - width: the chunk width in columns; values below 1 are treated as 1.
    /// - Returns: the chunks in order; a single element when `text` fits.
    public static func hardSplit(_ text: Substring, width: Int) -> [String] {
        let starts = lineStarts(of: text, width: width)
        let characters = Array(text)
        var chunks: [String] = []
        for (line, start) in starts.enumerated() {
            let end = line + 1 < starts.count ? starts[line + 1] : characters.count
            chunks.append(String(characters[start..<end]))
        }
        return chunks
    }

    /// Where the caret sits when `text` is hard-wrapped to `width` columns and
    /// the logical cursor is before character `charOffset` — the visual line
    /// index (0-based from the first line) and the column within it (0-based).
    ///
    /// Uses the same internal line breaks as ``hardSplit(_:width:)``
    /// so the caret always lands on the glyph the layout drew. A caret that
    /// exactly fills a line wraps to the start of the next line, matching a
    /// terminal's behavior when the next keystroke would overflow.
    ///
    /// - Parameters:
    ///   - text: the input line whose visual caret position is needed.
    ///   - charOffset: the character offset, clamped to the input's bounds.
    ///   - width: the column width; values below 1 are treated as 1.
    /// - Returns: the zero-based visual line and column of the caret.
    public static func caretPosition(
        in text: Substring, charOffset: Int, width: Int
    ) -> (line: Int, column: Int) {
        let width = max(1, width)
        let characters = Array(text)
        let offset = min(max(0, charOffset), characters.count)
        let starts = lineStarts(of: text, width: width)

        // The caret's line is the last one that begins at or before the offset.
        let line = starts.lastIndex(where: { $0 <= offset }) ?? 0

        let column = DisplayWidth.columns(of: characters[starts[line]..<offset])
        if column >= width { return (line + 1, 0) }  // exact or wide fill wraps to next line
        return (line, column)
    }
}
