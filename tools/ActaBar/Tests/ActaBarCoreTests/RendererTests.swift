import Foundation
import XCTest
@testable import ActaBarCore

final class RendererTests: XCTestCase {
    let acta = """
    # Acta · Demo

    ## 2. Decisiones

    1. Publicar el viernes. [00:01:04] [01:30:36]

    | Acción | Responsable | Ref. |
    |---|---|---|
    | Enviar spec | Yo | [00:01:02] |

    Texto con <script>alert(1)</script> en línea.

    <div onclick="x()">bloque</div>

    ## Notas para el revisor

    - he omitido algo

    ---

    ## Anexo: transcripción automática

    > Copia literal

    ```text
    [00:00:00] Otros: <script>alert(2)</script>
    [00:01:04] Yo: vale
    ```

    """

    func testRendersTablesAndLinksEveryTimestamp() {
        let html = ActaRenderer.body(acta)
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains(#"<a href="acta-t:64" class="t">[00:01:04]</a>"#))
        XCTAssertTrue(html.contains(#"<a href="acta-t:5436" class="t">[01:30:36]</a>"#))
        XCTAssertTrue(html.contains(#"<a href="acta-t:62" class="t">[00:01:02]</a>"#))
        XCTAssertTrue(html.contains(#"<a href="acta-t:0" class="t">[00:00:00]</a>"#), "appendix lines link too")
    }

    func testFoldsTheAppendixClosed() {
        let html = ActaRenderer.body(acta)
        let details = html.range(of: "<details class=\"anexo\"><summary>Anexo: transcripción automática</summary>")
        XCTAssertNotNil(details)
        XCTAssertFalse(html.contains("<details open"))
        XCTAssertTrue(html[details!.upperBound...].contains("Otros:"))
        XCTAssertTrue(html.hasSuffix("</details>\n"))
    }

    func testHighlightsTheReviewerNotesBlock() {
        let html = ActaRenderer.body(acta)
        guard let aside = html.range(of: "<aside class=\"revisor\">") else { return XCTFail(html) }
        let inside = html[aside.upperBound...]
        XCTAssertTrue(inside.hasPrefix("<h2>Notas para el revisor</h2>"))
        XCTAssertTrue(inside.contains("he omitido algo"))
        XCTAssertLessThan(inside.range(of: "</aside>")!.lowerBound, inside.range(of: "<details")!.lowerBound)
    }

    func testRawHtmlAndTranscriptTextStayText() {
        let html = ActaRenderer.body(acta)
        XCTAssertFalse(html.lowercased().contains("<script"))
        XCTAssertFalse(html.contains("<div onclick"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(2)&lt;/script&gt;"))
    }

    func testCodeLinksAndImagesCannotInjectMarkup() {
        let html = ActaRenderer.body("`<i>` [l](http://x?a=1&b=\"2\") ![x](file:///etc/passwd \"t\") & <\n")
        XCTAssertTrue(html.contains("<code>&lt;i&gt;</code>"), html)
        XCTAssertTrue(html.contains(#"href="http://x?a=1&amp;b=&quot;2&quot;""#), html)
        XCTAssertFalse(html.contains("<img"), html)
        XCTAssertTrue(html.contains("&amp; &lt;"), html)
    }

    func testPageForbidsScriptsAndRemoteLoads() {
        XCTAssertTrue(ActaRenderer.page("x").contains("Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\""))
    }

    func testTimestampsInsideTagsAreLeftAlone() {
        XCTAssertEqual(
            ActaRenderer.linkTimestamps(#"<img alt="[00:00:01]">[00:00:02]"#),
            #"<img alt="[00:00:01]"><a href="acta-t:2" class="t">[00:00:02]</a>"#
        )
    }

    func testPageIsSelfContainedWithLightAndDarkStyles() {
        let page = ActaRenderer.page(acta)
        XCTAssertTrue(page.hasPrefix("<!doctype html>"))
        XCTAssertTrue(page.contains("<meta charset=\"utf-8\">"))
        XCTAssertTrue(page.contains("prefers-color-scheme: dark"))
        XCTAssertFalse(page.contains("http://") || page.contains("https://") || page.contains("<script"))
    }
}

final class HighlightTests: XCTestCase {
    func testMarksMatchesInTextOnlyIgnoringCaseAndAccents() {
        let (html, count) = Highlighter.mark(#"<p>Decisión: <a href="acta-t:1" title="decision">decision</a> &amp; DECISION</p>"#, query: "decision")
        XCTAssertEqual(count, 3)
        XCTAssertEqual(html, #"<p><mark id="m0">Decisión</mark>: <a href="acta-t:1" title="decision"><mark id="m1">decision</mark></a> &amp; <mark id="m2">DECISION</mark></p>"#)
    }

    func testNeverMarksInsideEntities() {
        let (html, count) = Highlighter.mark("<p>a &amp; b &lt;amp&gt;</p>", query: "amp")
        XCTAssertEqual(count, 1)
        XCTAssertEqual(html, #"<p>a &amp; b &lt;<mark id="m0">amp</mark>&gt;</p>"#)
    }

    func testAnEmptyQueryChangesNothing() {
        XCTAssertEqual(Highlighter.mark("<p>x</p>", query: "  ").html, "<p>x</p>")
    }

    func testThePageMarksTheActaButNotTheAppendix() {
        let markdown = "# Acta\n\nGrafana y grafana.\n\n---\n\n## Anexo: transcripción automática\n\n```text\n[00:00:01] Yo: grafana\n```\n"
        let page = ActaRenderer.page(markdown, highlight: "grafana")
        XCTAssertEqual(page.matches, 2)
        XCTAssertEqual(page.html.components(separatedBy: "<mark").count - 1, 2)
        XCTAssertEqual(ActaRenderer.page(markdown, highlight: "").matches, 0)
        XCTAssertEqual(ActaRenderer.page(markdown, highlight: "").html, ActaRenderer.page(markdown))
    }
}
