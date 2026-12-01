import Foundation
import Markdown

/// acta.md → HTML for the Acta tab: swift-markdown parses (GFM tables), `HTMLFormatter` writes,
/// then `[hh:mm:ss]` become `acta-t:SECONDS` links, the reviewer notes are highlighted and the
/// appendix is folded. Raw HTML in the Markdown is shown as text: the page never runs content.
public enum ActaRenderer {
    public static func page(_ markdown: String) -> String {
        page(markdown, highlight: "").html
    }

    /// The page with every match of the sidebar search marked (`<mark id="mN">`) in the acta,
    /// not in the folded appendix: the Transcripción tab shows those.
    public static func page(_ markdown: String, highlight query: String) -> (html: String, matches: Int) {
        let (content, matches) = rendered(markdown, highlight: query)
        return (wrap(content), matches)
    }

    static func wrap(_ body: String) -> String {
        "<!doctype html>\n<html><head><meta charset=\"utf-8\">"
            + "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\">"
            + "<meta name=\"color-scheme\" content=\"light dark\"><style>\(stylesheet)</style></head>"
            + "<body>\n\(body)</body></html>\n"
    }

    public static func body(_ markdown: String) -> String {
        rendered(markdown, highlight: "").html
    }

    static func rendered(_ markdown: String, highlight query: String) -> (html: String, matches: Int) {
        let lines = ShareCopy.lines(of: markdown)
        let appendix = ShareCopy.headingIndex(ActaFormat.appendixHeadings, in: lines) ?? lines.count
        let head = Array(lines[..<appendix])
        var html = ""
        if let notes = ShareCopy.headingIndex(ActaFormat.reviewerNotesHeadings, in: head) {
            let end = ShareCopy.nextHeading(after: notes, in: head) ?? head.count
            html += render(ShareCopy.trimmedTail(Array(head[..<notes])))
            html += "<aside class=\"revisor\">" + render(ShareCopy.trimmedTail(Array(head[notes..<end]))) + "</aside>\n"
            html += render(Array(head[end...]))
        } else {
            html += render(head)
        }
        let marked = Highlighter.mark(linkTimestamps(html), query: query)
        var result = marked.html
        if appendix < lines.count {
            let title = lines[appendix].trimmingCharacters(in: .whitespacesAndNewlines).dropFirst(3)
            result += linkTimestamps("<details class=\"anexo\"><summary>\(title)</summary>\n"
                + render(Array(lines[(appendix + 1)...])) + "</details>\n")
        }
        return (result, marked.count)
    }

    /// HTML for the pasteboard (Mail, Outlook): the share copy, no app links, tables with
    /// attributes because mail clients drop stylesheets.
    public static func shareHTML(_ markdown: String) -> String {
        let lines = ShareCopy.lines(of: ShareCopy.strip(markdown))
        let html = render(lines).replacingOccurrences(
            of: "<table>", with: #"<table border="1" cellpadding="4" cellspacing="0" style="border-collapse:collapse">"#)
        return "<meta charset=\"utf-8\">" + html
    }

    static func render(_ lines: [String]) -> String {
        let text = lines.joined(separator: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var sanitizer = EscapeLeaves()
        let document = sanitizer.visit(Document(parsing: text)) ?? Document()
        return HTMLFormatter.format(document)
    }

    /// Replaces `[hh:mm:ss]` in text only, never inside a tag.
    public static func linkTimestamps(_ html: String) -> String {
        var output = ""
        output.reserveCapacity(html.utf8.count + html.utf8.count / 8)
        var index = html.startIndex
        while index < html.endIndex {
            if html[index] == "<", let close = html[index...].firstIndex(of: ">") {
                output += html[index...close]
                index = html.index(after: close)
                continue
            }
            let next = html[index...].firstIndex(of: "<") ?? html.endIndex
            output += linkText(html[index..<next])
            index = next
        }
        return output
    }

    static func linkText(_ text: Substring) -> String {
        let string = String(text)
        var output = ""
        var last = string.startIndex
        for stamp in Timestamps.find(in: string) {
            output += string[last..<stamp.range.lowerBound]
            output += "<a href=\"acta-t:\(stamp.seconds)\" class=\"t\">\(string[stamp.range])</a>"
            last = stamp.range.upperBound
        }
        return output + string[last...]
    }

    static let stylesheet = """
    :root { color-scheme: light dark; --fg: #1d1d1f; --muted: #6e6e73; --line: #d2d2d7; --accent: #0a66d6;
      --note: #fff6d6; --note-line: #e8c547; }
    @media (prefers-color-scheme: dark) { :root { --fg: #f5f5f7; --muted: #a1a1a6; --line: #3a3a3c;
      --accent: #4ea1ff; --note: #3a3220; --note-line: #a8892c; } }
    body { font: 13px/1.5 -apple-system, system-ui, sans-serif; color: var(--fg); margin: 20px 28px;
      max-width: 860px; background: transparent; }
    h1 { font-size: 20px; margin: 0 0 8px; } h2 { font-size: 15px; margin: 22px 0 6px; }
    h3 { font-size: 13px; } p, ul, ol { margin: 6px 0; } blockquote { color: var(--muted);
      margin: 6px 0; padding-left: 10px; border-left: 3px solid var(--line); }
    table { border-collapse: collapse; margin: 8px 0; font-size: 12px; }
    th, td { border: 1px solid var(--line); padding: 3px 7px; text-align: left; vertical-align: top; }
    th { font-weight: 600; } hr { border: 0; border-top: 1px solid var(--line); margin: 18px 0; }
    a { color: var(--accent); text-decoration: none; } a:hover { text-decoration: underline; }
    a.t { font: 11px ui-monospace, SFMono-Regular, monospace; white-space: nowrap; }
    a.t.actual { background: var(--note); border-radius: 3px; }
    mark { background: rgba(255, 214, 10, 0.35); color: inherit; border-radius: 2px; }
    mark.actual { background: rgba(255, 159, 10, 0.75); outline: 1px solid rgba(255, 159, 10, 0.9); }
    aside.revisor { background: var(--note); border-left: 4px solid var(--note-line); border-radius: 6px;
      padding: 2px 14px; margin: 16px 0; } aside.revisor h2 { margin-top: 10px; }
    details.anexo { margin-top: 22px; border-top: 1px solid var(--line); padding-top: 8px; }
    details.anexo summary { cursor: pointer; font-weight: 600; color: var(--muted); }
    pre { font: 11.5px/1.45 ui-monospace, SFMono-Regular, monospace; white-space: pre-wrap; }
    code { font-family: ui-monospace, SFMono-Regular, monospace; }
    """
}

/// swift-markdown's `HTMLFormatter` writes text, code and attributes verbatim (checked on 0.9.0:
/// `<script>` in a code block comes out as markup). Every leaf is escaped here before formatting,
/// and HTML written in the Markdown (by Claude or by hand) becomes visible text.
struct EscapeLeaves: MarkupRewriter {
    static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for character in text {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(character)
            }
        }
        return out
    }

    mutating func visitText(_ text: Text) -> Markup? { Text(Self.escape(text.string)) }

    mutating func visitInlineCode(_ code: InlineCode) -> Markup? { InlineCode(Self.escape(code.code)) }

    mutating func visitCodeBlock(_ block: CodeBlock) -> Markup? {
        CodeBlock(language: block.language.map(Self.escape), Self.escape(block.code))
    }

    mutating func visitHTMLBlock(_ html: HTMLBlock) -> Markup? {
        Paragraph(Text(Self.escape(html.rawHTML.trimmingCharacters(in: .newlines))))
    }

    mutating func visitInlineHTML(_ inlineHTML: InlineHTML) -> Markup? { Text(Self.escape(inlineHTML.rawHTML)) }

    mutating func visitSymbolLink(_ symbolLink: SymbolLink) -> Markup? {
        InlineCode(Self.escape(symbolLink.destination ?? ""))
    }

    mutating func visitInlineAttributes(_ attributes: InlineAttributes) -> Markup? {
        let children = attributes.children.compactMap { visit($0) as? InlineMarkup }
        return Emphasis(children)  // attributes dropped, text kept
    }

    mutating func visitLink(_ link: Link) -> Markup? {
        // Only web and mail links stay links (also in the copy pasted into a mail).
        let scheme = link.destination.flatMap { URL(string: $0)?.scheme?.lowercased() }
        guard let scheme, ["http", "https", "mailto"].contains(scheme) else {
            return Text(Self.escape(link.plainText))
        }
        var copy = link
        copy.destination = link.destination.map(Self.escape)
        copy.title = link.title.map(Self.escape)
        return defaultVisit(copy)
    }

    mutating func visitImage(_ image: Image) -> Markup? {
        // No remote or local images in an acta page: keep the alt text only.
        Text(Self.escape(image.plainText))
    }
}

/// Marks search matches in rendered HTML: text only (never inside a tag or an entity),
/// case- and accent-insensitive like `Search`.
public enum Highlighter {
    public static func mark(_ html: String, query: String) -> (html: String, count: Int) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return (html, 0) }
        var output = ""
        var count = 0
        var index = html.startIndex
        while index < html.endIndex {
            let character = html[index]
            if character == "<", let close = html[index...].firstIndex(of: ">") {
                output += html[index...close]
                index = html.index(after: close)
            } else if character == "&", let semicolon = html[index...].prefix(12).firstIndex(of: ";") {
                output += html[index...semicolon]
                index = html.index(after: semicolon)
            } else {
                let end = html[index...].firstIndex { $0 == "<" || $0 == "&" } ?? html.endIndex
                let end2 = end == index ? html.index(after: index) : end
                output += markPlain(html[index..<end2], needle: needle, count: &count)
                index = end2
            }
        }
        return (output, count)
    }

    static func markPlain(_ text: Substring, needle: String, count: inout Int) -> String {
        var output = ""
        var start = text.startIndex
        while let found = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex) {
            output += text[start..<found.lowerBound]
            output += "<mark id=\"m\(count)\">\(text[found])</mark>"
            count += 1
            start = found.upperBound
        }
        return output + text[start...]
    }
}
