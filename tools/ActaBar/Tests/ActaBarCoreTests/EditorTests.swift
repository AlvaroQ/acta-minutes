import Foundation
import XCTest
@testable import ActaBarCore

final class MinutesEditorTests: XCTestCase {
    var dir: URL!
    var file: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("editor-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("acta.md")
        try "# Acta\n\nuno\n".write(to: file, atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func disk() throws -> String { try String(contentsOf: file, encoding: .utf8) }
    func inode() throws -> Int { try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as! Int }

    func testNeverWritesWhenNothingChanged() throws {
        let editor = try MinutesEditor(file: file)
        let before = try inode()
        XCTAssertEqual(try editor.save(), .unchanged)
        editor.text = "# Acta\n\nuno\n"  // typed and undone back to the original
        XCTAssertEqual(try editor.save(), .unchanged)
        XCTAssertEqual(try inode(), before)
    }

    func testSavesTheEditAtomically() throws {
        let editor = try MinutesEditor(file: file)
        let before = try inode()
        editor.text = "# Acta\n\ndos\n"
        XCTAssertTrue(editor.isDirty)
        XCTAssertEqual(try editor.save(), .saved)
        XCTAssertEqual(try disk(), "# Acta\n\ndos\n")
        XCTAssertNotEqual(try inode(), before, "written to a temporary file and renamed")
        XCTAssertFalse(editor.isDirty)
        XCTAssertEqual(try editor.save(), .unchanged)
    }

    func testAnOutsideChangeWhileEditingIsAConflictAndNothingIsWritten() throws {
        let editor = try MinutesEditor(file: file)
        editor.text = "mío\n"
        try "de fuera\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try editor.save(), .conflict(disk: "de fuera\n"))
        XCTAssertEqual(try disk(), "de fuera\n")
        XCTAssertEqual(editor.text, "mío\n")
    }

    func testKeepMineWritesMyVersion() throws {
        let editor = try MinutesEditor(file: file)
        editor.text = "mío\n"
        try "de fuera\n".write(to: file, atomically: true, encoding: .utf8)
        _ = try editor.save()
        try editor.keepMine()
        XCTAssertEqual(try disk(), "mío\n")
        XCTAssertFalse(editor.isDirty)
        XCTAssertEqual(try editor.save(), .unchanged)
    }

    func testUseDiskDropsMyEditWithoutWriting() throws {
        let editor = try MinutesEditor(file: file)
        editor.text = "mío\n"
        try "de fuera\n".write(to: file, atomically: true, encoding: .utf8)
        let outside = try inode()
        _ = try editor.save()
        try editor.useDisk()
        XCTAssertEqual(editor.text, "de fuera\n")
        XCTAssertFalse(editor.isDirty)
        XCTAssertEqual(try inode(), outside)
    }

    func testAnOutsideChangeWithoutEditsIsReloadedSilently() throws {
        let editor = try MinutesEditor(file: file)
        try "de fuera\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try editor.reloadIfClean(), true)
        XCTAssertEqual(editor.text, "de fuera\n")
        editor.text = "mío\n"
        try "otra vez\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try editor.reloadIfClean(), false, "never drops an edit")
        XCTAssertEqual(editor.text, "mío\n")
    }

    func testADeletedFileIsAConflictAndKeepMineRecreatesIt() throws {
        let editor = try MinutesEditor(file: file)
        editor.text = "mío\n"
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(try editor.save(), .conflict(disk: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try editor.keepMine()
        XCTAssertEqual(try disk(), "mío\n")
    }

    func testKeepsCrLfAndBytesItDidNotTouch() throws {
        try Data("a\r\nb\r\n".utf8).write(to: file)
        let editor = try MinutesEditor(file: file)
        editor.text = editor.text + "c\r\n"
        XCTAssertEqual(try editor.save(), .saved)
        XCTAssertEqual(try Data(contentsOf: file), Data("a\r\nb\r\nc\r\n".utf8))
    }
}

final class MinutesEditorEncodingTests: XCTestCase {
    func testRefusesToEditAFileThatIsNotUtf8() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("latin1-" + UUID().uuidString + ".md")
        try Data([0x61, 0xE9, 0x0A]).write(to: file)  // "aé\n" in Latin-1
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try MinutesEditor(file: file)) { error in
            XCTAssertEqual(error as? MinutesEditor.Failure, .notUTF8)
        }
    }
}

final class MinutesEditorBOMTests: XCTestCase {
    func testABomFileIsCleanAtLoadAndKeepsItsBom() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("bom-" + UUID().uuidString + ".md")
        try Data([0xEF, 0xBB, 0xBF] + Array("hola\n".utf8)).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let editor = try MinutesEditor(file: file)
        XCTAssertEqual(editor.text, "hola\n")
        XCTAssertFalse(editor.isDirty)
        XCTAssertEqual(try editor.save(), .unchanged)
        editor.text = "adiós\n"
        XCTAssertEqual(try editor.save(), .saved)
        XCTAssertEqual(try Data(contentsOf: file), Data([0xEF, 0xBB, 0xBF] + Array("adiós\n".utf8)))
    }
}
