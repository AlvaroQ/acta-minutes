import Foundation
import XCTest
@testable import ActaBarCore

final class DecodingTests: XCTestCase {
    func testIdleStatus() throws {
        let status = try ActaStatus.decode(Data(#"{"grabando": false}"#.utf8))
        XCTAssertFalse(status.grabando)
        XCTAssertNil(status.asunto)
    }

    func testRecordingStatus() throws {
        let json = #"""
        {"grabando": true, "asunto": "Revisión", "inicio": "2026-11-30T12:00:05.1", "carpeta": "/a/b",
         "solo_local": true, "pistas": {"yo": {"activo": true, "nivel": 120},
                                        "otros": {"activo": false, "nivel": 0}}}
        """#
        let status = try ActaStatus.decode(Data(json.utf8))
        XCTAssertTrue(status.grabando)
        XCTAssertEqual(status.asunto, "Revisión")
        XCTAssertEqual(status.soloLocal, true)
        XCTAssertEqual(status.pistas?["yo"], Track(activo: true, nivel: 120))
        XCTAssertEqual(status.startTime, "12:00")
    }

}

final class CommandTests: XCTestCase {
    func testArguments() {
        XCTAssertEqual(ActaCommand.probar.arguments, ["probar"])
        XCTAssertEqual(ActaCommand.start(subject: "Revisión", soloLocal: false).arguments, ["start", "--", "Revisión"])
        XCTAssertEqual(ActaCommand.start(subject: "-x", soloLocal: true).arguments, ["start", "--solo-local", "--", "-x"])
        XCTAssertEqual(ActaCommand.stop(.normal).arguments, ["stop"])
        XCTAssertEqual(ActaCommand.stop(.soloLocal).arguments, ["stop", "--solo-local"])
        XCTAssertEqual(ActaCommand.stop(.descartar).arguments, ["stop", "--descartar"])
        XCTAssertEqual(ActaCommand.status.arguments, ["status", "--json"])
        XCTAssertEqual(ActaCommand.pendientes.arguments, ["pendientes", "--json"])
        XCTAssertEqual(ActaCommand.procesar(folder: "/a").arguments, ["procesar", "--", "/a"])
    }

    func testStartWithPlainSubjectStillWorksWithSeparator() {
        XCTAssertEqual(ActaCommand.start(subject: "Demo", soloLocal: true).arguments, ["start", "--solo-local", "--", "Demo"])
    }

    func testSubjectValidation() {
        XCTAssertNil(ActaCommand.cleanSubject("   "))
        XCTAssertEqual(ActaCommand.cleanSubject("  Revisión con cliente \n"), "Revisión con cliente")
    }

    func testExitCodeMeaning() {
        XCTAssertEqual(ExitMeaning.describe(1), "estado no válido")
        XCTAssertEqual(ExitMeaning.describe(3), "fallo de captura")
        XCTAssertEqual(ExitMeaning.describe(4), "fallo de transcripción")
        XCTAssertEqual(ExitMeaning.describe(5), "fallo al redactar el acta")
        XCTAssertEqual(ExitMeaning.describe(99), "código 99")
    }

    func testLevelLabel() {
        XCTAssertEqual(Track(activo: true, nivel: 0).label, "en silencio")
        XCTAssertEqual(Track(activo: true, nivel: 1234).label, "nivel 1234")
        XCTAssertEqual(Track(activo: false, nivel: 50).label, "DETENIDO")
    }
}

final class RunnerTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("actabar-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("bin"), withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        echo "args:$*"
        echo "path:$PATH"
        echo "err-line" >&2
        exit 4
        """
        let acta = dir.appendingPathComponent("bin/acta")
        try script.write(to: acta, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: acta.path)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testRunsRepoActaWithHomebrewPathAndCapturesOutput() throws {
        let runner = ActaRunner(repo: dir)
        let result = try runner.run(.procesar(folder: "/a b"))
        XCTAssertEqual(result.exitCode, 4)
        XCTAssertTrue(result.stdout.contains("args:procesar -- /a b"))
        XCTAssertTrue(result.stdout.contains("path:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"))
        XCTAssertEqual(result.stderr, "err-line\n")
    }

    func testMissingRepoThrows() {
        let runner = ActaRunner(repo: dir.appendingPathComponent("nope"))
        XCTAssertThrowsError(try runner.run(.probar))
    }
}
