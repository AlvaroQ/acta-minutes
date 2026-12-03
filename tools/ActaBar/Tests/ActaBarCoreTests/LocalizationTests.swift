import Foundation
import XCTest
@testable import ActaBarCore

/// The interface language of the app (sistema | es | en) and its texts.
final class LocalizationTests: XCTestCase {
    override func tearDown() {
        InterfaceLanguage.current = .es
    }

    func testSistemaFollowsTheFirstPreferredLanguage() {
        XCTAssertEqual(InterfaceLanguage.resolve(setting: "sistema", preferred: ["en-US", "es-ES"]), .en)
        XCTAssertEqual(InterfaceLanguage.resolve(setting: nil, preferred: ["en-GB"]), .en)
        XCTAssertEqual(InterfaceLanguage.resolve(setting: "sistema", preferred: ["es-ES", "en-US"]), .es)
        XCTAssertEqual(InterfaceLanguage.resolve(setting: "sistema", preferred: ["fr-FR"]), .es)
        XCTAssertEqual(InterfaceLanguage.resolve(setting: "sistema", preferred: []), .es)
        XCTAssertEqual(InterfaceLanguage.resolve(setting: "nonsense", preferred: ["en-US"]), .en)
    }

    func testAnExplicitSettingBeatsTheSystem() {
        XCTAssertEqual(InterfaceLanguage.resolve(setting: "es", preferred: ["en-US"]), .es)
        XCTAssertEqual(InterfaceLanguage.resolve(setting: "en", preferred: ["es-ES"]), .en)
    }

    func testLSwitchesWithTheLanguage() {
        InterfaceLanguage.current = .es
        XCTAssertEqual(L("Guardado", "Saved"), "Guardado")
        InterfaceLanguage.current = .en
        XCTAssertEqual(L("Guardado", "Saved"), "Saved")
    }

    func testCoreLabelsInEnglish() throws {
        InterfaceLanguage.current = .en
        XCTAssertEqual(Track(activo: false, nivel: 5).label, "STOPPED")
        XCTAssertEqual(Track(activo: true, nivel: 0).label, "silent")
        XCTAssertEqual(Track(activo: true, nivel: 120).label, "level 120")
        XCTAssertEqual(ExitMeaning.describe(3), "capture failure")
        XCTAssertEqual(ExitMeaning.describe(9), "code 9")
        XCTAssertEqual(CaptureSource.name(of: "microfono"), "Microphone only")
        XCTAssertEqual(CaptureSource.name(of: "app:/Applications/zoom.us.app"), "zoom.us")
        XCTAssertEqual(ActaStatus.idle.otherTrackTitle, "Others (Teams)")

        let list = try SessionSummary.decodeList(Data("""
        [{"carpeta": "/A/2026-12-01-viva", "asunto": "Viva", "inicio": "2026-12-01T10:00:00", "solo_local": false,
          "grabando": true, "transcripcion": false, "acta": false, "audio": true},
         {"carpeta": "/A/2026-11-30-hecha", "asunto": "Hecha", "inicio": "2026-11-30T12:00:00", "fin": "2026-11-30T12:30:00",
          "solo_local": false, "grabando": false, "transcripcion": true, "acta": true, "audio": true}]
        """.utf8))
        XCTAssertEqual(list.map(\.stateLabel), ["recording", "minutes ready"])
        let sections = SessionList.sections(list, query: "", contentMatches: [:])
        XCTAssertEqual(sections.map(\.title), ["December 2026", "November 2026"])
        XCTAssertEqual(sections[0].rows[0].subtitle, "01/12 · recording")
        XCTAssertEqual(SessionList.monthTitle("sin fecha"), "No date")
    }

    func testSourceListNamesBuiltInSourcesInTheInterfaceLanguageButKeepsAnAppName() throws {
        let json = #"{"fuentes": [], "predeterminada": "sistema", "predeterminada_nombre": "Todo el sistema"}"#
        let list = try SourceList.decode(Data(json.utf8))
        InterfaceLanguage.current = .en
        XCTAssertEqual(list.defaultName, "Whole system")
        let app = try SourceList.decode(Data(
            #"{"fuentes": [], "predeterminada": "app:/Applications/zoom.us.app", "predeterminada_nombre": "zoom.us"}"#.utf8))
        XCTAssertEqual(app.defaultName, "zoom.us")
    }

    func testTheLockReasonIsTranslated() throws {
        let listing = try SettingsListing.decode(Data("""
        {"fichero": "/x", "error": null, "ajustes": {"tone": {"valor": true, "origen": "entorno", "variable": "ACTA_TONO"}}}
        """.utf8))
        InterfaceLanguage.current = .en
        XCTAssertEqual(listing.lockReason("tone"), "Fixed by the variable ACTA_TONO")
    }

    func testSpanishTextsAreUnchanged() {
        InterfaceLanguage.current = .es
        XCTAssertEqual(Track(activo: true, nivel: 7).label, "nivel 7")
        XCTAssertEqual(ExitMeaning.describe(5), "fallo al redactar el acta")
        XCTAssertEqual(CaptureSource.name(of: "navegador"), "Navegador (Meet…)")
        XCTAssertEqual(ActaStatus.idle.otherTrackTitle, "Otros (Teams)")
        XCTAssertEqual(SessionList.monthTitle("2026-12-01T10:00:00"), "Diciembre 2026")
    }
}

/// The app passes its language to every `acta` it runs, except to the settings commands.
final class RunnerLanguageTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("actabar-lang-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("bin"), withIntermediateDirectories: true)
        let acta = dir.appendingPathComponent("bin/acta")
        try "#!/bin/sh\necho \"lang:${ACTA_INTERFAZ-unset}\"\n".write(to: acta, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: acta.path)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
        InterfaceLanguage.current = .es
    }

    func testEveryCommandGetsTheResolvedLanguage() throws {
        let runner = ActaRunner(repo: dir)
        InterfaceLanguage.current = .en
        XCTAssertEqual(try runner.run(.status).stdout, "lang:en\n")
        XCTAssertEqual(try runner.run(.stop(.normal)).stdout, "lang:en\n")
        InterfaceLanguage.current = .es
        XCTAssertEqual(try runner.run(.sesiones).stdout, "lang:es\n")
    }

    func testTheSettingsCommandsRunWithoutItSoTheFileValueStaysVisible() throws {
        let runner = ActaRunner(repo: dir)
        InterfaceLanguage.current = .en
        XCTAssertEqual(try runner.run(.settings).stdout, "lang:unset\n")
        XCTAssertEqual(try runner.run(.setSetting(key: "interface_language", value: "en")).stdout, "lang:unset\n")
        XCTAssertEqual(ActaCommand.setSetting(key: "interface_language", value: "sistema").arguments,
                       ["ajustes", "--poner", "interface_language=sistema"])
    }
}
