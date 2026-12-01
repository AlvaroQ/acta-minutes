import Foundation

/// Editing acta.md safely: it writes only when the text really differs from what it last read or
/// wrote, always atomically (temporary file + rename), and never over a change made outside the app.
public final class MinutesEditor {
    public enum Outcome: Equatable {
        case unchanged, saved
        /// acta.md changed (or vanished: nil) outside the app since it was read; nothing was written.
        case conflict(disk: String?)
    }

    public enum Failure: Error, Equatable { case notUTF8 }

    public let file: URL
    public var text: String
    /// The exact bytes on disk the last time this editor read or wrote them.
    private var baseline: Data?
    /// A UTF-8 byte order mark the file had: kept on save, hidden from the text.
    private var bom: Bool

    static let byteOrderMark = Data([0xEF, 0xBB, 0xBF])

    public init(file: URL) throws {
        self.file = file
        let data = try Data(contentsOf: file)
        guard let decoded = Self.decode(data) else { throw Failure.notUTF8 }
        (text, bom) = decoded
        baseline = data
    }

    static func decode(_ data: Data) -> (String, Bool)? {
        let bom = data.starts(with: byteOrderMark)
        guard let text = String(data: bom ? data.dropFirst(3) : data, encoding: .utf8) else { return nil }
        return (text, bom)
    }

    private var encoded: Data { (bom ? Self.byteOrderMark : Data()) + Data(text.utf8) }

    public var isDirty: Bool { encoded != baseline }

    public func save() throws -> Outcome {
        guard isDirty else { return .unchanged }
        let disk = try? Data(contentsOf: file)
        guard disk == baseline else {
            return .conflict(disk: disk.flatMap { String(data: $0, encoding: .utf8) ?? String(decoding: $0, as: UTF8.self) })
        }
        try write()
        return .saved
    }

    /// Conflict resolved for the app's text: overwrite what is on disk.
    public func keepMine() throws {
        try write()
    }

    /// Conflict resolved for the disk: drop the edit, write nothing.
    public func useDisk() throws {
        let data = try Data(contentsOf: file)
        (text, bom) = Self.decode(data) ?? (String(decoding: data, as: UTF8.self), false)
        baseline = data
    }

    /// Picks up an outside change when there is no pending edit; returns whether it reloaded.
    @discardableResult
    public func reloadIfClean() throws -> Bool {
        guard !isDirty, let data = try? Data(contentsOf: file), data != baseline,
              let fresh = Self.decode(data) else { return false }
        (text, bom) = fresh
        baseline = data
        return true
    }

    private func write() throws {
        let data = encoded
        try data.write(to: file, options: .atomic)
        baseline = data
    }
}
