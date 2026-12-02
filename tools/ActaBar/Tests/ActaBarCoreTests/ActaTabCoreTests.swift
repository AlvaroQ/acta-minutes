import Foundation
import XCTest
@testable import ActaBarCore

final class LinkPolicyTests: XCTestCase {
    func testTimestampLinksJump() {
        XCTAssertEqual(LinkPolicy.decide(URL(string: "acta-t:64")!, userClicked: true), .jump(seconds: 64))
        XCTAssertEqual(LinkPolicy.decide(URL(string: "acta-t:x")!, userClicked: true), .cancel)
    }

    func testAnalysisLinksAreGone() {
        XCTAssertEqual(LinkPolicy.decide(URL(string: "acta-a:a1")!, userClicked: true), .cancel)
    }

    func testOnlyWebLinksOpenOutsideAndOnlyWhenClicked() {
        let web = URL(string: "https://example.com/a")!
        XCTAssertEqual(LinkPolicy.decide(web, userClicked: true), .openExternally(web))
        XCTAssertEqual(LinkPolicy.decide(web, userClicked: false), .cancel)
        XCTAssertEqual(LinkPolicy.decide(URL(string: "javascript:alert(1)")!, userClicked: true), .cancel)
        XCTAssertEqual(LinkPolicy.decide(URL(string: "file:///etc/passwd")!, userClicked: true), .cancel)
    }

    func testTheInitialPageLoads() {
        XCTAssertEqual(LinkPolicy.decide(URL(string: "about:blank")!, userClicked: false), .allow)
    }
}

final class ShareHTMLTests: XCTestCase {
    func testShareHtmlHasNoAppendixNotesOrAppLinksAndBorderedTables() {
        let markdown = "# Acta\n\n| A | B |\n|---|---|\n| x | [00:01:02] |\n\n## Notas para el revisor\n\nnota\n\n---\n\n## Anexo: transcripción automática\n\n```text\n[00:00:00] Yo: hola\n```\n"
        let html = ActaRenderer.shareHTML(markdown)
        XCTAssertFalse(html.contains("acta-t:"))
        XCTAssertFalse(html.contains("Anexo"))
        XCTAssertFalse(html.contains("nota"))
        XCTAssertFalse(html.contains("[00:01:02]"))
        XCTAssertTrue(html.contains(#"<table border="1" cellpadding="4" cellspacing="0" style="border-collapse:collapse">"#))
        XCTAssertTrue(html.hasPrefix("<meta charset=\"utf-8\">"))
    }
}

final class AudioSourceTests: XCTestCase {
    func testPrefersTheArchiveThenTheStereoWav() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(AudioSource.file(in: dir))
        try Data().write(to: dir.appendingPathComponent("reunion.wav"))
        XCTAssertEqual(AudioSource.file(in: dir)?.lastPathComponent, "reunion.wav")
        try Data().write(to: dir.appendingPathComponent("reunion.m4a"))
        XCTAssertEqual(AudioSource.file(in: dir)?.lastPathComponent, "reunion.m4a")
    }
}

final class ShareCopyTimestampTests: XCTestCase {
    func testRemovesEveryTimestampAndTheSpaceBeforeIt() {
        XCTAssertEqual(ShareCopy.strip("1. Publicar el viernes. [00:01:04] [01:30:36]\n- Riesgo [00:15:20], otro.\n"),
                       "1. Publicar el viernes.\n- Riesgo, otro.\n")
    }

    func testDropsATableColumnLeftEmptyAndKeepsTheRest() {
        let table = "| Acción | Responsable | Ref. |\n|---|---|---|\n| Enviar spec | Ana | [00:10:00] [00:10:05] |\n| Otra | Luis | [00:20:00] |\n"
        XCTAssertEqual(ShareCopy.strip(table), "| Acción | Responsable |\n|---|---|\n| Enviar spec | Ana |\n| Otra | Luis |\n")
    }

    func testKeepsAColumnThatStillHasText() {
        let table = "| Acción | Ref. |\n|---|---|\n| A | [00:00:01] |\n| B | ver acta |\n"
        XCTAssertEqual(ShareCopy.strip(table), "| Acción | Ref. |\n|---|---|\n| A | |\n| B | ver acta |\n")
    }

    func testRemovesTimeSpansToo() {
        XCTAssertEqual(ShareCopy.strip("**Plazos** (~20 min) [00:12:05-00:31:40] [01:05:10]\n- Riesgo [00:01:00–00:02:00].\n"),
                       "**Plazos** (~20 min)\n- Riesgo.\n")
    }

    func testLeavesBracketsThatAreNotTimestampsAndCodeBlocks() {
        let text = "Ver [nota] y [1:2:3].\n\n```\n[00:00:01] literal\n```\n"
        XCTAssertEqual(ShareCopy.strip(text), text)
    }
}

final class ShareCopyNoteTests: XCTestCase {
    func testDropsAFreeFormNoteParagraphBeforeTheAppendix() {
        let acta = "# A\n\n- riesgo\n\n---\n\n_Nota:_ he omitido algo\nque sigue aquí.\n\n---\n\n## Anexo: transcripción automática\n\n```text\nx\n```\n"
        XCTAssertEqual(ShareCopy.strip(acta), "# A\n\n- riesgo\n")
    }

    func testDropsNoteParagraphsAnywhereInEveryEmphasisStyle() {
        for marker in ["_Nota:_", "*Nota:*", "**Nota:**", "__Nota:__", "*Nota*:", "_Notas:_"] {
            let acta = "# A\n\nuno\n\n\(marker) privado\n\ndos\n"
            XCTAssertEqual(ShareCopy.strip(acta), "# A\n\nuno\n\ndos\n", marker)
        }
    }

    func testKeepsTextThatOnlyMentionsANote() {
        let acta = "# A\n\nLa Nota: no es privada si no va en cursiva.\n\nVer _nota_ adjunta.\n"
        XCTAssertEqual(ShareCopy.strip(acta), acta)
    }

    func testTheAppStillShowsTheNote() {
        XCTAssertTrue(ActaRenderer.body("# A\n\n_Nota:_ visible en la app\n").contains("visible en la app"))
    }
}
