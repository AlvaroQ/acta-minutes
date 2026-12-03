import ActaBarCore
import XCTest

final class CaptureSourceTests: XCTestCase {
    func testStartPassesTheChosenSourceBeforeTheSubject() {
        XCTAssertEqual(
            ActaCommand.start(subject: "-x", soloLocal: false, source: "app:/Applications/zoom.us.app").arguments,
            ["start", "--fuente", "app:/Applications/zoom.us.app", "--", "-x"]
        )
        XCTAssertEqual(
            ActaCommand.start(subject: "Demo", soloLocal: true, source: "microfono").arguments,
            ["start", "--solo-local", "--fuente", "microfono", "--", "Demo"]
        )
    }

    func testStartWithoutSourceKeepsTheOldArguments() {
        XCTAssertEqual(ActaCommand.start(subject: "Demo", soloLocal: false).arguments, ["start", "--", "Demo"])
    }

    func testSourceAndSettingsCommands() {
        XCTAssertEqual(ActaCommand.fuentes.arguments, ["fuentes", "--json"])
        XCTAssertEqual(ActaCommand.setSetting(key: "source", value: "navegador").arguments,
                       ["ajustes", "--poner", "source=navegador"])
    }

    func testSourceListDecodesTheCLIOutput() throws {
        let json = """
        {"fuentes": [{"id": "teams", "nombre": "Teams"},
                     {"id": "navegador", "nombre": "Navegador (Meet…)", "apps": ["Brave Browser"]},
                     {"id": "microfono", "nombre": "Solo micrófono"},
                     {"id": "sistema", "nombre": "Todo el sistema"}],
         "predeterminada": "app:/Applications/zoom.us.app", "predeterminada_nombre": "zoom.us"}
        """
        let list = try SourceList.decode(Data(json.utf8))

        XCTAssertEqual(list.fuentes.map(\.id), ["teams", "navegador", "microfono", "sistema"])
        XCTAssertEqual(list.fuentes[1].apps, ["Brave Browser"])
        XCTAssertEqual(list.predeterminada, "app:/Applications/zoom.us.app")
        XCTAssertEqual(list.defaultName, "zoom.us")
        XCTAssertTrue(list.defaultIsApp)
    }

    func testAppSourceFromABundleURL() {
        let url = URL(fileURLWithPath: "/Applications/zoom.us.app")
        XCTAssertEqual(CaptureSource.app(url), "app:/Applications/zoom.us.app")
        XCTAssertEqual(CaptureSource.name(of: "app:/Applications/zoom.us.app"), "zoom.us")
        XCTAssertEqual(CaptureSource.name(of: "microfono"), "Solo micrófono")
    }

    func testStatusLabelsTheSecondTrackBySource() throws {
        let mic = try ActaStatus.decode(Data("""
        {"grabando": true, "asunto": "A", "inicio": "2026-12-01T10:00:00", "carpeta": "/x",
         "solo_local": false, "fuente": "microfono", "pistas": {"yo": {"activo": true, "nivel": 9}}}
        """.utf8))
        let zoom = try ActaStatus.decode(Data("""
        {"grabando": true, "pistas": {}, "fuente": "app:/Applications/zoom.us.app"}
        """.utf8))
        let old = try ActaStatus.decode(Data("""
        {"grabando": true, "pistas": {}}
        """.utf8))

        XCTAssertNil(mic.otherTrackTitle)
        XCTAssertEqual(zoom.otherTrackTitle, "Otros (zoom.us)")
        XCTAssertEqual(old.otherTrackTitle, "Otros (Teams)")
    }
}
