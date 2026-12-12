import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Where session transcripts are written, mirroring `SaveStore`'s directory
/// convention: a `GNUSTO_TRANSCRIPT_DIR` override, else a per-game folder under
/// the user's application-support directory. A transcript is a plain-text
/// replay — `> command` lines interleaved with the game's output — that a tester
/// can share or attach to a bug report.
enum TranscriptStore {
    /// The extension given to recorded transcripts.
    static let fileExtension = "txt"

    /// The default per-user directory for a game's transcripts:
    /// `<app-support>/Gnusto/Transcripts/<sanitized title>`, or the directory
    /// named by the `GNUSTO_TRANSCRIPT_DIR` environment variable when it is set.
    ///
    /// - Parameters:
    ///   - title: the game's title, which names its per-game subfolder.
    ///   - environment: the environment to read `GNUSTO_TRANSCRIPT_DIR` from
    ///     (injectable for tests; defaults to the process environment).
    /// - Returns: the transcripts directory URL.
    static func defaultDirectory(
        forGameTitled title: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let override = environment["GNUSTO_TRANSCRIPT_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !override.isEmpty
        {
            return URL(
                fileURLWithPath: (override as NSString).expandingTildeInPath,
                isDirectory: true)
        }
        let base =
            (try? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: false))
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return
            base
            .appendingPathComponent("Gnusto", isDirectory: true)
            .appendingPathComponent("Transcripts", isDirectory: true)
            .appendingPathComponent(sanitize(title), isDirectory: true)
    }

    /// Resolves the tester's `script` argument into a transcript file URL. A
    /// bare name (or none) becomes `<name>.txt` — or `<title>-<timestamp>.txt`
    /// when unnamed — in the game's transcripts directory; an explicit path (it
    /// contains a `/`, or starts with `~`) is honored verbatim, tilde expanded.
    ///
    /// - Parameters:
    ///   - name: the `script` argument, or `nil` for a timestamped default.
    ///   - title: the game's title, naming the folder and the default filename.
    ///   - now: the clock for the default timestamp (injectable for tests).
    ///   - environment: the environment to read `GNUSTO_TRANSCRIPT_DIR` from.
    /// - Returns: the transcript file URL to write.
    static func url(
        forName name: String?,
        gameTitled title: String,
        now: Date = Date(),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty, SaveStore.isExplicitPath(trimmed) {
            return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
        }
        let base =
            (trimmed.flatMap { $0.isEmpty ? nil : $0 }).map(sanitize)
            ?? "\(sanitize(title))-\(timestamp(now))"
        return
            defaultDirectory(forGameTitled: title, environment: environment)
            .appendingPathComponent(base)
            .appendingPathExtension(fileExtension)
    }

    /// One safe path component, by ``FilesystemName/component(_:)`` — the same
    /// rule `SaveStore` names a slot by, so a title names its transcripts folder
    /// and its saves folder identically and neither store mangles a name the
    /// other keeps.
    ///
    /// A name with nothing usable in it becomes ``FilesystemName/untitled`` —
    /// the same literal `SaveStore` falls back to, so a title names its two
    /// sibling folders alike. Unlike a save slot, which is answered at a prompt
    /// and so can be refused, a transcript name arrives as a `script` argument
    /// on the way into the session; there is no question left open to ask again.
    ///
    /// A title with a non-ASCII letter names a **different folder** than the old
    /// ASCII rule gave it: `Café Noir` was `Caf-Noir` and is now `Café-Noir`.
    /// Transcripts written before are still in the old folder and still
    /// readable; nothing looks for them there, and nothing needs to. `SaveStore`
    /// does keep its old folder live, because a save the game cannot find is a
    /// player's progress gone, where a transcript is a file they already have.
    private static func sanitize(_ raw: String) -> String {
        FilesystemName.component(raw) ?? FilesystemName.untitled
    }

    /// A sortable `yyyymmdd-hhmmss` stamp for the default filename. Built from
    /// explicit calendar components so it never depends on the current locale.
    private static func timestamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d%02d%02d-%02d%02d%02d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0,
            c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}

/// Records a live session to a plain-text transcript file in the same
/// interleaved `> command` + output format `ScriptedIOHandler` produces — so a
/// recorded transcript reads the way the player saw it and can be replayed or
/// shared. Toggled by the tester's `script` / `unscript` commands, or armed for
/// a whole session by the `GNUSTO_TRANSCRIPT` environment variable.
final class TranscriptRecorder {
    private let handle: FileHandle
    /// The file being written, for the confirmation the REPL shows.
    let path: String

    /// Opens the transcript file at `url` for writing, creating intermediate
    /// directories and truncating any existing file.
    ///
    /// - Parameter url: the transcript file to write.
    /// - Throws: if the directory or file can't be created and opened.
    init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        #if canImport(Darwin) || canImport(Glibc)
        // Refuse symlinks (`O_NOFOLLOW`) and create owner-only (0600) atomically.
        let fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        self.handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        #else
        guard
            FileManager.default.createFile(
                atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        self.handle = try FileHandle(forWritingTo: url)
        #endif
        self.path = url.path
    }

    /// Records one turn: the prompt-echoed command, then its output.
    ///
    /// - Parameters:
    ///   - command: the command the player typed.
    ///   - output: the turn's output text.
    func record(command: String, output: String) {
        append(Self.text(command: command, output: output))
    }

    /// Records a tester comment line, kept in the transcript as a note.
    ///
    /// - Parameter commentLine: the raw comment line, marker included.
    func record(commentLine: String) {
        append(Self.text(commentLine: commentLine))
    }

    /// Records the game's opening output (intro, banner, first look) — for a
    /// recording armed before the loop began, so the transcript is complete.
    ///
    /// - Parameter openingOutput: the opening turn's output text.
    func record(openingOutput: String) {
        append(Self.text(openingOutput: openingOutput))
    }

    /// Writes back a block this class already rendered.
    ///
    /// Not a fourth way to say what a turn looks like: the argument comes from
    /// one of the `text(...)` functions below, and this only puts it on disk
    /// again. A play-test session needs it because two of its operations rewrite
    /// the file from blocks it is already holding — a `rewind`, which truncates
    /// the transcript to the turn it went back to, and the resumption of
    /// recording after an `export` closed the file. Both keep the promise that
    /// `commands.txt` replays to exactly these bytes, which is only true if the
    /// bytes written the second time are the bytes that were there.
    ///
    /// - Parameter renderedBlock: a block from `text(command:output:)`,
    ///   `text(commentLine:)` or `text(openingOutput:)`.
    func record(renderedBlock: String) {
        append(renderedBlock)
    }

    /// Flushes and closes the transcript file.
    func close() {
        try? handle.close()
    }

    private func append(_ text: String) {
        try? handle.write(contentsOf: Data(text.utf8))
    }

    // MARK: - The format itself, in one place

    /// One turn's block, exactly as it goes into the file.
    ///
    /// Rendering is `static` and separate from writing because the file is no
    /// longer the only consumer: the play-test session hands the same block
    /// back to an agent as a tool result, and the whole harness rests on the
    /// claim that a session's transcript is byte-for-byte the one the REPL
    /// writes. Two functions producing "the transcript format" would be two
    /// places for that claim to rot, so there is one, and both callers go
    /// through it.
    ///
    /// - Parameters:
    ///   - command: the command the player typed.
    ///   - output: the turn's output text.
    /// - Returns: the block to write.
    static func text(command: String, output: String) -> String {
        "> \(command)\n\(outputText(output))"
    }

    /// One comment line's block. A comment costs no turn, so it has no output
    /// and no trailing blank line — it sits directly above the command it
    /// annotates.
    ///
    /// - Parameter commentLine: the raw comment line, marker included.
    /// - Returns: the block to write.
    static func text(commentLine: String) -> String {
        "> \(commentLine)\n"
    }

    /// The opening's block: no command echo, because nobody typed anything.
    ///
    /// - Parameter openingOutput: the opening turn's output text.
    /// - Returns: the block to write.
    static func text(openingOutput: String) -> String {
        outputText(openingOutput)
    }

    /// A block of output, rendering the `<br>` hard-break marker as a newline
    /// (via `TextWrap.plain`) the way the plain console does.
    ///
    /// The trailing blank line is unconditional, and that matters more than it
    /// looks: `REPL.run` writes `"\(result.output)\n\n"` to the IO handler for
    /// every turn without exception, so a recorded transcript only matches the
    /// string `ScriptedIOHandler` builds — the one a transcript test asserts on —
    /// if this agrees on the empty case too. It once special-cased empty output to
    /// a single newline, which diverged by exactly one byte on the one turn that
    /// prints nothing: `QUIT` at the death prompt, answered with `freeReply("")`.
    /// A tester's command list is supposed to *be* a regression test, so a
    /// one-byte drift on a reachable path is a real defect, not a cosmetic one.
    private static func outputText(_ output: String) -> String {
        "\(TextWrap.plain(output))\n\n"
    }
}
