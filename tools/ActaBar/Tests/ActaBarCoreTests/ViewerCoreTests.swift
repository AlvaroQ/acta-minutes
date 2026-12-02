import Foundation
import XCTest
@testable import ActaBarCore

final class SessionSummaryTests: XCTestCase {
    // An old validated session still carries validada/audio_hasta: they are ignored.
    let json = """
    [{"carpeta": "/A/2026-12-01-viva", "asunto": "Viva", "inicio": "2026-12-01T10:00:00", "solo_local": false,
      "grabando": true, "transcripcion": false, "acta": false, "audio": true},
     {"carpeta": "/A/2026-11-30-hecha", "asunto": "Hecha", "inicio": "2026-11-30T12:31:40.82", "fin": "2026-11-30T14:08:20.93",
      "solo_local": false, "grabando": false, "transcripcion": true, "acta": true, "validada": true, "audio": true,
      "audio_hasta": "2026-12-30T20:00:00.123456"},
     {"carpeta": "/A/2026-11-29-rota", "asunto": "Rota", "inicio": "2026-11-29T09:00:00", "fin": "2026-11-29T09:30:00",
      "solo_local": false, "grabando": false, "transcripcion": true, "acta": false, "audio": true}]
    """

    func testDecodesEverySessionWithOptionalDates() throws {
        let sessions = try SessionSummary.decodeList(Data(json.utf8))
        XCTAssertEqual(sessions.map(\.folderName), ["2026-12-01-viva", "2026-11-30-hecha", "2026-11-29-rota"])
        XCTAssertTrue(sessions[0].grabando)
        XCTAssertEqual(sessions[1].id, "/A/2026-11-30-hecha")
        XCTAssertEqual(sessions[1].durationMinutes, 97)
        XCTAssertNil(sessions[0].durationMinutes)
    }

    func testActionsMirrorTheCli() throws {
        let sessions = try SessionSummary.decodeList(Data(json.utf8))
        XCTAssertFalse(sessions[0].canTrash)
        XCTAssertFalse(sessions[0].canRename)
        XCTAssertTrue(sessions[1].canRename)
        XCTAssertFalse(sessions[0].canRetry)  // live
        XCTAssertFalse(sessions[1].canRetry)  // finished
        XCTAssertTrue(sessions[2].canRetry)   // transcript without acta
        XCTAssertTrue(sessions[2].isUnfinished)
        XCTAssertFalse(sessions[1].isUnfinished)
        XCTAssertEqual(sessions[1].stateLabel, "acta lista")
        XCTAssertEqual(sessions[2].stateLabel, "falta el acta")
    }

    func testRecentsAndUnfinishedForTheMenu() throws {
        let sessions = try SessionSummary.decodeList(Data(json.utf8))
        XCTAssertEqual(SessionList.recent(sessions, limit: 5).map(\.asunto), ["Hecha"])
        XCTAssertEqual(SessionList.unfinished(sessions).map(\.asunto), ["Rota"])
    }
}

final class ShareCopyTests: XCTestCase {
    let body = "# Acta · Demo\n\nFecha: 2026-12-01\n\n## 1. Resumen\n\nTexto sin marcas.\n"

    func testRemovesTheAppendixWrittenByActa() {
        let markdown = body + "\n---\n\n## Anexo: transcripción automática\n\n> Copia literal\n\n```text\n[00:00:00] Yo: hola\n```\n"
        XCTAssertEqual(ShareCopy.strip(markdown), body)
    }

    func testRemovesTheReviewerNotesBlockToo() {
        let markdown = body + "\n---\n\n## Notas para el revisor\n\n- he omitido algo\n"
            + "\n---\n\n## Anexo: transcripción automática\n\n```text\nx\n```\n"
        XCTAssertEqual(ShareCopy.strip(markdown), body)
    }

    func testKeepsSectionsAfterTheNotesBlock() {
        let markdown = body + "\n## Notas para el revisor\n\nnota\n\n## 5. Otros\n\nsigue\n"
        XCTAssertEqual(ShareCopy.strip(markdown), body + "\n## 5. Otros\n\nsigue\n")
    }

    func testLeavesAnActaWithoutEitherBlockUntouched() {
        XCTAssertEqual(ShareCopy.strip(body), body)
        XCTAssertEqual(ShareCopy.strip("sin salto final"), "sin salto final")
    }

    func testAHeadingInsideTheTranscriptDoesNotCount() {
        let markdown = body + "\n---\n\n## Anexo: transcripción automática\n\n```text\n## Notas para el revisor\n```\n"
        XCTAssertEqual(ShareCopy.strip(markdown), body)
    }
}

final class TimestampsTests: XCTestCase {
    func testFindsEveryTimestampWithItsSeconds() {
        let text = "Decisión [00:01:04] y [01:30:36]; no [1:2:3] ni [00:61:00]."
        let found = Timestamps.find(in: text)
        XCTAssertEqual(found.map(\.seconds), [64, 5436])
        XCTAssertEqual(found.map { String(text[$0.range]) }, ["[00:01:04]", "[01:30:36]"])
    }

    func testBothEndsOfATimeSpanJump() {
        let text = "Tema [00:12:05-00:31:40] y [00:01:00 – 00:02:00]."
        let found = Timestamps.find(in: text)
        XCTAssertEqual(found.map(\.seconds), [725, 1900, 60, 120])
        XCTAssertEqual(found.map { String(text[$0.range]) }, ["[00:12:05", "00:31:40]", "[00:01:00", "00:02:00]"])
    }
}

final class TranscriptLineTests: XCTestCase {
    let transcript = "[00:00:00] Otros: hola\n[00:00:08] Yo: ¿qué tal?\nlínea suelta\n[00:01:10] ?: vale\n"

    func testParsesSpeakerTimeAndText() {
        let lines = TranscriptLine.parseAll(transcript)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[1], TranscriptLine(seconds: 8, speaker: .yo, text: "¿qué tal?"))
        XCTAssertEqual(lines[0].speaker, .otros)
        XCTAssertEqual(lines[2].speaker, .unknown)
    }

    func testLineIndexIsTheNearestAtOrBefore() {
        let lines = TranscriptLine.parseAll(transcript)
        XCTAssertEqual(TranscriptLine.lineIndex(for: 0, in: lines), 0)
        XCTAssertEqual(TranscriptLine.lineIndex(for: 9, in: lines), 1)
        XCTAssertEqual(TranscriptLine.lineIndex(for: 70, in: lines), 2)
        XCTAssertEqual(TranscriptLine.lineIndex(for: 9999, in: lines), 2)
        XCTAssertNil(TranscriptLine.lineIndex(for: 5, in: []))
    }
}

final class SearchTests: XCTestCase {
    func testIgnoresCaseAndAccents() {
        XCTAssertEqual(Search.matches(query: "decision", in: "Decisión y DECISION, decisiones"), 3)
        XCTAssertEqual(Search.matches(query: "  ", in: "algo"), 0)
        XCTAssertEqual(Search.matches(query: "grafana", in: "nada"), 0)
    }
}

final class ViewerCommandTests: XCTestCase {
    func testNewCommandsKeepFoldersPositional() {
        XCTAssertEqual(ActaCommand.sesiones.arguments, ["sesiones", "--json"])
        XCTAssertEqual(ActaCommand.borrar(folder: "-raro").arguments, ["borrar", "--", "-raro"])
        XCTAssertEqual(ActaCommand.renombrar(folder: "-raro", name: "-x y").arguments,
                       ["renombrar", "--", "-raro", "-x y"])
    }

    func testActasDirFollowsTheCli() {
        XCTAssertEqual(ActaPaths.actasDir(environment: ["ACTA_DIR": "/x/Actas"], home: "/Users/u").path, "/x/Actas")
        XCTAssertEqual(ActaPaths.actasDir(environment: ["ACTA_DIR": "~/Otro"], home: "/Users/u").path, "/Users/u/Otro")
        XCTAssertEqual(ActaPaths.actasDir(environment: [:], home: "/Users/u").path, "/Users/u/Actas")
        XCTAssertEqual(ActaPaths.actasDir(environment: ["ACTA_DIR": ""], home: "/Users/u").path, "/Users/u/Actas")
    }
}

final class SessionListTests: XCTestCase {
    func session(_ name: String, _ asunto: String, inicio: String = "2026-11-30T12:31:00", grabando: Bool = false) -> SessionSummary {
        try! JSONDecoder().decode(SessionSummary.self, from: Data("""
        {"carpeta": "/A/\(name)", "asunto": "\(asunto)", "inicio": "\(inicio)", "fin": "2026-11-30T13:01:00",
         "solo_local": false, "grabando": \(grabando), "transcripcion": true, "acta": true, "audio": true}
        """.utf8))
    }

    func testGroupsByMonthNewestFirstKeepingOrder() {
        let sessions = [session("c", "Viva", inicio: "2026-12-01T10:00:00", grabando: true),
                        session("b", "Retro"), session("a", "Kickoff", inicio: "2026-11-02T09:00:00"),
                        session("z", "Vieja", inicio: "2025-01-15T09:00:00")]
        let sections = SessionList.sections(sessions, query: "", contentMatches: [:])
        XCTAssertEqual(sections.map(\.title), ["Diciembre 2026", "Noviembre 2026", "Enero 2025"])
        XCTAssertEqual(sections[1].rows.map(\.session.asunto), ["Retro", "Kickoff"])
        XCTAssertEqual(sections[1].rows[0].subtitle, "30/11 · 30 min")
    }

    func testFiltersBySubjectAndContentWithCounts() {
        let sessions = [session("b", "Revisión cliente"), session("a", "Retro", inicio: "2026-10-03T09:00:00")]
        let bySubject = SessionList.sections(sessions, query: "revision", contentMatches: [:])
        XCTAssertEqual(bySubject.flatMap(\.rows).map(\.session.asunto), ["Revisión cliente"])
        let byContent = SessionList.sections(sessions, query: "grafana", contentMatches: ["/A/a": 4])
        XCTAssertEqual(byContent.map(\.title), ["Octubre 2026"])
        XCTAssertEqual(byContent[0].rows[0].matches, 4)
    }
}
