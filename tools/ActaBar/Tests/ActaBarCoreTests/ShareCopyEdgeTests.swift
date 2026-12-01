@testable import ActaBarCore
import XCTest

/// Edge cases of the share copy.
final class ShareCopyEdgeTests: XCTestCase {
    func testAnEmphasisedNotaWithoutColonIsOrdinaryText() {
        let text = "Intro.\n\n*Nota* importante del cliente: llamar el lunes.\n\nFin.\n"

        XCTAssertTrue(ShareCopy.strip(text).contains("*Nota* importante del cliente"))
    }

    func testANotaParagraphGluedToATableKeepsTheTable() {
        let text = "_Nota:_ revisar fechas.\n| Acción | Responsable |\n|---|---|\n| Enviar | Ana |\n\nFin.\n"
        let shared = ShareCopy.strip(text)

        XCTAssertFalse(shared.contains("revisar fechas"))
        XCTAssertTrue(shared.contains("| Enviar | Ana |"))
    }

    func testATimestampInsideInlineCodeIsKept() {
        let text = "El formato es `[00:01:00]` en el texto [00:02:00].\n"

        XCTAssertEqual(ShareCopy.strip(text), "El formato es `[00:01:00]` en el texto.\n")
    }

    func testAColumnThatWasAlreadyEmptyIsKept() {
        let text = "| Acción | Notas | Ref. |\n|---|---|---|\n| Enviar |  | [00:01:00] |\n"
        let shared = ShareCopy.strip(text)

        XCTAssertTrue(shared.hasPrefix("| Acción | Notas |\n"), shared)
        XCTAssertFalse(shared.contains("Ref."))
    }

    func testAnEscapedPipeInACellDoesNotShiftTheColumns() {
        let text = "| Acción | Ref. |\n|---|---|\n| Elegir A \\| B | [00:01:00] |\n"
        let shared = ShareCopy.strip(text)

        XCTAssertFalse(shared.contains("Ref."), shared)
        XCTAssertTrue(shared.contains("Elegir A \\| B"), shared)
    }
}
