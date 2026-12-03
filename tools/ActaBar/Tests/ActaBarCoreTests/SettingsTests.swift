import ActaBarCore
import XCTest

final class SettingsTests: XCTestCase {
    let json = """
    {"fichero": "/Users/x/.config/acta/settings.json", "error": null, "ajustes": {
      "source": {"valor": "teams", "origen": "defecto", "variable": "ACTA_FUENTE"},
      "microphone": {"valor": "Anker", "origen": "fichero", "variable": "ACTA_MIC"},
      "claude_model": {"valor": "opus", "origen": "defecto", "variable": "ACTA_CLAUDE_MODEL"},
      "audio_dias": {"valor": 30, "origen": "entorno", "variable": "ACTA_AUDIO_DIAS"},
      "tone": {"valor": true, "origen": "defecto", "variable": "ACTA_TONO"}}}
    """

    func testSettingsDecodeWithTheirOrigin() throws {
        let settings = try SettingsListing.decode(Data(json.utf8))

        XCTAssertEqual(settings.text("microphone"), "Anker")
        XCTAssertEqual(settings.number("audio_dias"), 30)
        XCTAssertEqual(settings.flag("tone"), true)
        XCTAssertNil(settings.error)
        XCTAssertFalse(settings.isLocked("microphone"))
        XCTAssertTrue(settings.isLocked("audio_dias"))
        XCTAssertEqual(settings.lockReason("audio_dias"), "Fijado por la variable ACTA_AUDIO_DIAS")
        XCTAssertNil(settings.lockReason("microphone"))
    }

    func testAnInvalidEnvironmentValueStaysAsText() throws {
        let raw = json.replacingOccurrences(of: #""valor": 30"#, with: #""valor": "abc""#)
        let settings = try SettingsListing.decode(Data(raw.utf8))

        XCTAssertNil(settings.number("audio_dias"))
        XCTAssertEqual(settings.text("audio_dias"), "abc")
    }

    func testThePromptShowsTheChosenFileOrTheBundledOne() throws {
        let chosen = json.replacingOccurrences(
            of: #""tone":"#, with: #""prompt": {"valor": "/Users/x/my-prompt.md", "origen": "fichero", "variable": "ACTA_PROMPT"}, "tone":"#)
        let bundled = json.replacingOccurrences(
            of: #""tone":"#, with: #""prompt": {"valor": "", "origen": "defecto", "variable": "ACTA_PROMPT"}, "tone":"#)

        XCTAssertEqual(try SettingsListing.decode(Data(chosen.utf8)).promptLabel, "my-prompt.md")
        XCTAssertEqual(try SettingsListing.decode(Data(bundled.utf8)).promptLabel, "Las de acta (prompt-acta.md)")
        XCTAssertEqual(try SettingsListing.decode(Data(json.utf8)).promptLabel, "Las de acta (prompt-acta.md)")
        let edited = json.replacingOccurrences(
            of: #""tone":"#, with: #""prompt": {"valor": "/Users/x/.config/acta/prompt-acta.md", "origen": "fichero", "variable": "ACTA_PROMPT"}, "tone":"#)
        XCTAssertEqual(try SettingsListing.decode(Data(edited.utf8)).promptLabel, "Tu copia editada (prompt-acta.md)")
        XCTAssertEqual(ActaCommand.setSetting(key: "prompt", value: SettingValue.text("").argument).arguments,
                       ["ajustes", "--poner", "prompt="])
        XCTAssertEqual(ActaCommand.editPrompt.arguments, ["ajustes", "--editar-prompt"])
        XCTAssertEqual(ActaCommand.resetPrompt.arguments, ["ajustes", "--restablecer-prompt"])
        XCTAssertFalse(ActaCommand.editPrompt.passesInterfaceLanguage)
        XCTAssertFalse(ActaCommand.resetPrompt.passesInterfaceLanguage)
    }

    func testTheSettingsFileIsShownRelativeToTheHomeFolder() {
        XCTAssertEqual(ActaPaths.displayPath("/Users/x/.config/acta/settings.json", home: "/Users/x"),
                       "~/.config/acta/settings.json")
        XCTAssertEqual(ActaPaths.displayPath("/Users/x", home: "/Users/x"), "~")
        XCTAssertEqual(ActaPaths.displayPath("/Users/xy/settings.json", home: "/Users/x"), "/Users/xy/settings.json")
        XCTAssertEqual(ActaPaths.displayPath("/tmp/settings.json", home: "/Users/x"), "/tmp/settings.json")
    }

    func testTheCreditLineShowsTheVersionAndTheAuthor() {
        XCTAssertEqual(ActaCredit.line(version: "1.0"), "ActaBar 1.0")
        XCTAssertEqual(ActaCredit.line(version: nil), "ActaBar")
    }

    func testValuesAreWrittenTheWayTheCLIParsesThem() {
        XCTAssertEqual(SettingValue.flag(false).argument, "no")
        XCTAssertEqual(SettingValue.flag(true).argument, "sí")
        XCTAssertEqual(SettingValue.number(5).argument, "5")
        XCTAssertEqual(SettingValue.text("app:/Applications/zoom.us.app").argument, "app:/Applications/zoom.us.app")
        XCTAssertEqual(ActaCommand.setSetting(key: "tone", value: SettingValue.flag(false).argument).arguments,
                       ["ajustes", "--poner", "tone=no"])
        XCTAssertEqual(ActaCommand.settings.arguments, ["ajustes", "--json"])
    }
}
