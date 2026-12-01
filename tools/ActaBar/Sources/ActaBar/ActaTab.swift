import ActaBarCore
import AppKit
import AVFoundation
import SwiftUI
import WebKit

/// Acta tab, Ver mode: the rendered page, the find bar and the audio player.
struct ActaTab: View {
    @ObservedObject var model: ViewerModel
    let session: SessionSummary
    @State private var html = ""
    @State private var loadedKey = ""
    @State private var copied = false

    var body: some View {
        if !session.acta {
            ContentUnavailableView(L("Todavía no hay acta", "No minutes yet"), systemImage: "doc",
                                   description: Text(session.soloLocal
                                       ? L("Sesión solo local: redáctala a mano.", "Local-only session: write them by hand.")
                                       : L("Usa Reintentar.", "Use Retry.")))
        } else {
            VStack(spacing: 0) {
                HStack {
                    Button {
                        model.copyForSharing(session)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    } label: {
                        Label(copied ? L("Copiada", "Copied") : L("Copiar para compartir", "Copy to share"),
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .help(L("Copia el acta sin el anexo ni las notas para el revisor (texto y HTML)",
                            "Copies the minutes without the appendix or the notes for the reviewer (text and HTML)"))
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    if model.editing {
                        Text(model.saveStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker(L("Modo", "Mode"), selection: Binding(get: { model.editing }, set: { model.setEditing($0, session: session) })) {
                        Text(L("Ver", "View")).tag(false)
                        Text(L("Editar", "Edit")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .keyboardShortcut("e")
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                Divider()
                if !model.editing { MatchBar(model: model, count: model.actaMatchCount, place: L("en el acta", "in the minutes")) }
                if model.editing, model.editor?.file == session.minutesFile {
                    MarkdownTextView(model: model)
                } else {
                    ActaWebView(html: html, matches: model.actaMatchCount, step: model.matchStep, onJump: { seconds in
                        model.jump(to: seconds)
                    })
                }
                PlayerBar(model: model, player: model.player, session: session)
            }
            .task(id: "\(session.id)|\(model.revision)|\(model.query)") { load() }
            .alert(L("acta.md ha cambiado fuera de la app", "acta.md changed outside the app"), isPresented: Binding(
                get: { model.conflict != nil }, set: { if !$0 { model.conflict = nil } })) {
                Button(L("Conservar la mía", "Keep mine")) { model.resolveConflict(keepMine: true) }
                Button(L("Usar la del disco", "Use the disk one"), role: .destructive) { model.resolveConflict(keepMine: false) }
            } message: {
                Text(model.conflict == .some(nil)
                     ? L("El fichero ya no existe. «Conservar la mía» lo vuelve a crear con tu texto.",
                       "The file no longer exists. «Keep mine» creates it again with your text.")
                     : L("Mientras editabas, otro programa ha modificado el acta. Elige qué versión se queda; la otra se pierde.",
                       "While you were editing, another program changed the minutes. Choose which version stays; the other is lost."))
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: session.minutesFile) else { html = ActaRenderer.page(""); return }
        let markdown = String(decoding: data, as: UTF8.self)
        let key = "\(session.id)|\(markdown.hashValue)|\(model.query)"
        guard key != loadedKey else { return }
        loadedKey = key
        let page = ActaRenderer.page(markdown, highlight: model.query)
        html = page.html
        model.actaMatchCount = page.matches
    }
}

struct MatchStep: Equatable {
    var backwards: Bool
    var serial: Int
}

struct ActaWebView: NSViewRepresentable {
    let html: String
    let matches: Int
    let step: MatchStep?
    let onJump: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onJump: onJump) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // The page never runs scripts: content is escaped and the CSP forbids them; this is the third lock.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onJump = onJump
        coordinator.matches = matches
        if coordinator.html != html {
            coordinator.html = html
            coordinator.current = 0
            coordinator.lastStep = step
            view.loadHTMLString(html, baseURL: nil)
        } else if let step, step != coordinator.lastStep, matches > 0 {
            coordinator.lastStep = step
            coordinator.current = (coordinator.current + (step.backwards ? matches - 1 : 1)) % matches
            Coordinator.select(coordinator.current, in: view)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onJump: (Int) -> Void
        var html = ""
        var matches = 0
        var current = 0
        var lastStep: MatchStep?

        init(onJump: @escaping (Int) -> Void) { self.onJump = onJump }

        /// Run by the app, not by the page (content JavaScript stays off): marks the current match,
        /// opens its <details> if folded and scrolls to it.
        static func select(_ index: Int, in view: WKWebView) {
            view.evaluateJavaScript("""
            (function(i){document.querySelectorAll('mark.actual').forEach(function(e){e.classList.remove('actual')});
            var m=document.getElementById('m'+i); if(!m) return; var d=m.closest('details'); if(d) d.open=true;
            m.classList.add('actual'); m.scrollIntoView({block:'center'});})(\(index))
            """)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if matches > 0 { Self.select(current, in: webView) }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            switch LinkPolicy.decide(url, userClicked: action.navigationType == .linkActivated) {
            case .allow: decisionHandler(.allow)
            case let .jump(seconds): decisionHandler(.cancel); onJump(seconds)
            case let .openExternally(url): decisionHandler(.cancel); NSWorkspace.shared.open(url)
            case .cancel: decisionHandler(.cancel)
            }
        }
    }
}

/// Shown while the sidebar search has text: how many matches this tab has, and ‹ › to step.
struct MatchBar: View {
    @ObservedObject var model: ViewerModel
    let count: Int
    let place: String

    var body: some View {
        if !model.query.trimmingCharacters(in: .whitespaces).isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text(count == 0 ? L("«\(model.query)»: ninguna coincidencia \(place)", "«\(model.query)»: no matches \(place)")
                                : L("«\(model.query)»: \(count) \(count == 1 ? "coincidencia" : "coincidencias") \(place)",
                                    "«\(model.query)»: \(count) \(count == 1 ? "match" : "matches") \(place)"))
                    .font(.callout)
                Spacer()
                Button { model.step(backwards: true) } label: { Image(systemName: "chevron.up") }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(count == 0)
                Button { model.step(backwards: false) } label: { Image(systemName: "chevron.down") }
                    .keyboardShortcut("g", modifiers: .command)
                    .disabled(count == 0)
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .help(L("Quitar la búsqueda", "Clear the search"))
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(Color.yellow.opacity(0.12))
            Divider()
        }
    }
}

/// ▶ from the last clicked timestamp; plays reunion.m4a, else reunion.wav mixed to mono.
struct PlayerBar: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject var player: AudioPlayer
    let session: SessionSummary

    var body: some View {
        if let file = AudioSource.file(in: session.folder) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 10) {
                    Button { player.toggle(file: file, from: model.jumpSeconds) } label: {
                        Image(systemName: player.isPlaying && player.file == file ? "pause.fill" : "play.fill")
                            .frame(width: 18)
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.space, modifiers: .option)
                    Text(Timestamps.format(Int(player.file == file ? player.currentTime : Double(model.jumpSeconds ?? 0))))
                        .font(.caption.monospacedDigit())
                    Slider(value: Binding(get: { player.file == file ? player.currentTime : Double(model.jumpSeconds ?? 0) },
                                          set: { player.seek(file: file, to: $0) }),
                           in: 0...max(1, player.file == file ? player.duration : AudioPlayer.duration(of: file)))
                        .controlSize(.small)
                    Text(file.lastPathComponent).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
            }
        }
    }
}

/// AVAudioEngine player: any input is mixed down to mono, so both earbuds hear yo and otros
/// (reunion.wav is hard-panned yo left / otros right).
@MainActor
final class AudioPlayer: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    private(set) var file: URL?

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let mono = AVAudioMixerNode()
    private var audio: AVAudioFile?
    private var startTime: Double = 0
    private var timer: Timer?
    private var generation = 0

    static func duration(of url: URL) -> Double {
        guard let file = try? AVAudioFile(forReading: url) else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    func toggle(file url: URL, from seconds: Int?) {
        if isPlaying, file == url { pause(); return }
        let start = file == url && seconds == nil ? currentTime : Double(seconds ?? Int(currentTime))
        play(url, from: start)
    }

    func seek(file url: URL, to seconds: Double) {
        if isPlaying { play(url, from: seconds) } else { prepare(url); currentTime = seconds }
    }

    func play(_ url: URL, from seconds: Double) {
        guard prepare(url), let audio else { return }
        let rate = audio.processingFormat.sampleRate
        let startFrame = AVAudioFramePosition(max(0, min(seconds, duration)) * rate)
        let frames = AVAudioFrameCount(max(0, audio.length - startFrame))
        guard frames > 0 else { return }
        generation += 1
        let current = generation
        node.stop()
        node.scheduleSegment(audio, startingFrame: startFrame, frameCount: frames, at: nil) { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.isPlaying = false
                self.timer?.invalidate()
            }
        }
        do { if !engine.isRunning { try engine.start() } } catch { return }
        startTime = Double(startFrame) / rate
        currentTime = startTime
        node.play()
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func pause() {
        tick()
        generation += 1
        node.stop()
        isPlaying = false
        timer?.invalidate()
    }

    func stop() {
        pause()
        engine.stop()
        file = nil
        audio = nil
    }

    @discardableResult
    private func prepare(_ url: URL) -> Bool {
        if file == url, audio != nil { return true }
        stop()
        guard let opened = try? AVAudioFile(forReading: url) else { return false }
        let format = opened.processingFormat
        if engine.attachedNodes.contains(node) == false {
            engine.attach(node)
            engine.attach(mono)
        }
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(mono)
        engine.connect(node, to: mono, format: format)
        engine.connect(mono, to: engine.mainMixerNode,
                       format: AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1))
        audio = opened
        file = url
        duration = Double(opened.length) / format.sampleRate
        currentTime = 0
        return true
    }

    private func tick() {
        guard isPlaying, let audio, let nodeTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: nodeTime) else { return }
        currentTime = min(duration, startTime + Double(playerTime.sampleTime) / audio.processingFormat.sampleRate)
    }
}

/// Raw Markdown editor (appendix included): plain text, undo, no smart quotes or dashes,
/// which would change the Markdown.
struct MarkdownTextView: NSViewRepresentable {
    @ObservedObject var model: ViewerModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let text = scroll.documentView as! NSTextView
        text.isRichText = false
        text.allowsUndo = true
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.textContainerInset = NSSize(width: 14, height: 12)
        text.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.model = model
        guard let text = scroll.documentView as? NSTextView,
              context.coordinator.loadedRevision != model.editorRevision else { return }
        context.coordinator.loadedRevision = model.editorRevision
        text.string = model.editor?.text ?? ""
        text.undoManager?.removeAllActions()
        text.window?.makeFirstResponder(text)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var model: ViewerModel
        var loadedRevision = -1

        init(model: ViewerModel) { self.model = model }

        func textDidChange(_ notification: Notification) {
            guard let text = notification.object as? NSTextView else { return }
            MainActor.assumeIsolated { model.textChanged(text.string) }
        }
    }
}
