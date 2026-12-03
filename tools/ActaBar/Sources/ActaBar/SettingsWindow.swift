import ActaBarCore
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// «Ajustes…» (⌘,): reads `acta ajustes --json` and saves each change with
/// `acta ajustes --poner clave=valor`, so the CLI validates and both see the same file.
@MainActor
final class SettingsModel: ObservableObject {
    @Published private(set) var listing: SettingsListing?
    @Published private(set) var problem: String?
    @Published private(set) var microphones: [String] = []

    private let runner: ActaRunner?
    private let onChange: () -> Void

    init(runner: ActaRunner?, onChange: @escaping () -> Void) {
        self.runner = runner
        self.onChange = onChange
    }

    func load() {
        microphones = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices.map(\.localizedName)
        guard let runner else {
            problem = L("Falta la ruta del repositorio de acta.", "The acta repository path is missing.")
            return
        }
        Task.detached {
            let result = Result { try runner.run(.settings) }
            await MainActor.run {
                switch result {
                case let .success(run):
                    // Exit 1 still prints the JSON: it means the file has problems, shown as `error`.
                    if let decoded = try? SettingsListing.decode(Data(run.stdout.utf8)) {
                        self.listing = decoded
                        self.problem = decoded.error
                    } else {
                        self.problem = run.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                case let .failure(error):
                    self.problem = error.localizedDescription
                }
            }
        }
    }

    func save(_ key: String, _ value: SettingValue) {
        guard let runner else { return }
        Task.detached {
            let result = try? runner.run(.setSetting(key: key, value: value.argument))
            await MainActor.run {
                if let result, result.exitCode == 0 {
                    self.onChange()
                } else {
                    self.problem = result?.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                        ?? L("No se pudo guardar el ajuste.", "Could not save the setting.")
                }
                self.load()
            }
        }
    }

    /// Lets the user pick their own minutes prompt; `acta ajustes --poner prompt=…` checks the file.
    func choosePrompt() {
        let panel = NSOpenPanel()
        panel.title = L("Instrucciones para el acta", "Instructions for the minutes")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "md"), .plainText].compactMap { $0 }
        if panel.runModal() == .OK, let url = panel.url {
            save("prompt", .text(url.path))
        }
    }

    /// Opens the prompt in use; the first time `acta ajustes --editar-prompt` copies acta's own
    /// to ~/.config/acta and selects it, so the user edits a copy and never the repository file.
    func editPrompt() {
        run(.editPrompt) { output in
            let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        }
    }

    /// Back to acta's own prompt; the CLI deletes the edited copy, never a file the user chose.
    func resetPrompt() {
        run(.resetPrompt) { _ in }
    }

    private func run(_ command: ActaCommand, then: @escaping @MainActor (String) -> Void) {
        guard let runner else { return }
        Task.detached {
            let result = try? runner.run(command)
            await MainActor.run {
                if let result, result.exitCode == 0 {
                    then(result.stdout)
                    self.onChange()
                } else {
                    self.problem = result?.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                        ?? L("No se pudo guardar el ajuste.", "Could not save the setting.")
                }
                self.load()
            }
        }
    }

    /// The glossary passed to whisper and Claude (ACTA_DIR/glosario.txt); created empty on first use.
    func editGlossary() {
        let file = ActaPaths.actasDir().appendingPathComponent("glosario.txt")
        if !FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: Data())
        }
        NSWorkspace.shared.open(file)
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    let sources: SourceList?
    /// Read only so the view redraws when the interface language changes.
    let language: InterfaceLanguage
    @State private var confirmingPromptReset = false

    var body: some View {
        Group {
            if let listing = model.listing {
                form(listing)
            } else if let problem = model.problem {
                ContentUnavailableView(L("No se pueden leer los ajustes", "The settings cannot be read"), systemImage: "exclamationmark.triangle",
                                       description: Text(problem))
            } else {
                ProgressView()
            }
        }
        // A fixed size in every state: the window takes the size of its first content (the
        // spinner while `acta ajustes` runs) and would stay that small.
        .frame(width: 560, height: 590)
        .background(WindowTitle(title: "Settings"))
        .onAppear {
            model.load()
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }

    private func form(_ s: SettingsListing) -> some View {
        Form {
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Section(L("Grabación", "Recording")) {
                locked(s, "source") {
                    Picker(L("Fuente predeterminada", "Default source"), selection: binding(s, "source", s.text("source") ?? "teams")) {
                        ForEach(sourceChoices(current: s.text("source")), id: \.self) { id in
                            Text(CaptureSource.name(of: id)).tag(id)
                        }
                    }
                }
                locked(s, "microphone") {
                    Picker(L("Micrófono", "Microphone"), selection: binding(s, "microphone", s.text("microphone") ?? "default")) {
                        Text(L("El del sistema", "The system one")).tag("default")
                        ForEach(micChoices(current: s.text("microphone")), id: \.self) { Text($0).tag($0) }
                    }
                }
                locked(s, "tone") {
                    Toggle(L("Tono al empezar y al terminar una grabación", "Tone when a recording starts and ends"), isOn: Binding(
                        get: { s.flag("tone") ?? true },
                        set: { model.save("tone", .flag($0)) }))
                    Text(L("Suena solo en este Mac; con altavoces en vez de auriculares, el micrófono puede captarlo.",
                           "It plays only on this Mac; with speakers instead of headphones, the microphone may pick it up."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L("Acta", "Minutes")) {
                locked(s, "claude_model") {
                    Picker(L("Modelo de Claude", "Claude model"), selection: binding(s, "claude_model", s.text("claude_model") ?? "opus")) {
                        ForEach(modelChoices(current: s.text("claude_model")), id: \.self) { Text($0).tag($0) }
                    }
                }
                locked(s, "spoken_language") {
                    Picker(L("Idioma hablado", "Spoken language"), selection: binding(s, "spoken_language", s.text("spoken_language") ?? "es")) {
                        Text("Español").tag("es")
                        Text("English").tag("en")
                        Text(L("Detectar", "Detect")).tag("auto")
                    }
                }
                locked(s, "minutes_language") {
                    Picker(L("Idioma del acta", "Language of the minutes"), selection: binding(s, "minutes_language", s.text("minutes_language") ?? "es")) {
                        Text("Español").tag("es")
                        Text("English").tag("en")
                    }
                }
                locked(s, "prompt") {
                    LabeledContent(L("Instrucciones del acta", "Minutes instructions")) {
                        HStack {
                            Text(s.promptLabel).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                                .help(s.text("prompt") ?? "")
                            Menu(L("Cambiar", "Change")) {
                                Button(L("Editar…", "Edit…")) { model.editPrompt() }
                                Button(L("Elegir otro fichero…", "Choose another file…")) { model.choosePrompt() }
                                Divider()
                                Button(L("Restablecer las de fábrica…", "Reset to factory…")) { confirmingPromptReset = true }
                                    .disabled((s.text("prompt") ?? "").isEmpty)
                            }
                            .fixedSize()
                        }
                    }
                    .confirmationDialog(L("¿Volver a las instrucciones de fábrica?", "Go back to the factory instructions?"),
                                        isPresented: $confirmingPromptReset) {
                        Button(L("Restablecer", "Reset"), role: .destructive) { model.resetPrompt() }
                    } message: {
                        Text(L("Se borra tu copia editada en ~/.config/acta; un fichero que hayas elegido no se borra.",
                               "Your edited copy in ~/.config/acta is deleted; a file you chose is not."))
                    }
                }
                LabeledContent(L("Glosario (transcripción y acta)", "Glossary (transcript and minutes)")) {
                    Button(L("Editar glosario…", "Edit glossary…")) { model.editGlossary() }
                }
            }
            Section {
                locked(s, "interface_language") {
                    Picker(L("Idioma de la interfaz", "Interface language"),
                           selection: binding(s, "interface_language", s.text("interface_language") ?? InterfaceLanguage.systemChoice)) {
                        Text(L("Sistema", "System")).tag(InterfaceLanguage.systemChoice)
                        Text("Español").tag("es")
                        Text("English").tag("en")
                    }
                }
            } header: {
                Text(L("Interfaz", "Interface"))
            } footer: {
                Text(ActaPaths.displayPath(s.fichero)).textSelection(.enabled)
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
            }
        }
        .formStyle(.grouped)
        .overlay(alignment: .bottomTrailing) {
            Text(ActaCredit.line(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String))
                .font(.caption2).foregroundStyle(.tertiary).multilineTextAlignment(.trailing)
                .padding(.trailing, 14).padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private func locked<Content: View>(_ s: SettingsListing, _ key: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            content().disabled(s.isLocked(key))
            if let reason = s.lockReason(key) {
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func binding(_ s: SettingsListing, _ key: String, _ current: String) -> Binding<String> {
        Binding(get: { current }, set: { if $0 != current { model.save(key, .text($0)) } })
    }

    private func sourceChoices(current: String?) -> [String] {
        var ids = sources?.fuentes.map(\.id) ?? ["teams", "navegador", "microfono", "sistema"]
        if let current, !ids.contains(current) { ids.append(current) }
        return ids
    }

    private func micChoices(current: String?) -> [String] {
        var names = model.microphones
        if let current, current != "default", !names.contains(current) { names.append(current) }
        return names
    }

    private func modelChoices(current: String?) -> [String] {
        var names = ["opus", "sonnet", "haiku"]
        if let current, !names.contains(current) { names.append(current) }
        return names
    }
}

/// macOS titles the Settings scene "<app> Settings"; this sets the window's own title instead.
private struct WindowTitle: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { view.window?.title = title }
    }
}
