import Foundation

/// Headings written into acta.md: the appendix by acta/minutes.py, the reviewer notes by Claude
/// following prompt-acta.md (prompt-acta.en.md for meetings in English). tests/test_minutes.py and
/// tests/test_idioma.py check both sides use the same text.
public enum ActaFormat {
    public static let appendixHeading = "## Anexo: transcripción automática"
    public static let reviewerNotesHeading = "## Notas para el revisor"
    public static let appendixHeadingEn = "## Appendix: automatic transcript"
    public static let reviewerNotesHeadingEn = "## Notes for the reviewer"
    /// Every heading the app recognises, whatever the language of the meeting.
    public static let appendixHeadings = [appendixHeading, appendixHeadingEn]
    public static let reviewerNotesHeadings = [reviewerNotesHeading, reviewerNotesHeadingEn]
}

/// One entry of `acta sesiones --json`.
public struct SessionSummary: Decodable, Equatable, Identifiable {
    public let carpeta: String
    public let asunto: String
    public let inicio: String
    public let fin: String?
    public let soloLocal: Bool
    public let grabando: Bool
    public let transcripcion: Bool
    public let acta: Bool
    public let audio: Bool

    enum CodingKeys: String, CodingKey {
        case carpeta, asunto, inicio, fin, grabando, transcripcion, acta, audio
        case soloLocal = "solo_local"
    }

    public static func decodeList(_ data: Data) throws -> [SessionSummary] {
        try JSONDecoder().decode([SessionSummary].self, from: data)
    }

    public var id: String { carpeta }
    public var folder: URL { URL(fileURLWithPath: carpeta) }
    public var folderName: String { folder.lastPathComponent }
    public var minutesFile: URL { folder.appendingPathComponent("acta.md") }
    public var transcriptFile: URL { folder.appendingPathComponent("transcripcion.txt") }

    /// Its result exists: the acta, or the transcript in solo local (as `acta pendientes` sees it).
    private var hasResult: Bool { soloLocal ? transcripcion : acta }
    /// Half-processed: «Por terminar» in the menu bar, «Reintentar» in the window.
    public var isUnfinished: Bool { !grabando && !hasResult }
    public var canRetry: Bool { isUnfinished }

    public var stateLabel: String {
        if grabando { return L("grabando", "recording") }
        if acta { return L("acta lista", "minutes ready") }
        if transcripcion { return soloLocal ? L("transcrita, solo local", "transcribed, local only") : L("falta el acta", "minutes missing") }
        return L("sin transcribir", "not transcribed")
    }
    /// Mirrors `acta borrar`: never the live recording.
    public var canTrash: Bool { !grabando }
    public var canRename: Bool { !grabando }

    /// Rounded like the acta header (acta/minutes.py), at least 1.
    public var durationMinutes: Int? {
        guard let fin, let start = Self.localDate(inicio), let end = Self.localDate(fin) else { return nil }
        return max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
    }

    /// The CLI writes local ISO times without zone (`datetime.now().isoformat()`).
    static func localDate(_ iso: String) -> Date? {
        guard iso.count >= 19 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: String(iso.prefix(19)))
    }
}

/// The text to paste into a mail: the acta without the transcript appendix and without the
/// reviewer notes; every other byte stays as written.
public enum ShareCopy {
    public static func strip(_ markdown: String) -> String {
        var lines = lines(of: markdown)
        var changed = false
        if let appendix = headingIndex(ActaFormat.appendixHeadings, in: lines) {
            lines = trimmedTail(Array(lines[..<appendix])) + [""]
            changed = true
        }
        if let notes = headingIndex(ActaFormat.reviewerNotesHeadings, in: lines) {
            let after = nextHeading(after: notes, in: lines).map { Array(lines[$0...]) } ?? []
            lines = trimmedTail(Array(lines[..<notes])) + [""] + after
            changed = true
        }
        let noNotes = removeNotes(lines)
        let cleaned = dropEmptyColumns(removeTimestamps(noNotes), original: noNotes)
        if cleaned != lines { lines = cleaned; changed = true }
        return changed ? lines.joined(separator: "\n") : markdown
    }

    /// A colon is required, inside or right after the emphasis: «*Nota* importante…» is text.
    nonisolated(unsafe) static let noteStart =
        #/^\s*(\*\*|__|\*|_)(notas?|notes?)(:(\*\*|__|\*|_)|(\*\*|__|\*|_):)(\s|$)/#.ignoresCase()

    /// Free-form notes Claude writes for the reviewer (`_Nota:_ …`, `*Nota:*`, `**Note:**`): the
    /// whole paragraph stays in the app but never goes into the shared copy. A `---` rule left
    /// doubled or dangling by the removal goes too.
    static func removeNotes(_ lines: [String]) -> [String] {
        var result: [String] = []
        var fenced = false
        var removed = false
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if isFence(line) { fenced.toggle() }
            guard !fenced, line.firstMatch(of: noteStart) != nil else { result.append(line); index += 1; continue }
            removed = true
            // The paragraph ends at a blank line or where another block starts (a table, a
            // heading, a code fence), which then stays.
            index += 1
            while index < lines.count, !isBlank(lines[index]), !startsBlock(lines[index]) { index += 1 }
            if index < lines.count, startsBlock(lines[index]) { continue }
            if index < lines.count { index += 1 }  // the blank line after the paragraph
        }
        guard removed else { return lines }
        var collapsed: [String] = []
        for line in result {
            if isRule(line), let previous = collapsed.last(where: { !isBlank($0) }), isRule(previous) { continue }
            collapsed.append(line)
        }
        if collapsed.last(where: { !isBlank($0) }).map(isRule) == true {
            collapsed = trimmedTail(collapsed) + [""]
        }
        return collapsed
    }

    static func startsBlock(_ line: String) -> Bool {
        isTableRow(line) || isFence(line) || line.trimmingCharacters(in: .whitespaces).hasPrefix("#")
    }

    static func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    static func isRule(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespacesAndNewlines) == "---" }

    nonisolated(unsafe) static let timestamp =
        #/ *\[\d{2}:[0-5]\d:[0-5]\d(?:\s*[-–]\s*\d{2}:[0-5]\d:[0-5]\d)?\]/#

    /// `[hh:mm:ss]` and spans `[hh:mm:ss-hh:mm:ss]` only make sense next to the transcript: the
    /// shared copy drops them (and the space before each), outside code blocks.
    static func removeTimestamps(_ lines: [String]) -> [String] {
        var fenced = false
        return lines.map { line in
            if isFence(line) { fenced.toggle(); return line }
            return fenced ? line : outsideInlineCode(line) { $0.replacing(timestamp, with: "") }
        }
    }

    /// Applies `change` to the parts of a line outside `code spans` (matching backtick runs).
    static func outsideInlineCode(_ line: String, _ change: (String) -> String) -> String {
        var result = ""
        var rest = Substring(line)
        while let open = rest.firstIndex(of: "`") {
            let run = rest[open...].prefix { $0 == "`" }
            let afterOpen = rest.index(open, offsetBy: run.count)
            guard let close = rest[afterOpen...].range(of: String(run)) else { break }
            result += change(String(rest[..<open])) + rest[open..<close.upperBound]
            rest = rest[close.upperBound...]
        }
        return result + change(String(rest))
    }

    /// A table column that only held timestamps (the «Ref.» of the actions) would stay empty:
    /// it is removed; columns with any text left are kept.
    static func dropEmptyColumns(_ lines: [String], original: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        var fenced = false
        while index < lines.count {
            if isFence(lines[index]) { fenced.toggle() }
            guard !fenced, isTableRow(lines[index]), index + 1 < lines.count, isSeparator(lines[index + 1]) else {
                result.append(lines[index]); index += 1; continue
            }
            var end = index + 2
            while end < lines.count, isTableRow(lines[end]) { end += 1 }
            result += dropEmptyColumns(table: Array(lines[index..<end]), original: Array(original[index..<end]))
            index = end
        }
        return result
    }

    /// Only columns emptied by removing timestamps go: a column that was already empty stays.
    static func dropEmptyColumns(table: [String], original: [String]) -> [String] {
        let rows = table.map(cells)
        let width = rows[0].count
        let body = rows.dropFirst(2)
        let before = original.map(cells).dropFirst(2)
        let empty = (0..<width).filter { column in
            !body.isEmpty && body.allSatisfy { column >= $0.count || $0[column].isEmpty }
                && before.contains { column < $0.count && !$0[column].isEmpty }
        }
        guard !empty.isEmpty, empty.count < width else { return table }
        return zip(table, rows).enumerated().map { position, pair in
            let (line, row) = pair
            let kept = row.enumerated().filter { !empty.contains($0.offset) }.map(\.element)
            let cr = line.hasSuffix("\r") ? "\r" : ""
            return position == 1 ? "|" + kept.joined(separator: "|") + "|" + cr
                                 : "| " + kept.joined(separator: " | ") + " |" + cr
        }
    }

    static func isTableRow(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("|")
    }

    static func isSeparator(_ line: String) -> Bool {
        let row = cells(line)
        return !row.isEmpty && row.allSatisfy { cell in
            !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" } && cell.contains("-")
        }
    }

    static func cells(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        // `\|` is a pipe inside a cell, not a column border.
        var cells: [String] = []
        var current = ""
        var escaped = false
        for character in text {
            if character == "|", !escaped {
                cells.append(current)
                current = ""
            } else {
                current.append(character)
            }
            escaped = character == "\\" && !escaped
        }
        cells.append(current)
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Lines split on LF only, so a CRLF line keeps its "\r" and joining with "\n" restores every
    /// byte. (Splitting a String on the Character "\n" misses CRLF: "\r\n" is one grapheme.)
    public static func lines(of text: String) -> [String] {
        text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// First line equal to `heading` outside fenced code blocks (``` or ~~~; LF or CRLF).
    static func headingIndex(_ heading: String, in lines: [String]) -> Int? {
        headingIndex([heading], in: lines)
    }

    /// First line equal to any of `headings` (the same heading in each language).
    static func headingIndex(_ headings: [String], in lines: [String]) -> Int? {
        var fenced = false
        for (index, line) in lines.enumerated() {
            if isFence(line) { fenced.toggle(); continue }
            if !fenced && headings.contains(line.trimmingCharacters(in: .whitespacesAndNewlines)) { return index }
        }
        return nil
    }

    static func nextHeading(after start: Int, in lines: [String]) -> Int? {
        var fenced = false
        for index in (start + 1)..<lines.count {
            let line = lines[index]
            if isFence(line) { fenced.toggle(); continue }
            if !fenced && line.hasPrefix("## ") { return index }
        }
        return nil
    }

    static func isFence(_ line: String) -> Bool {
        let trimmed = line.drop { $0 == " " }
        return trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
    }

    /// Drops the blank lines and the `---` rule left in front of a removed block.
    static func trimmedTail(_ lines: [String]) -> [String] {
        var result = lines
        func dropBlanks() { while let last = result.last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.removeLast() } }
        dropBlanks()
        if result.last?.trimmingCharacters(in: .whitespacesAndNewlines) == "---" { result.removeLast() }
        dropBlanks()
        return result
    }
}

/// `[hh:mm:ss]` citations in an acta.
public struct Timestamp: Equatable {
    public let range: Range<String.Index>
    public let seconds: Int
}

public enum Timestamps {
    /// `[hh:mm:ss]`, or a span `[hh:mm:ss-hh:mm:ss]` (hyphen or en dash) whose two ends both jump.
    nonisolated(unsafe) static let pattern =
        #/\[(\d{2}):([0-5]\d):([0-5]\d)(?:\s*[-–]\s*(\d{2}):([0-5]\d):([0-5]\d))?\]/#

    public static func find(in text: String) -> [Timestamp] {
        text.matches(of: pattern).flatMap { match -> [Timestamp] in
            let start = Int(match.1)! * 3600 + Int(match.2)! * 60 + Int(match.3)!
            guard let hours = match.4, let minutes = match.5, let seconds = match.6 else {
                return [Timestamp(range: match.range, seconds: start)]
            }
            return [Timestamp(range: match.range.lowerBound..<match.3.endIndex, seconds: start),
                    Timestamp(range: hours.startIndex..<match.range.upperBound,
                              seconds: Int(hours)! * 3600 + Int(minutes)! * 60 + Int(seconds)!)]
        }
    }

    public static func format(_ seconds: Int) -> String {
        String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

/// One line of transcripcion.txt: `[hh:mm:ss] Yo|Otros|?: texto` (acta/transcript.py).
public struct TranscriptLine: Equatable {
    public enum Speaker: Equatable { case yo, otros, unknown }

    public let seconds: Int
    public let speaker: Speaker
    public let text: String

    nonisolated(unsafe) static let pattern = #/^\[(\d{2}):(\d{2}):(\d{2})\] (Yo|Otros|\?): (.*)$/#

    public static func parse(_ line: Substring) -> TranscriptLine? {
        guard let match = line.wholeMatch(of: pattern) else { return nil }
        let speaker: Speaker = match.4 == "Yo" ? .yo : match.4 == "Otros" ? .otros : .unknown
        return TranscriptLine(seconds: Int(match.1)! * 3600 + Int(match.2)! * 60 + Int(match.3)!,
                              speaker: speaker, text: String(match.5))
    }

    public static func parseAll(_ transcript: String) -> [TranscriptLine] {
        transcript.split(whereSeparator: \.isNewline).compactMap(parse)
    }

    /// The last line starting at or before `seconds` (the first line if all start later).
    public static func lineIndex(for seconds: Int, in lines: [TranscriptLine]) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0, high = lines.count - 1, found = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].seconds <= seconds { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        return found
    }
}

/// Local search, case- and accent-insensitive ("decision" finds "Decisión").
public enum Search {
    public static func matches(query: String, in text: String) -> Int {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var start = text.startIndex
        while let found = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex) {
            count += 1
            start = found.upperBound
        }
        return count
    }

    /// Sidebar count for one session: the acta without its appendix (a copy of the transcript)
    /// plus transcripcion.txt.
    public static func sessionMatches(query: String, acta: String?, transcript: String?) -> Int {
        var lines = ShareCopy.lines(of: acta ?? "")
        if let appendix = ShareCopy.headingIndex(ActaFormat.appendixHeadings, in: lines) {
            lines = Array(lines[..<appendix])
        }
        return matches(query: query, in: lines.joined(separator: "\n")) + matches(query: query, in: transcript ?? "")
    }

    public static func lineIndices(query: String, in lines: [TranscriptLine]) -> [Int] {
        lines.indices.filter { matches(query: query, in: lines[$0].text) > 0 }
    }
}

/// Where the sessions live, resolved like acta/config.py (ACTA_DIR, else ~/Actas).
public enum ActaPaths {
    /// A path as the user reads it: under the home folder it starts with `~`.
    public static func displayPath(_ path: String, home: String = NSHomeDirectory()) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    public static func actasDir(environment: [String: String] = ProcessInfo.processInfo.environment,
                                home: String = NSHomeDirectory()) -> URL {
        guard let raw = environment["ACTA_DIR"], !raw.isEmpty else {
            return URL(fileURLWithPath: home).appendingPathComponent("Actas")
        }
        if raw == "~" { return URL(fileURLWithPath: home) }
        if raw.hasPrefix("~/") { return URL(fileURLWithPath: home).appendingPathComponent(String(raw.dropFirst(2))) }
        return URL(fileURLWithPath: raw)
    }
}

/// The sidebar: a history grouped by month, newest first as `acta sesiones` returns them,
/// filtered by subject or by matches inside acta.md + transcripcion.txt.
public enum SessionList {
    public struct Row: Identifiable, Equatable {
        public let session: SessionSummary
        public let matches: Int?
        public var id: String { session.id }

        public init(session: SessionSummary, matches: Int?) {
            self.session = session
            self.matches = matches
        }

        public var subtitle: String {
            var parts: [String] = []
            if session.inicio.count >= 10 {
                let date = session.inicio.prefix(10).split(separator: "-")
                if date.count == 3 { parts.append("\(date[2])/\(date[1])") }
            }
            if session.grabando { parts.append(L("grabando", "recording")) }
            else if let minutes = session.durationMinutes { parts.append("\(minutes) min") }
            return parts.joined(separator: " · ")
        }
    }

    public struct Section: Identifiable, Equatable {
        public let title: String
        public let rows: [Row]
        public var id: String { title }
    }

    public static func sections(_ sessions: [SessionSummary], query: String,
                                contentMatches: [String: Int]) -> [Section] {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let rows: [Row] = sessions.compactMap { session in
            guard searching else { return Row(session: session, matches: nil) }
            let total = Search.matches(query: query, in: session.asunto) + (contentMatches[session.id] ?? 0)
            return total > 0 ? Row(session: session, matches: total) : nil
        }
        var sections: [Section] = []
        for row in rows {
            let title = monthTitle(row.session.inicio)
            if sections.last?.title == title {
                sections[sections.count - 1] = Section(title: title, rows: sections[sections.count - 1].rows + [row])
            } else {
                sections.append(Section(title: title, rows: [row]))
            }
        }
        return sections
    }

    static var months: [String] {
        L("Enero|Febrero|Marzo|Abril|Mayo|Junio|Julio|Agosto|Septiembre|Octubre|Noviembre|Diciembre",
          "January|February|March|April|May|June|July|August|September|October|November|December")
            .components(separatedBy: "|")
    }

    /// "Diciembre 2026" ("December 2026") from "2026-12-01T…"; "Sin fecha" when it cannot be read.
    static func monthTitle(_ inicio: String) -> String {
        let parts = inicio.prefix(7).split(separator: "-")
        guard parts.count == 2, let month = Int(parts[1]), (1...12).contains(month) else { return L("Sin fecha", "No date") }
        return "\(months[month - 1]) \(parts[0])"
    }

    /// The menu bar «Recientes»: the latest finished sessions (acta, or transcript in solo local).
    public static func recent(_ sessions: [SessionSummary], limit: Int) -> [SessionSummary] {
        Array(sessions.filter { !$0.grabando && !$0.isUnfinished }.prefix(limit))
    }

    /// The menu bar «Por terminar»: half-processed sessions.
    public static func unfinished(_ sessions: [SessionSummary]) -> [SessionSummary] {
        sessions.filter(\.isUnfinished)
    }
}

/// What the Acta page may do when a link is followed: timestamps jump inside the app, web
/// links open in the browser when the user clicks them, anything else is refused.
public enum LinkPolicy: Equatable {
    case allow, cancel, jump(seconds: Int), openExternally(URL)

    public static func decide(_ url: URL, userClicked: Bool) -> LinkPolicy {
        switch url.scheme?.lowercased() {
        case "acta-t":
            guard let seconds = Int(url.absoluteString.dropFirst("acta-t:".count)), seconds >= 0 else { return .cancel }
            return .jump(seconds: seconds)
        case "http", "https":
            return userClicked ? .openExternally(url) : .cancel
        case "about":
            return url.absoluteString == "about:blank" && !userClicked ? .allow : .cancel
        default:
            return .cancel
        }
    }
}

/// The audio the player uses: reunion.m4a, else the stereo WAV of a session still being processed.
public enum AudioSource {
    public static func file(in folder: URL) -> URL? {
        ["reunion.m4a", "reunion.wav"].map { folder.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
