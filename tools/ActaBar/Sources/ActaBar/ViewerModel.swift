import ActaBarCore
import AppKit
import CoreServices
import Foundation
import SwiftUI

enum DetailTab: String, CaseIterable, Identifiable {
    case acta = "Acta", transcripcion = "Transcripción", archivos = "Archivos"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .acta: return L("Acta", "Minutes")
        case .transcripcion: return L("Transcripción", "Transcript")
        case .archivos: return L("Archivos", "Files")
        }
    }
}

/// State of the «Actas» window: the session list from `acta sesiones --json`, refreshed when
/// something relevant changes under ACTA_DIR.
@MainActor
final class ViewerModel: ObservableObject {
    @Published var sessions: [SessionSummary] = []
    @Published var selection: String? {
        didSet {
            guard selection != oldValue else { return }
            stopEditing()
            // A pending conflict keeps the edited session on screen until the user decides.
            if editing { selection = oldValue; return }
            jumpSeconds = nil
            if player.isPlaying { player.pause() }
        }
    }
    @Published var query = "" { didSet { if query != oldValue { searchContents() } } }
    @Published var contentMatches: [String: Int] = [:]
    @Published var tab: DetailTab = .acta
    @Published var loadError: String?
    /// Bumped on every relevant file change, so open tabs reread their file.
    @Published var revision = 0
    /// The last clicked [hh:mm:ss]: the transcript highlights it and ▶ starts there.
    @Published var jumpSeconds: Int?
    /// The sidebar search is the only search: it filters the list and marks the open texts.
    @Published var matchStep: MatchStep?
    @Published var actaMatchCount = 0
    @Published var transcriptMatchCount = 0
    @Published var focusSearch = false
    let player = AudioPlayer()

    // Editar mode: autosave a moment after typing stops, on session switch and on close.
    @Published private(set) var editing = false
    @Published private(set) var editor: MinutesEditor?
    /// Bumped when the editor text is replaced from outside the text view (load, reload, use disk).
    @Published private(set) var editorRevision = 0
    @Published var conflict: String??
    @Published private(set) var saveStatus = ""
    private var pendingSave: Task<Void, Never>?
    private var saveFailed = false
    private var terminationObserver: NSObjectProtocol?
    private var contentSearch: Task<Void, Never>?

    let actasDir = ActaPaths.actasDir()
    private let runner: ActaRunner?
    private var watcher: FolderWatcher?
    private var loading = false
    private var reloadAgain = false

    init(runner: ActaRunner?) {
        self.runner = runner
        // ⌘Q or «Salir de acta» may skip the window's onDisappear: save the last keystrokes first.
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    var selected: SessionSummary? { sessions.first { $0.id == selection } }

    var sections: [SessionList.Section] {
        SessionList.sections(sessions, query: query, contentMatches: contentMatches)
    }

    func open() {
        if watcher == nil {
            watcher = FolderWatcher(url: actasDir) { [weak self] in
                self?.revision += 1
                self?.reloadEditorIfClean()
                self?.reload()
            }
        }
        reload()
    }

    func close() {
        stopEditing()
        rescueUnsavedEdit()
        watcher = nil
        player.stop()
    }

    /// The window is going while an edit could not be saved (conflict or write error): nothing is
    /// written over the file, but the text goes to the pasteboard so it is not lost.
    private func rescueUnsavedEdit() {
        guard editing, let editor else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(editor.text, forType: .string)
        let alert = NSAlert()
        alert.messageText = L("Tu edición de acta.md no se ha guardado", "Your edit of acta.md was not saved")
        alert.informativeText = conflict != nil
            ? L("El fichero cambió fuera de la app y no se ha sobrescrito. Tu texto está en el portapapeles.",
                "The file changed outside the app and was not overwritten. Your text is on the clipboard.")
            : L("No se pudo escribir el fichero. Tu texto está en el portapapeles.",
                "The file could not be written. Your text is on the clipboard.")
        alert.runModal()
        conflict = nil
        editing = false
        self.editor = nil
        saveStatus = ""
        saveFailed = false
    }

    /// Counts matches in every session's acta and transcript off the main thread; a new
    /// keystroke cancels the previous pass.
    func searchContents() {
        contentSearch?.cancel()
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { contentMatches = [:]; return }
        let targets = sessions.map { ($0.id, $0.minutesFile, $0.transcriptFile) }
        contentSearch = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let counts = await Task.detached(priority: .userInitiated) { () -> [String: Int]? in
                var counts: [String: Int] = [:]
                for (id, acta, transcript) in targets {
                    if Task.isCancelled { return nil }
                    let total = Search.sessionMatches(query: query,
                                                      acta: try? String(contentsOf: acta, encoding: .utf8),
                                                      transcript: try? String(contentsOf: transcript, encoding: .utf8))
                    if total > 0 { counts[id] = total }
                }
                return counts
            }.value
            guard !Task.isCancelled, let counts, let self, self.query.trimmingCharacters(in: .whitespaces) == query else { return }
            self.contentMatches = counts
        }
    }

    func setEditing(_ on: Bool, session: SessionSummary) {
        if on {
            guard !editing else { return }
            do {
                editor = try MinutesEditor(file: session.minutesFile)
                editorRevision += 1
                editing = true
                saveStatus = L("Se guarda solo", "Saved automatically")
            } catch MinutesEditor.Failure.notUTF8 {
                saveStatus = ""
                loadError = L("acta.md no está en UTF-8: no se puede editar aquí.", "acta.md is not UTF-8: it cannot be edited here.")
            } catch {
                loadError = L("No se pudo abrir acta.md: \(error.localizedDescription)", "Could not open acta.md: \(error.localizedDescription)")
            }
        } else {
            stopEditing()
        }
    }

    func textChanged(_ text: String) {
        guard let editor else { return }
        editor.text = text
        saveStatus = editor.isDirty ? L("Cambios sin guardar…", "Unsaved changes…") : L("Guardado", "Saved")
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Saves now if there is something to save; a conflict asks the user and writes nothing.
    func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        guard let editor, conflict == nil else { return }
        do {
            switch try editor.save() {
            case .unchanged: saveFailed = false
            case .saved: saveStatus = L("Guardado", "Saved"); saveFailed = false
            case let .conflict(disk): conflict = .some(disk)
            }
        } catch {
            saveFailed = true
            saveStatus = L("No se pudo guardar: \(error.localizedDescription)", "Could not save: \(error.localizedDescription)")
        }
    }

    func resolveConflict(keepMine: Bool) {
        guard let editor else { conflict = nil; return }
        do {
            if keepMine { try editor.keepMine(); saveStatus = L("Guardado (tu versión)", "Saved (your version)"); saveFailed = false }
            else { try editor.useDisk(); editorRevision += 1; saveStatus = L("Cargada la versión del disco", "Loaded the version from disk") }
        } catch {
            saveStatus = L("No se pudo resolver: \(error.localizedDescription)", "Could not resolve: \(error.localizedDescription)")
        }
        conflict = nil
    }

    /// Leaves Editar mode after a last save; stays if that save hit a conflict or failed.
    func stopEditing() {
        guard editing else { return }
        flush()
        guard conflict == nil, !saveFailed else { return }
        editing = false
        editor = nil
        saveStatus = ""
    }

    private func reloadEditorIfClean() {
        guard let editor, conflict == nil, (try? editor.reloadIfClean()) == true else { return }
        editorRevision += 1
        saveStatus = L("Recargada: cambió fuera de la app", "Reloaded: it changed outside the app")
    }

    func jump(to seconds: Int) {
        jumpSeconds = seconds
        tab = .transcripcion
    }

    func step(backwards: Bool) {
        matchStep = MatchStep(backwards: backwards, serial: (matchStep?.serial ?? 0) + 1)
    }

    /// Plain Markdown and HTML together: tables render when pasted into Mail or Outlook.
    func copyForSharing(_ session: SessionSummary) {
        guard let data = try? Data(contentsOf: session.minutesFile) else { return }
        let markdown = String(decoding: data, as: UTF8.self)
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(ShareCopy.strip(markdown), forType: .string)
        board.setString(ActaRenderer.shareHTML(markdown), forType: .html)
    }

    func reload() {
        guard let runner else {
            loadError = L("Falta la ruta del repositorio (ActaRepo en Info.plist).", "The repository path is missing (ActaRepo in Info.plist).")
            return
        }
        if loading { reloadAgain = true; return }
        loading = true
        Task.detached {
            let result = Result { try runner.run(.sesiones) }
            await MainActor.run { self.apply(result) }
        }
    }

    private func apply(_ result: Result<RunResult, Error>) {
        loading = false
        switch result {
        case let .success(run) where run.exitCode == 0:
            if let decoded = try? SessionSummary.decodeList(Data(run.stdout.utf8)) {
                sessions = decoded
                loadError = nil
                if selection == nil || selected == nil { selection = decoded.first { !$0.grabando }?.id ?? decoded.first?.id }
            } else {
                loadError = L("acta sesiones devolvió algo inesperado.", "acta sesiones returned something unexpected.")
            }
        case let .success(run):
            loadError = "acta sesiones: \(run.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
        case let .failure(error):
            loadError = error.localizedDescription
        }
        if reloadAgain { reloadAgain = false; reload() }
    }
}

/// FSEvents on ACTA_DIR, filtered to what changes the list: session folders appearing or going,
/// and the files the list reports. Growing recordings (.pcm) and logs are ignored.
final class FolderWatcher {
    static let relevant: Set<String> = ["sesion.json", "acta.md", "transcripcion.txt", "reunion.m4a",
                                        ".sesion-activa.json", "yo.wav", "otros.wav", "reunion.wav"]
    private var stream: FSEventStreamRef?
    private let root: String
    private let onChange: @MainActor () -> Void

    init?(url: URL, onChange: @escaping @MainActor () -> Void) {
        root = url.resolvingSymlinksInPath().path
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            if list.prefix(count).contains(where: watcher.matters) {
                MainActor.assumeIsolated { watcher.onChange() }
            }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                           | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, callback, &context, [url.path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4, flags)
        else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    private func matters(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        return Self.relevant.contains(url.lastPathComponent)
            || url.deletingLastPathComponent().resolvingSymlinksInPath().path == root
    }
}
