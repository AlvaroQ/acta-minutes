import ActaBarCore
import XCTest

final class SettingsTests: XCTestCase {
    let json = """
    {"fichero": "/Users/x/.config/acta/ajustes.json", "error": null, "ajustes": {
      "fuente": {"valor": "teams", "origen": "defecto", "variable": "ACTA_FUENTE"},
      "microfono": {"valor": "Anker", "origen": "fichero", "variable": "ACTA_MIC"},
      "modelo_claude": {"valor": "opus", "origen": "defecto", "variable": "ACTA_CLAUDE_MODEL"},
      "audio_dias": {"valor": 30, "origen": "entorno", "variable": "ACTA_AUDIO_DIAS"},
      "tono": {"valor": true, "origen": "defecto", "variable": "ACTA_TONO"}}}
    """

    func testSettingsDecodeWithTheirOrigin() throws {
        let settings = try SettingsListing.decode(Data(json.utf8))

        XCTAssertEqual(settings.text("microfono"), "Anker")
        XCTAssertEqual(settings.number("audio_dias"), 30)
        XCTAssertEqual(settings.flag("tono"), true)
        XCTAssertNil(settings.error)
        XCTAssertFalse(settings.isLocked("microfono"))
        XCTAssertTrue(settings.isLocked("audio_dias"))
        XCTAssertEqual(settings.lockReason("audio_dias"), "Fijado por la variable ACTA_AUDIO_DIAS")
        XCTAssertNil(settings.lockReason("microfono"))
    }

    func testAnInvalidEnvironmentValueStaysAsText() throws {
        let raw = json.replacingOccurrences(of: #""valor": 30"#, with: #""valor": "abc""#)
        let settings = try SettingsListing.decode(Data(raw.utf8))

        XCTAssertNil(settings.number("audio_dias"))
        XCTAssertEqual(settings.text("audio_dias"), "abc")
    }

    func testValuesAreWrittenTheWayTheCLIParsesThem() {
        XCTAssertEqual(SettingValue.flag(false).argument, "no")
        XCTAssertEqual(SettingValue.flag(true).argument, "sí")
        XCTAssertEqual(SettingValue.number(5).argument, "5")
        XCTAssertEqual(SettingValue.text("app:/Applications/zoom.us.app").argument, "app:/Applications/zoom.us.app")
        XCTAssertEqual(ActaCommand.setSetting(key: "tono", value: SettingValue.flag(false).argument).arguments,
                       ["ajustes", "--poner", "tono=no"])
        XCTAssertEqual(ActaCommand.settings.arguments, ["ajustes", "--json"])
    }
}
