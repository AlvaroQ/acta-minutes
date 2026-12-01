import ActaBarCore
import AppKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// The «Actas» window: sessions on the left, the selected session's tabs on the right.
struct ViewerWindow: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: ViewerModel

    var body: some View {
        NavigationSplitView {
            SessionSidebar(state: state, model: model)
                .navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 360)
        } detail: {
            if let session = model.selected {
                SessionDetail(state: state, model: model, session: session)
            } else if let error = model.loadError {
                ContentUnavailableView(L("No se pudieron leer las actas", "The minutes could not be read"), systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else {
                ContentUnavailableView(L("Elige una sesión", "Choose a session"), systemImage: "doc.text")
            }
        }
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            model.open()
        }
        .onDisappear {
            model.close()
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

struct SessionSidebar: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: ViewerModel

    var body: some View {
        List(selection: $model.selection) {
            ForEach(model.sections) { section in
                Section(section.title) {
                    ForEach(section.rows) { row in
                        SessionRow(row: row, status: state.status)
                            .tag(row.id)
                            .contextMenu { SessionActions(state: state, session: row.session) }
                            .simultaneousGesture(TapGesture(count: 2).onEnded {
                                if row.session.canRename { state.rename(folder: row.session.carpeta, asunto: row.session.asunto) }
                            })
                    }
                }
            }
        }
        .searchable(text: $model.query, placement: .sidebar, prompt: L("Buscar en reuniones, actas y transcripciones", "Search meetings, minutes and transcripts"))
        .modifier(SearchFocus(request: $model.focusSearch))
        .overlay {
            if model.sections.isEmpty {
                if model.query.isEmpty {
                    ContentUnavailableView(L("No hay actas", "No minutes"), systemImage: "tray",
                                           description: Text(L("Las reuniones grabadas con acta aparecen aquí.",
                                                               "Meetings recorded with acta appear here.")))
                } else {
                    ContentUnavailableView.search(text: model.query)
                }
            }
        }
    }
}

struct SessionRow: View {
    let row: SessionList.Row
    let status: ActaStatus

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.session.asunto).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let matches = row.matches {
                Text("\(matches)").font(.caption2.monospacedDigit())
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        guard row.session.grabando, status.grabando else { return row.subtitle }
        let yo = status.pistas?["yo"]?.label ?? "—"
        let otros = status.pistas?["otros"]?.label ?? "—"
        return L("grabando · yo \(yo) · otros \(otros)", "recording · me \(yo) · others \(otros)")
    }

    private var color: Color {
        if row.session.grabando { return .red }
        return row.session.isUnfinished ? .orange : .secondary.opacity(0.5)
    }
}

/// Mirrors the menu bar actions; destructive ones confirm and name the folder.
struct SessionActions: View {
    @ObservedObject var state: AppState
    let session: SessionSummary

    var body: some View {
        Button(L("Renombrar…", "Rename…")) { state.rename(folder: session.carpeta, asunto: session.asunto) }
            .disabled(!session.canRename)
        Button(L("Mostrar en Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([session.folder]) }
        if session.canRetry {
            Button(L("Reintentar (transcripción o acta)", "Retry (transcript or minutes)")) {
                state.retry(folder: session.carpeta, asunto: session.asunto)
            }
        }
        Divider()
        Button(L("Mover a la Papelera…", "Move to the Trash…")) {
            state.trash(folder: session.carpeta, asunto: session.asunto, folderName: session.folderName)
        }
        .disabled(!session.canTrash)
    }
}

struct SessionDetail: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: ViewerModel
    let session: SessionSummary

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if session.grabando {
                ContentUnavailableView(L("Grabando ahora", "Recording now"), systemImage: "record.circle",
                                       description: Text(L("El acta aparecerá aquí al terminar la reunión.",
                                                           "The minutes will appear here when the meeting ends.")))
            } else {
                switch model.tab {
                case .acta: ActaTab(model: model, session: session)
                case .transcripcion: TranscriptTab(model: model, session: session)
                case .archivos: FilesTab(model: model, session: session)
                }
            }
        }
        .navigationTitle(session.asunto)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker(L("Vista", "View"), selection: $model.tab) {
                    ForEach(DetailTab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(session.grabando)
            }
            ToolbarItem {
                Button { model.focusSearch = true } label: { Label(L("Buscar", "Search"), systemImage: "magnifyingglass") }
                    .keyboardShortcut("f")
                    .help(L("Buscar en todas las reuniones (⌘F)", "Search all meetings (⌘F)"))
            }
            ToolbarItem {
                Button { model.copyForSharing(session) } label: {
                    Label(L("Copiar para compartir", "Copy to share"), systemImage: "doc.on.doc")
                }
                .help(L("Copia el acta sin el anexo ni las notas para el revisor",
                        "Copies the minutes without the appendix or the notes for the reviewer"))
                .disabled(!session.acta)
            }
            ToolbarItem {
                Menu {
                    SessionActions(state: state, session: session)
                } label: {
                    Label(L("Acciones", "Actions"), systemImage: "ellipsis.circle")
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.asunto).font(.title3.weight(.semibold))
                Text(details).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if session.canRetry {
                Button(L("Reintentar", "Retry")) { state.retry(folder: session.carpeta, asunto: session.asunto) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var details: String {
        var parts = [SessionList.Row(session: session, matches: nil).subtitle, session.folderName]
        if session.soloLocal { parts.append(L("solo local", "local only")) }
        parts.append(session.stateLabel)
        return parts.joined(separator: " · ")
    }
}

/// Transcript tab: one row per line, Yo/Otros tinted, read-only. A clicked timestamp in the
/// acta lands here highlighted; the player then starts at that second.
struct TranscriptTab: View {
    @ObservedObject var model: ViewerModel
    let session: SessionSummary
    @State private var lines: [TranscriptLine] = []
    @State private var matches: [Int] = []
    @State private var matchSet: Set<Int> = []
    @State private var current: Int?

    var body: some View {
        if !session.transcripcion {
            ContentUnavailableView(L("Todavía no hay transcripción", "No transcript yet"), systemImage: "text.alignleft",
                                   description: Text(L("Usa Reintentar.", "Use Retry.")))
        } else {
            VStack(spacing: 0) {
                MatchBar(model: model, count: matches.count, place: L("en la transcripción", "in the transcript"))
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(lines.indices, id: \.self) { index in
                                TranscriptRow(line: lines[index], highlighted: index == highlightIndex,
                                              matched: matchSet.contains(index), current: index == current) {
                                    model.jumpSeconds = lines[index].seconds
                                }
                                .id(index)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .onChange(of: model.jumpSeconds) { scrollToJump(proxy) }
                    .onChange(of: lines.count) { scrollToJump(proxy) }
                    .onChange(of: model.matchStep) { findNext(proxy) }
                    .onChange(of: model.query) { scrollToFirstMatch(proxy) }
                    // A clicked [hh:mm:ss] wins over the search when arriving at this tab.
                    .onAppear { if model.jumpSeconds != nil { scrollToJump(proxy) } else { scrollToFirstMatch(proxy) } }
                }
                PlayerBar(model: model, player: model.player, session: session)
            }
            .task(id: "\(session.id)|\(model.revision)") { load() }
            .onChange(of: model.query) { recount() }
        }
    }

    private var highlightIndex: Int? {
        model.jumpSeconds.flatMap { TranscriptLine.lineIndex(for: $0, in: lines) }
    }

    private func load() {
        let text = (try? String(contentsOf: session.transcriptFile, encoding: .utf8)) ?? ""
        lines = TranscriptLine.parseAll(text)
        recount()
    }

    private func recount() {
        matches = Search.lineIndices(query: model.query, in: lines)
        matchSet = Set(matches)
        model.transcriptMatchCount = matches.count
        current = matches.first
    }

    private func scrollToFirstMatch(_ proxy: ScrollViewProxy) {
        guard let first = matches.first else { return }
        proxy.scrollTo(first, anchor: .center)
    }

    private func scrollToJump(_ proxy: ScrollViewProxy) {
        guard let index = highlightIndex else { return }
        withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(index, anchor: .center) }
    }

    private func findNext(_ proxy: ScrollViewProxy) {
        guard let request = model.matchStep, !matches.isEmpty else { return }
        let next: Int
        if let current, let position = matches.firstIndex(of: current) {
            next = matches[(position + (request.backwards ? matches.count - 1 : 1)) % matches.count]
        } else {
            next = request.backwards ? matches.last! : matches.first!
        }
        current = next
        proxy.scrollTo(next, anchor: .center)
    }
}

struct TranscriptRow: View {
    let line: TranscriptLine
    let highlighted: Bool
    let matched: Bool
    let current: Bool
    let onTimestamp: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button(action: onTimestamp) {
                Text(Timestamps.format(line.seconds)).font(.system(size: 11, design: .monospaced))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L("Reproducir desde aquí con ▶", "Play from here with ▶"))
            Text(speaker).font(.caption.weight(.semibold)).foregroundStyle(tint).frame(width: InterfaceLanguage.current == .en ? 52 : 40, alignment: .leading)
            Text(line.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 3)
        .background(background)
    }

    private var speaker: String {
        switch line.speaker { case .yo: L("Yo", "Me"); case .otros: L("Otros", "Others"); case .unknown: "?" }
    }

    private var tint: Color {
        switch line.speaker { case .yo: .blue; case .otros: .teal; case .unknown: .secondary }
    }

    private var background: Color {
        if current { return Color.orange.opacity(0.45) }
        if highlighted { return Color.yellow.opacity(0.28) }
        if matched { return Color.yellow.opacity(0.18) }
        return .clear
    }
}

struct FileEntry: Identifiable, Hashable {
    let url: URL
    let size: Int64
    let kind: String
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

struct FilesTab: View {
    @ObservedObject var model: ViewerModel
    let session: SessionSummary
    @State private var files: [FileEntry] = []
    @State private var selection: FileEntry.ID?
    @State private var preview: URL?

    var body: some View {
        VStack(spacing: 0) {
            Table(files, selection: $selection) {
                TableColumn(L("Nombre", "Name")) { Text($0.name) }
                TableColumn(L("Tipo", "Kind")) { Text($0.kind).foregroundStyle(.secondary) }
                TableColumn(L("Tamaño", "Size")) { Text(ByteCountFormatter.string(fromByteCount: $0.size, countStyle: .file))
                    .monospacedDigit().foregroundStyle(.secondary) }
                    .width(min: 70, ideal: 90, max: 120)
            }
            .contextMenu(forSelectionType: FileEntry.ID.self) { ids in
                if let url = ids.first {
                    Button(L("Abrir", "Open")) { NSWorkspace.shared.open(url) }
                    Button(L("Vista rápida", "Quick Look")) { preview = url }
                    Button(L("Mostrar en Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            } primaryAction: { ids in
                if let url = ids.first { NSWorkspace.shared.open(url) }
            }
            .onKeyPress(.space) {
                guard let selection else { return .ignored }
                preview = selection
                return .handled
            }
            .quickLookPreview($preview)
            Divider()
            HStack {
                Text(session.audio ? L("reunion.m4a se conserva siempre", "reunion.m4a is always kept") : "")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(L("Mostrar en Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([session.folder]) }
            }
            .padding(10)
        }
        .task(id: "\(session.id)|\(model.sessions.count)|\(session.audio)|\(session.acta)") { files = Self.list(session.folder) }
    }

    static func list(_ folder: URL) -> [FileEntry] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentTypeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { return nil }
            return FileEntry(url: url, size: Int64(values.fileSize ?? 0),
                             kind: values.contentType?.localizedDescription ?? url.pathExtension)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// ⌘F puts the cursor in the sidebar search (macOS 15+; on 14 the toolbar button only shows it).
struct SearchFocus: ViewModifier {
    @Binding var request: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            FocusedSearch(content: content, request: $request)
        } else {
            content.onChange(of: request) { request = false }
        }
    }
}

@available(macOS 15.0, *)
private struct FocusedSearch<Content: View>: View {
    let content: Content
    @Binding var request: Bool
    @FocusState private var focused: Bool

    var body: some View {
        content
            .searchFocused($focused)
            .onChange(of: request) {
                if request { focused = true; request = false }
            }
    }
}
