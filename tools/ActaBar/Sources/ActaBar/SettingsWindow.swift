import ActaBarCore
import AVFoundation
import SwiftUI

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
        .frame(width: 560, height: 640)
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
                locked(s, "fuente") {
                    Picker(L("Fuente predeterminada", "Default source"), selection: binding(s, "fuente", s.text("fuente") ?? "teams")) {
                        ForEach(sourceChoices(current: s.text("fuente")), id: \.self) { id in
                            Text(CaptureSource.name(of: id)).tag(id)
                        }
                    }
                }
                locked(s, "microfono") {
                    Picker(L("Micrófono", "Microphone"), selection: binding(s, "microfono", s.text("microfono") ?? "default")) {
                        Text(L("El del sistema", "The system one")).tag("default")
                        ForEach(micChoices(current: s.text("microfono")), id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            Section {
                locked(s, "tono") {
                    Toggle(L("Tono al empezar y al terminar una grabación", "Tone when a recording starts and ends"), isOn: Binding(
                        get: { s.flag("tono") ?? true },
                        set: { model.save("tono", .flag($0)) }))
                }
            } footer: {
                Text(L("Suena solo en este Mac; con altavoces en vez de auriculares, el micrófono puede captarlo.",
                       "It plays only on this Mac; with speakers instead of headphones, the microphone may pick it up."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Acta", "Minutes")) {
                locked(s, "modelo_claude") {
                    Picker(L("Modelo de Claude", "Claude model"), selection: binding(s, "modelo_claude", s.text("modelo_claude") ?? "opus")) {
                        ForEach(modelChoices(current: s.text("modelo_claude")), id: \.self) { Text($0).tag($0) }
                    }
                }
                locked(s, "idioma_hablado") {
                    Picker(L("Idioma hablado", "Spoken language"), selection: binding(s, "idioma_hablado", s.text("idioma_hablado") ?? "es")) {
                        Text("Español").tag("es")
                        Text("English").tag("en")
                        Text(L("Detectar", "Detect")).tag("auto")
                    }
                }
                locked(s, "idioma_acta") {
                    Picker(L("Idioma del acta", "Language of the minutes"), selection: binding(s, "idioma_acta", s.text("idioma_acta") ?? "es")) {
                        Text("Español").tag("es")
                        Text("English").tag("en")
                    }
                }
                LabeledContent(L("Glosario (transcripción y acta)", "Glossary (transcript and minutes)")) {
                    Button(L("Editar glosario…", "Edit glossary…")) { model.editGlossary() }
                }
            }
            Section {
                locked(s, "idioma_interfaz") {
                    Picker(L("Idioma de la interfaz", "Interface language"),
                           selection: binding(s, "idioma_interfaz", s.text("idioma_interfaz") ?? InterfaceLanguage.systemChoice)) {
                        Text(L("Sistema", "System")).tag(InterfaceLanguage.systemChoice)
                        Text("Español").tag("es")
                        Text("English").tag("en")
                    }
                }
            } header: {
                Text(L("Interfaz", "Interface"))
            } footer: {
                Text(L("Idioma de la app y de los mensajes de acta. Si algún texto sigue en el idioma anterior, reinicia la app.",
                       "Language of the app and of acta's messages. If any text stays in the previous language, restart the app."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text(s.fichero).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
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
