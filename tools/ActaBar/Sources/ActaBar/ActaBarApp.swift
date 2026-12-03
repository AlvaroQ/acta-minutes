import ActaBarCore
import AppKit
import SwiftUI
import UserNotifications

@main
struct ActaBarApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(state: state)
        } label: {
            Image(systemName: state.iconName)
        }
        .menuBarExtraStyle(.menu)

        Window(L("Actas", "Minutes"), id: "actas") {
            ViewerWindow(state: state, model: state.viewer)
                .id(state.language)
        }
        .defaultSize(width: 1040, height: 700)

        Settings {
            SettingsView(model: state.settings, sources: state.sources, language: state.language)
                .id(state.language)
        }
    }
}

struct MenuContent: View {
    @ObservedObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let busy = state.busy {
            Text(busy)
        } else if state.status.grabando {
            recordingSection
        } else {
            Button(L("Probar micrófono y audio…", "Test microphone and audio…")) { state.probar() }
            // Always Teams, whatever the default source; «Grabar con ▸» offers the others.
            Button(L("Empezar reunión con Teams…", "Start meeting with Teams…")) {
                state.start(source: "teams", rememberAsDefault: false)
            }
            sourceMenu
        }
        Divider()
        Button(L("Abrir actas…", "Open minutes…")) {
            openWindow(id: "actas")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut("o")
        SettingsLink { Text(L("Ajustes…", "Settings…")) }
            .keyboardShortcut(",")
        pendingSection
        Divider()
        if let error = state.lastError {
            Text(error)
            Divider()
        }
        // Quitting mid-command would close acta's pipes and could kill `stop` halfway.
        Button(L("Salir de acta", "Quit acta")) { NSApp.terminate(nil) }
            .disabled(state.busy != nil)
    }

    /// «Grabar con ▸»: the chosen source becomes the default (`acta ajustes --poner source=…`).
    @ViewBuilder private var sourceMenu: some View {
        Menu(L("Grabar con", "Record with")) {
            ForEach(state.sources?.fuentes ?? []) { item in
                Button {
                    state.start(source: item.id)
                } label: {
                    let name = CaptureSource.name(of: item.id)
                    if let apps = item.apps, !apps.isEmpty {
                        Text("\(name) — \(apps.joined(separator: ", "))")
                    } else {
                        Text(name)
                    }
                }
            }
            if let sources = state.sources, sources.defaultIsApp {
                Button(sources.defaultName) { state.start(source: sources.predeterminada) }
            }
            Divider()
            Button(L("Otra app…", "Other app…")) { state.startWithOtherApp() }
        }
    }

    @ViewBuilder private var recordingSection: some View {
        let status = state.status
        Text(L("Grabando «\(status.asunto ?? "")» desde \(status.startTime ?? "")",
                "Recording «\(status.asunto ?? "")» since \(status.startTime ?? "")"))
        if status.soloLocal == true {
            Text(L("Solo local: no se envía nada a Claude", "Local only: nothing is sent to Claude"))
        }
        Text(L("Yo (micrófono): \(status.pistas?["yo"]?.label ?? "sin datos")",
                "Me (microphone): \(status.pistas?["yo"]?.label ?? "no data")"))
        if let other = status.otherTrackTitle {
            Text("\(other): \(status.pistas?["otros"]?.label ?? L("sin datos", "no data"))")
        }
        Divider()
        Button(L("Terminar y redactar el acta", "Finish and write the minutes")) { state.stop(.normal) }
        Button(L("Terminar solo en local (sin Claude)", "Finish local only (no Claude)")) { state.stop(.soloLocal) }
        Button(L("Descartar la grabación…", "Discard the recording…")) { state.discard() }
    }

    /// «Por terminar» only when a session is half-processed; «Recientes» opens an acta in the window.
    @ViewBuilder private var pendingSection: some View {
        let unfinished = SessionList.unfinished(state.sessions)
        if !unfinished.isEmpty {
            Menu(L("Por terminar (\(unfinished.count))", "To finish (\(unfinished.count))")) {
                ForEach(unfinished) { session in
                    Menu("\(session.asunto) · \(session.stateLabel)") {
                        Button(L("Reintentar (transcripción o acta)", "Retry (transcript or minutes)")) {
                            state.retry(folder: session.carpeta, asunto: session.asunto)
                        }
                        Button(L("Abrir carpeta", "Open folder")) { NSWorkspace.shared.open(session.folder) }
                    }
                }
            }
        }
        let recent = SessionList.recent(state.sessions, limit: 5)
        if !recent.isEmpty {
            Menu(L("Recientes", "Recent")) {
                ForEach(recent) { session in
                    Button("\(session.asunto) · \(SessionList.Row(session: session, matches: nil).subtitle)") {
                        state.viewer.selection = session.carpeta
                        openWindow(id: "actas")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
            }
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var status = ActaStatus.idle
    @Published var sessions: [SessionSummary] = []
    @Published var busy: String?
    @Published var lastError: String?
    @Published var sources: SourceList?
    /// The interface language in use; views read it so a change redraws them.
    @Published var language = InterfaceLanguage.current

    let runner: ActaRunner?
    let viewer: ViewerModel
    private(set) var settings: SettingsModel!
    private var timer: Timer?
    private var refreshing = false

    init() {
        // Until the settings file answers (loadLanguage), the app follows the system language.
        InterfaceLanguage.current = .resolve(setting: nil)
        language = InterfaceLanguage.current
        if let repo = Bundle.main.object(forInfoDictionaryKey: "ActaRepo") as? String
            ?? ProcessInfo.processInfo.environment["ACTA_REPO"] {
            runner = ActaRunner(repo: URL(fileURLWithPath: repo))
        } else {
            runner = nil
            lastError = L("Falta la ruta del repositorio (ActaRepo en Info.plist).",
                          "The repository path is missing (ActaRepo in Info.plist).")
        }
        viewer = ViewerModel(runner: runner)
        settings = SettingsModel(runner: runner, onChange: { [weak self] in
            self?.loadLanguage()
            self?.loadSources()
        })
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        loadLanguage()
        refresh()
        loadSources()
    }

    /// Resolves `interface_language` (sistema, es or en) from the settings file and applies it; until the
    /// file answers, the system language is used.
    func loadLanguage() {
        guard let runner else { return }
        Task.detached {
            let result = try? runner.run(.settings)
            await MainActor.run {
                guard let result, let listing = try? SettingsListing.decode(Data(result.stdout.utf8)) else { return }
                InterfaceLanguage.current = .resolve(setting: listing.text("interface_language"))
                self.language = InterfaceLanguage.current
            }
        }
    }

    /// Reads the «Grabar con» choices and the default source from `acta fuentes --json`.
    func loadSources() {
        guard let runner else { return }
        Task.detached {
            let result = try? runner.run(.fuentes)
            await MainActor.run {
                if let result, result.exitCode == 0,
                   let decoded = try? SourceList.decode(Data(result.stdout.utf8)) {
                    self.sources = decoded
                }
            }
        }
    }

    var iconName: String {
        if busy != nil { return "hourglass" }
        return status.grabando ? "record.circle.fill" : "waveform"
    }

    // MARK: - Polling

    func refresh() {
        guard let runner, !refreshing, busy == nil else { return }
        refreshing = true
        Task.detached {
            let status = try? runner.run(.status)
            let pending = try? runner.run(.sesiones)
            await MainActor.run {
                self.refreshing = false
                self.apply(status: status, pending: pending)
            }
        }
    }

    private func apply(status: RunResult?, pending: RunResult?) {
        if let status {
            if status.exitCode == 0, let decoded = try? ActaStatus.decode(Data(status.stdout.utf8)) {
                self.status = decoded
                lastError = nil
            } else {
                lastError = "acta status: \(status.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
            }
        }
        if let pending, pending.exitCode == 0,
           let decoded = try? SessionSummary.decodeList(Data(pending.stdout.utf8)) {
            self.sessions = decoded
        }
    }

    // MARK: - Actions

    func probar() {
        run(.probar, busy: L("Probando: habla unos segundos…", "Testing: speak for a few seconds…")) { result in
            self.alert(
                title: result.exitCode == 0 ? L("Todo listo", "All set")
                    : L("Revisa la prueba (\(ExitMeaning.describe(result.exitCode)))",
                        "Check the test (\(ExitMeaning.describe(result.exitCode)))"),
                text: result.combinedOutput
            )
        }
    }

    /// Picks any installed app as the source of the second track.
    func startWithOtherApp() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = L("Grabar el audio de…", "Record the audio of…")
        panel.prompt = L("Elegir", "Choose")
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        start(source: CaptureSource.app(url))
    }

    /// Starts a recording; an explicit source is saved first as the new default.
    func start(source: String? = nil, rememberAsDefault: Bool = true) {
        let chosen = source ?? sources?.predeterminada
        guard let (subject, soloLocal) = askSubject(source: chosen) else { return }
        if rememberAsDefault, let source, source != sources?.predeterminada, let runner {
            let saved = try? runner.run(.setSetting(key: "source", value: source))
            if saved?.exitCode != 0 {
                lastError = L("No se pudo guardar la fuente: \(saved?.stderr ?? "")",
                              "Could not save the source: \(saved?.stderr ?? "")")
            }
            loadSources()
        }
        run(.start(subject: subject, soloLocal: soloLocal, source: chosen), busy: L("Arrancando la grabación…", "Starting the recording…")) { result in
            if result.exitCode == 0 {
                self.notify(title: L("Grabando «\(subject)»", "Recording «\(subject)»"),
                            body: L("Para terminar, usa el menú de acta.", "To finish, use the acta menu."))
                if !result.stderr.isEmpty {
                    self.alert(title: L("Grabando, con avisos", "Recording, with warnings"), text: result.stderr)
                }
            } else {
                self.alert(title: L("No se pudo empezar (\(ExitMeaning.describe(result.exitCode)))",
                                    "Could not start (\(ExitMeaning.describe(result.exitCode)))"),
                           text: result.combinedOutput)
            }
        }
    }

    func stop(_ mode: StopMode) {
        let subject = status.asunto ?? ""
        run(.stop(mode), busy: L("Transcribiendo y redactando «\(subject)»…", "Transcribing and writing «\(subject)»…")) { result in
            if result.exitCode == 0 {
                self.notify(title: L("Acta lista: «\(subject)»", "Minutes ready: «\(subject)»"),
                            body: mode == .soloLocal
                                ? L("Transcripción guardada. Redacta el acta a mano.", "Transcript saved. Write the minutes by hand.")
                                : L("Revísala y valídala desde el menú.", "Review and validate it from the menu."))
            } else {
                self.alert(title: L("Fallo al terminar (\(ExitMeaning.describe(result.exitCode)))",
                                    "Failed to finish (\(ExitMeaning.describe(result.exitCode)))"),
                           text: result.combinedOutput + L("\n\nEl audio se conserva: usa Reintentar en «Por terminar».",
                                                         "\n\nThe audio is kept: use Retry in «To finish»."))
            }
        }
    }

    func discard() {
        let subject = status.asunto ?? ""
        guard confirm(title: L("¿Descartar «\(subject)»?", "Discard «\(subject)»?"),
                      text: L("Se detiene la grabación y se borra toda la carpeta de la sesión, sin transcribir.",
                              "The recording stops and the whole session folder is deleted, without transcribing."),
                      action: L("Descartar", "Discard")) else { return }
        run(.stop(.descartar), busy: L("Descartando…", "Discarding…")) { result in
            if result.exitCode != 0 {
                self.alert(title: L("Fallo al descartar", "Failed to discard"), text: result.combinedOutput)
            }
        }
    }

    func retry(folder: String, asunto: String) {
        run(.procesar(folder: folder), busy: L("Reintentando «\(asunto)»…", "Retrying «\(asunto)»…")) { result in
            if result.exitCode == 0 {
                self.notify(title: L("Listo: «\(asunto)»", "Done: «\(asunto)»"),
                            body: L("Revísalo y valídalo desde el menú.", "Review and validate it from the menu."))
            } else {
                self.alert(title: L("Sigue fallando (\(ExitMeaning.describe(result.exitCode)))",
                                    "Still failing (\(ExitMeaning.describe(result.exitCode)))"),
                           text: result.combinedOutput)
            }
        }
    }

    /// Changes only the name shown for the session (`acta renombrar`); folder and acta.md stay.
    func rename(folder: String, asunto: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("Renombrar «\(asunto)»", "Rename «\(asunto)»")
        alert.informativeText = L("Cambia el nombre que ves en la lista. La carpeta y el acta no cambian.",
                                  "Changes the name you see in the list. The folder and the minutes do not change.")
        let field = NSTextField(string: asunto)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: L("Renombrar", "Rename"))
        alert.addButton(withTitle: L("Cancelar", "Cancel")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != asunto else { return }
        run(.renombrar(folder: folder, name: name), busy: L("Renombrando…", "Renaming…")) { result in
            if result.exitCode != 0 {
                self.alert(title: L("No se renombró (\(ExitMeaning.describe(result.exitCode)))",
                                    "Not renamed (\(ExitMeaning.describe(result.exitCode)))"),
                           text: result.combinedOutput)
            }
        }
    }

    func trash(folder: String, asunto: String, folderName: String) {
        guard confirm(title: L("¿Mover «\(asunto)» a la Papelera?", "Move «\(asunto)» to the Trash?"),
                      text: L("Se mueve la carpeta \(folderName) entera (acta, transcripción y audio) a la Papelera "
                              + "de macOS. Puedes recuperarla desde allí mientras no la vacíes.",
                              "The whole folder \(folderName) (minutes, transcript and audio) is moved to the macOS "
                              + "Trash. You can recover it from there until you empty it."),
                      action: L("Mover a la Papelera", "Move to the Trash")) else { return }
        run(.borrar(folder: folder), busy: L("Moviendo a la Papelera…", "Moving to the Trash…")) { result in
            if result.exitCode != 0 {
                self.alert(title: L("No se movió (\(ExitMeaning.describe(result.exitCode)))",
                                    "Not moved (\(ExitMeaning.describe(result.exitCode)))"),
                           text: result.combinedOutput)
            }
        }
    }

    private func run(_ command: ActaCommand, busy label: String, then: @escaping (RunResult) -> Void) {
        guard let runner, busy == nil else { return }
        busy = label
        Task.detached {
            let outcome = Result { try runner.run(command) }
            await MainActor.run {
                self.busy = nil
                self.viewer.reload()
                switch outcome {
                case let .success(result): then(result)
                case let .failure(error): self.alert(title: L("No se pudo ejecutar acta", "Could not run acta"), text: error.localizedDescription)
                }
                self.refresh()
            }
        }
    }

    // MARK: - Dialogs

    private func askSubject(source: String?) -> (String, Bool)? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("Empezar reunión", "Start meeting")
        let name = CaptureSource.name(of: source ?? "teams")
        alert.informativeText = source == CaptureSource.microphone
            ? L("Asunto de la reunión. Se graba solo tu micrófono.", "Meeting subject. Only your microphone is recorded.")
            : L("Asunto de la reunión. Se graba tu micrófono y el audio de \(name): ábrelo antes de empezar.",
                "Meeting subject. Your microphone and the audio of \(name) are recorded: open it before starting.")
        let field = NSTextField(frame: NSRect(x: 0, y: 30, width: 300, height: 24))
        field.placeholderString = L("Revisión con cliente", "Client review")
        let local = NSButton(checkboxWithTitle: L("Solo local: no enviar nada a Claude", "Local only: send nothing to Claude"), target: nil, action: nil)
        local.frame = NSRect(x: 0, y: 0, width: 300, height: 22)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 56))
        box.addSubview(field)
        box.addSubview(local)
        alert.accessoryView = box
        alert.addButton(withTitle: L("Empezar", "Start"))
        alert.addButton(withTitle: L("Cancelar", "Cancel"))
        alert.window.initialFirstResponder = field
        while alert.runModal() == .alertFirstButtonReturn {
            if let subject = ActaCommand.cleanSubject(field.stringValue) {
                return (subject, local.state == .on)
            }
            alert.informativeText = L("Escribe un asunto para poder empezar.", "Enter a subject to be able to start.")
        }
        return nil
    }

    private func confirm(title: String, text: String, action: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: action).hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: L("Cancelar", "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func alert(title: String, text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = String(text.prefix(2000))
        alert.runModal()
    }

    private func notify(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
