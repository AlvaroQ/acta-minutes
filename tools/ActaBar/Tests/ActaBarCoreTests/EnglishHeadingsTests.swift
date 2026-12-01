@testable import ActaBarCore
import XCTest

/// Minutes of an English meeting (acta --idioma-acta en): same behaviour with the English headings.
final class EnglishHeadingsTests: XCTestCase {
    let body = "# Minutes · Demo\n\nDate: 2026-12-01\n\n## 1. Summary\n\nPlain text.\n"
    let appendix = "\n---\n\n## Appendix: automatic transcript\n\n```text\n[00:00:00] Yo: hello\n```\n"

    func testShareCopyRemovesAnInlineEnglishNote() {
        let acta = "Text.\n\n*Note:* check the date with legal.\n\nMore text.\n"
        XCTAssertEqual(ShareCopy.strip(acta), "Text.\n\nMore text.\n")
    }

    func testTheAppTellsTheSettingsCommandItsLanguageWithoutFixingTheSetting() {
        let english = ActaRunner.environment(for: .settings, base: ["PATH": "/x", "ACTA_INTERFAZ": "es"], language: .en)
        XCTAssertNil(english["ACTA_INTERFAZ"])
        XCTAssertEqual(english["LC_ALL"], "en_US.UTF-8")
        let spanish = ActaRunner.environment(for: .status, base: [:], language: .es)
        XCTAssertEqual(spanish["ACTA_INTERFAZ"], "es")
    }

    func testShareCopyRemovesTheEnglishAppendixAndReviewerNotes() {
        let notes = "\n---\n\n## Notes for the reviewer\n\n- I left something out\n"

        XCTAssertEqual(ShareCopy.strip(body + appendix), body)
        XCTAssertEqual(ShareCopy.strip(body + notes + appendix), body)
    }

    func testTheRendererFoldsTheEnglishAppendixAndSetsTheNotesApart() {
        let html = ActaRenderer.body(body + "\n## Notes for the reviewer\n\nnote\n" + appendix)

        XCTAssertTrue(html.contains("<details class=\"anexo\"><summary>Appendix: automatic transcript</summary>"), html)
        XCTAssertTrue(html.contains("<aside class=\"revisor\"><h2>Notes for the reviewer</h2>"), html)
    }

    func testSearchIgnoresTheEnglishAppendix() {
        XCTAssertEqual(Search.sessionMatches(query: "hello", acta: body + appendix, transcript: nil), 0)
    }
}
