import Foundation

/// One recorder track as reported by `acta status --json`.
public struct Track: Decodable, Equatable {
    public let activo: Bool
    public let nivel: Int

    public init(activo: Bool, nivel: Int) {
        self.activo = activo
        self.nivel = nivel
    }

    /// Short label shown in the menu.
    public var label: String {
        if !activo { return L("DETENIDO", "STOPPED") }
        return nivel == 0 ? L("en silencio", "silent") : L("nivel \(nivel)", "level \(nivel)")
    }
}

/// Output of `acta status --json`.
public struct ActaStatus: Decodable, Equatable {
    public let grabando: Bool
    public let asunto: String?
    public let inicio: String?
    public let carpeta: String?
    public let soloLocal: Bool?
    public let pistas: [String: Track]?
    /// Capture source of the live recording; nil for recordings started before sources existed (Teams).
    public let fuente: String?

    enum CodingKeys: String, CodingKey {
        case grabando, asunto, inicio, carpeta, pistas, fuente
        case soloLocal = "solo_local"
    }

    public static let idle = ActaStatus(grabando: false, asunto: nil, inicio: nil, carpeta: nil, soloLocal: nil, pistas: nil)

    public init(grabando: Bool, asunto: String?, inicio: String?, carpeta: String?, soloLocal: Bool?,
                pistas: [String: Track]?, fuente: String? = nil) {
        self.grabando = grabando
        self.asunto = asunto
        self.inicio = inicio
        self.carpeta = carpeta
        self.soloLocal = soloLocal
        self.pistas = pistas
        self.fuente = fuente
    }

    /// Menu title of the second track, or nil when the source records only the microphone.
    public var otherTrackTitle: String? {
        guard let fuente else { return L("Otros (Teams)", "Others (Teams)") }
        if fuente == CaptureSource.microphone { return nil }
        return L("Otros (\(CaptureSource.name(of: fuente)))", "Others (\(CaptureSource.name(of: fuente)))")
    }

    public static func decode(_ data: Data) throws -> ActaStatus {
        try JSONDecoder().decode(ActaStatus.self, from: data)
    }

    /// "hh:mm" from the ISO start time, as the text `acta status` shows it.
    public var startTime: String? {
        guard let inicio, inicio.count >= 16 else { return nil }
        let start = inicio.index(inicio.startIndex, offsetBy: 11)
        return String(inicio[start..<inicio.index(start, offsetBy: 5)])
    }
}


public enum StopMode {
    case normal, soloLocal, descartar
}

/// The `acta` invocations the app makes. `--` keeps a subject or folder starting with "-" positional.
public enum ActaCommand {
    case probar
    case start(subject: String, soloLocal: Bool, source: String? = nil)
    case stop(StopMode)
    case status
    case pendientes
    case procesar(folder: String)
    case sesiones
    case borrar(folder: String)
    case renombrar(folder: String, name: String)
    case fuentes
    case setSetting(key: String, value: String)
    case settings
    case editPrompt
    case resetPrompt

    /// The settings commands read and write `interface_language` itself: forcing ACTA_INTERFAZ on them
    /// would make the CLI report the setting as fixed by the environment (and hide `sistema`).
    public var passesInterfaceLanguage: Bool {
        switch self {
        case .setSetting, .settings, .editPrompt, .resetPrompt: return false
        default: return true
        }
    }

    public var arguments: [String] {
        switch self {
        case .probar: return ["probar"]
        case let .start(subject, soloLocal, source):
            return ["start"] + (soloLocal ? ["--solo-local"] : []) + (source.map { ["--fuente", $0] } ?? [])
                + ["--", subject]
        case .stop(.normal): return ["stop"]
        case .stop(.soloLocal): return ["stop", "--solo-local"]
        case .stop(.descartar): return ["stop", "--descartar"]
        case .status: return ["status", "--json"]
        case .pendientes: return ["pendientes", "--json"]
        case let .procesar(folder): return ["procesar", "--", folder]
        case .sesiones: return ["sesiones", "--json"]
        case let .borrar(folder): return ["borrar", "--", folder]
        case let .renombrar(folder, name): return ["renombrar", "--", folder, name]
        case .fuentes: return ["fuentes", "--json"]
        case let .setSetting(key, value): return ["ajustes", "--poner", "\(key)=\(value)"]
        case .settings: return ["ajustes", "--json"]
        case .editPrompt: return ["ajustes", "--editar-prompt"]
        case .resetPrompt: return ["ajustes", "--restablecer-prompt"]
        }
    }

    /// Trimmed subject, or nil when empty.
    public static func cleanSubject(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Meaning of the CLI exit codes (README "Exit codes").
public enum ExitMeaning {
    public static func describe(_ code: Int32) -> String {
        switch code {
        case 0: return L("correcto", "success")
        case 1: return L("estado no válido", "invalid state")
        case 2: return L("uso incorrecto", "incorrect usage")
        case 3: return L("fallo de captura", "capture failure")
        case 4: return L("fallo de transcripción", "transcription failure")
        case 5: return L("fallo al redactar el acta", "failure writing the minutes")
        default: return L("código \(code)", "code \(code)")
        }
    }
}

public struct RunResult: Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    /// stdout and stderr together, for an alert.
    public var combinedOutput: String {
        [stdout, stderr].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

public enum RunnerError: Error, LocalizedError {
    case missingActa(String)

    public var errorDescription: String? {
        switch self {
        case let .missingActa(path): return L("No se encuentra el CLI de acta en \(path).", "Cannot find the acta CLI at \(path).")
        }
    }
}

/// Runs `<repo>/bin/acta`. GUI apps get launchd's minimal PATH, so Homebrew is added explicitly.
public struct ActaRunner {
    public static let path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    public let repo: URL

    public init(repo: URL) {
        self.repo = repo
    }

    public var acta: URL { repo.appendingPathComponent("bin/acta") }

    /// Blocking: call it off the main thread (`stop` can take minutes).
    public func run(_ command: ActaCommand) throws -> RunResult {
        try start(command).wait()
    }

    /// The `acta` it runs answers in the language the app shows. `ajustes` gets the language
    /// through LC_ALL instead of ACTA_INTERFAZ, so the setting is not shown as fixed by the environment.
    public static func environment(for command: ActaCommand, base: [String: String],
                                   language: InterfaceLanguage) -> [String: String] {
        var environment = base
        environment["PATH"] = path
        if command.passesInterfaceLanguage {
            environment["ACTA_INTERFAZ"] = language.rawValue
        } else {
            environment.removeValue(forKey: "ACTA_INTERFAZ")
            environment["LC_ALL"] = language == .en ? "en_US.UTF-8" : "es_ES.UTF-8"
        }
        return environment
    }

    /// Starts `acta` and returns at once; `wait()` blocks (call it off the main thread).
    public func start(_ command: ActaCommand) throws -> RunningCommand {
        guard FileManager.default.isExecutableFile(atPath: acta.path) else {
            throw RunnerError.missingActa(acta.path)
        }
        let process = Process()
        process.executableURL = acta
        process.arguments = command.arguments
        process.environment = Self.environment(for: command, base: ProcessInfo.processInfo.environment,
                                               language: InterfaceLanguage.current)
        process.currentDirectoryURL = repo
        process.standardInput = FileHandle.nullDevice
        return try RunningCommand(process)
    }
}

/// A started `acta` command whose output is drained in the background.
public final class RunningCommand: @unchecked Sendable {
    private let process: Process
    private let group = DispatchGroup()
    private var outData = Data()
    private var errData = Data()

    init(_ process: Process) throws {
        self.process = process
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        // Drain both pipes concurrently so a full pipe cannot block the child.
        for (pipe, isOut) in [(out, true), (err, false)] {
            group.enter()
            DispatchQueue.global().async { [self] in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if isOut { outData = data } else { errData = data }
                group.leave()
            }
        }
    }

    public func wait() -> RunResult {
        group.wait()
        process.waitUntilExit()
        return RunResult(
            exitCode: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }
}

/// Capture sources as `acta start --fuente` names them.
public enum CaptureSource {
    public static let microphone = "microfono"
    static var names: [String: String] {
        ["teams": "Teams", "navegador": L("Navegador (Meet…)", "Browser (Meet…)"),
         "microfono": L("Solo micrófono", "Microphone only"), "sistema": L("Todo el sistema", "Whole system")]
    }

    /// `app:<path>` for an application bundle chosen in a file picker.
    public static func app(_ bundle: URL) -> String { "app:" + bundle.path }

    public static func name(of source: String) -> String {
        if source.hasPrefix("app:") {
            return URL(fileURLWithPath: String(source.dropFirst(4))).deletingPathExtension().lastPathComponent
        }
        return names[source] ?? source
    }
}

/// Output of `acta fuentes --json`: the «Grabar con» menu.
public struct SourceList: Decodable, Equatable {
    public struct Item: Decodable, Equatable, Identifiable {
        public let id: String
        public let nombre: String
        public let apps: [String]?
    }

    public let fuentes: [Item]
    public let predeterminada: String
    let predeterminadaNombre: String?

    enum CodingKeys: String, CodingKey {
        case fuentes, predeterminada
        case predeterminadaNombre = "predeterminada_nombre"
    }

    public static func decode(_ data: Data) throws -> SourceList {
        try JSONDecoder().decode(SourceList.self, from: data)
    }

    /// An app keeps the name the CLI reports; the built-in sources are named in the interface language.
    public var defaultName: String {
        defaultIsApp ? (predeterminadaNombre ?? CaptureSource.name(of: predeterminada))
                     : CaptureSource.name(of: predeterminada)
    }
    public var defaultIsApp: Bool { predeterminada.hasPrefix("app:") }
}
