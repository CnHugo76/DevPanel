import AppKit
import DevPanelKit
import SwiftUI

struct ConfigurationPreview: View {
    let model: AppModel
    let project: ProjectView
    @State var service: ServiceView
    let library: ProjectLibrary

    @Environment(\.dismiss) private var dismiss
    @State private var files: [String] = []
    @State private var selected: String?
    @State private var text: String?
    @State private var error: String?
    @State private var scanning = true
    @State private var generation = 0
    @State private var search = ""
    @State private var advance = 0
    @State private var filter = ""
    @FocusState private var searchFocused: Bool

    private var ref: ServiceRef { ServiceRef(project.id, service.id) }
    private var config: ServiceConfig? { model.serviceConfig(project.id, service.id) }
    private var source: ConfigurationFiles { ConfigurationFiles(root: project.root, cwd: config?.cwd ?? ".") }
    private var runID: RunID? { model.project(project.id)?.service(service.id)?.currentRun?.id }
    private var current: String? { LaunchProfile.current(runID.flatMap { model.inspector.runDetails[$0] }) }
    private var next: String? { LaunchProfile.summary(model.params(project.id), service: service.id) }

    private var configReady: Bool { model.currentConfig(project.id) != nil }
    private var empty: Bool { files.isEmpty && !scanning }

    private static let formats = "支持 .env、JSON、YAML、Properties、TOML、INI、XML、CONF、TXT 和常见前端配置文件（如 vite.config.ts）。"

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(project.name).font(.headline).lineLimit(1)
                Picker("服务", selection: Binding(get: { service.id }, set: { id in
                    if id != service.id, let next = project.service(id) {
                        scanning = true
                        search = ""
                        advance = 0
                        service = next
                        files = []
                        select(nil)
                        filter = ""
                    }
                })) {
                    ForEach(project.services) { Text($0.name).tag($0.id) }
                }.labelsHidden().frame(maxWidth: 155)
                if let current { profileLink("本次启动", current) }
                if let next { profileLink("下次启动", next) }
                Spacer()
                Button {
                    if model.configFailed(project.id) { model.retryConfig(project.id) }
                    generation += 1
                } label: { Image(systemName: "arrow.clockwise") }
                    .keyboardShortcut("r").help("重新读取磁盘")
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(12)
            Divider()
            if model.configFailed(project.id) {
                ConfigLoadFailure(model: model, id: project.id)
            } else if model.project(project.id) == nil {
                Text("该项目已移除").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !configReady {
                ProgressView("配置读取中…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if config == nil {
                Text("该服务已移除").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if empty {
                VStack(spacing: 14) {
                    Image(systemName: "doc.text.magnifyingglass").font(.largeTitle).foregroundStyle(.secondary)
                    Text("没有发现常用配置").font(.headline)
                    Text(Self.formats).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
                    Button("选择配置文件…") { pickFile() }
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let selected {
                HStack(spacing: 0) {
                    sidebar.frame(width: 252)
                    Divider()
                    reader(selected).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: min(files.isEmpty ? 650 : 946, (NSScreen.main?.visibleFrame.width ?? 1060) - 80),
               height: min(files.isEmpty ? 308 : 604, (NSScreen.main?.visibleFrame.height ?? 730) - 100))
        .background(Theme.window)
        .task(id: ScanKey(service: service.id, run: runID, profile: current ?? next,
                          cwd: configReady ? config?.cwd : nil, generation: generation)) {
            guard configReady, config != nil else { return }
            scanning = true
            if let runID, model.inspector.runDetails[runID] == nil { await model.loadRunDetail(runID) }
            guard !Task.isCancelled else { return }
            let source = source, pinned = library.files(ref), profile = current ?? next, last = library.lastFile(ref)
            let preferred = selected ?? last
            let result = await Task.detached(priority: .userInitiated) {
                source.discover(pinned: pinned, profile: profile, last: preferred)
            }.value
            guard !Task.isCancelled else { return }
            files = result
            scanning = false
            if result.isEmpty { filter = "" }
            select((selected ?? last).flatMap { result.contains($0) ? $0 : nil } ?? result.first)
        }
        .task(id: ReadKey(service: service.id, file: selected, generation: generation)) {
            guard let selected else { return }
            let source = source
            let result = await Task.detached(priority: .userInitiated) { Result { try source.preview(selected) } }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let value):
                text = value
                error = nil
                library.rememberFile(selected, for: ref)
            case .failure(let failure): error = failure.localizedDescription; text = ""
            }
        }
    }

    private struct ScanKey: Equatable { let service: ServiceID; let run: RunID?; let profile: String?; let cwd: String?; let generation: Int }
    private struct ReadKey: Equatable { let service: ServiceID; let file: String?; let generation: Int }

    private func select(_ path: String?) {
        guard path != selected else { return }
        text = nil
        error = nil
        selected = path
    }

    @ViewBuilder private func profileLink(_ title: String, _ value: String) -> some View {
        let candidates = files.filter { ConfigurationFiles.matchesProfile($0, profile: value) }
        let label = title + "  " + value
        if candidates.count == 1, let file = candidates.first {
            Button(label) { filter = ""; select(file) }
                .buttonStyle(.link).help("查看同名候选文件 " + file)
        } else if candidates.count > 1 {
            Menu(label) {
                ForEach(candidates, id: \.self) { file in
                    Button(file) { filter = ""; select(file) }
                }
            }.lineLimit(1).help(label)
        } else {
            Text(label).foregroundStyle(Theme.text2).lineLimit(1).help(label)
        }
    }

    private var sidebar: some View {
        let visible = files.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }
        return VStack(spacing: 0) {
            TextField("筛选文件", text: $filter).textFieldStyle(.roundedBorder).padding(10)
            List(selection: Binding(get: { selected }, set: { if let path = $0 { select(path) } })) {
                let pins = library.files(ref)
                ForEach(visible, id: \.self) { file in
                    let name = (file as NSString).lastPathComponent
                    let folder = (file as NSString).deletingLastPathComponent
                    let pinned = pins.contains(file)
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.body)
                            if !folder.isEmpty { Text(folder).font(.caption).foregroundStyle(.secondary) }
                        }
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            library.toggleFile(file, for: ref)
                            if !pinned { files.removeAll { $0 == file }; files.insert(file, at: 0) }
                        } label: {
                            Image(systemName: pinned ? "pin.fill" : "pin").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).help(pinned ? "取消固定" : "固定此文件")
                    }.padding(.vertical, 4).help(file).tag(file)
                }
            }.listStyle(.inset)
            .overlay {
                if visible.isEmpty {
                    VStack {
                        Text("没有匹配的文件").foregroundStyle(.secondary)
                        Button("清除筛选") { filter = "" }.buttonStyle(.link)
                    }
                }
            }
            Divider()
            Button("选择其他文件…") { pickFile() }.help(Self.formats).disabled(scanning).padding(10)
        }
    }

    private func reader(_ file: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("在文件内查找", text: $search).focused($searchFocused)
                    .textFieldStyle(.roundedBorder).onSubmit { advance += 1 }
                if !search.isEmpty, let text, text.range(of: search, options: .caseInsensitive) == nil {
                    Text("未找到").foregroundStyle(.secondary)
                }
                Button { searchFocused = true } label: { Image(systemName: "magnifyingglass") }
                    .keyboardShortcut("f").help("查找")
                Button("Finder") {
                    if let url = source.fileURL(file) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Button("编辑器打开") {
                    guard let url = source.fileURL(file) else { return }
                    NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                            configuration: NSWorkspace.OpenConfiguration())
                }.help("在文本编辑中打开磁盘原文件")
            }.padding(10)
            Divider()
            if let error {
                Text(error).foregroundStyle(Theme.text2).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let text {
                if text.isEmpty {
                    Text("文件为空").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ConfigurationText(content: text, query: search, advance: advance).id(file)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Text(file).lineLimit(1).truncationMode(.middle).help(file)
                Spacer()
                Text("磁盘文件 · 只读 · 常见敏感字段已遮盖").fixedSize()
            }.font(.caption).foregroundStyle(Theme.text2).padding(9)
        }
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.directoryURL = source.root
        panel.message = Self.formats
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "查看"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let path = source.relative(url), source.fileURL(path) != nil else {
            let warning = NSAlert()
            warning.messageText = "请选择项目内的文本配置文件"
            warning.informativeText = Self.formats
            warning.runModal()
            return
        }
        filter = ""
        if !files.contains(path) { files.insert(path, at: 0) }
        generation += 1
        select(path)
    }
}

/// AppKit keeps text selectable, including a partial value on a long line.
private struct ConfigurationText: NSViewRepresentable {
    let content: String
    let query: String
    let advance: Int

    final class Coordinator {
        var query = ""
        var advance = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let view = NSTextView.scrollableTextView()
        let text = view.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        text.textContainerInset = NSSize(width: 10, height: 10)
        text.textColor = .textColor
        return view
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let text = view.documentView as? NSTextView else { return }
        let changed = text.string != content
        if changed {
            text.string = content
            if let storage = text.textStorage {
                let whole = NSRange(location: 0, length: storage.length)
                storage.beginEditing()
                storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: whole)
                let attributes: [(String, NSColor)] = [
                    (#"(?m)^[ \t]*[a-zA-Z0-9_.$-]+(?=[ \t]*[:=])"#, .systemBlue),
                    (#"(?m)^[ \t]*[#;!].*$"#, .secondaryLabelColor)
                ]
                for (pattern, color) in attributes {
                    guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                    regex.enumerateMatches(in: content, range: whole) { match, _, _ in
                        if let range = match?.range { storage.addAttribute(.foregroundColor, value: color, range: range) }
                    }
                }
                storage.endEditing()
            }
            text.scrollToBeginningOfDocument(nil)
        }
        let coordinator = context.coordinator
        guard changed || coordinator.query != query || coordinator.advance != advance else { return }
        let next = !changed && coordinator.query == query
        coordinator.query = query
        coordinator.advance = advance
        let string = content as NSString
        let start = next ? min(string.length, NSMaxRange(text.selectedRange())) : 0
        guard !query.isEmpty else { text.setSelectedRange(NSRange(location: 0, length: 0)); return }
        var range = string.range(of: query, options: [.caseInsensitive], range: NSRange(location: start, length: string.length - start))
        if range.location == NSNotFound { range = string.range(of: query, options: [.caseInsensitive]) }
        if range.location != NSNotFound {
            text.setSelectedRange(range)
            text.scrollRangeToVisible(range)
            text.showFindIndicator(for: range)
        } else { text.setSelectedRange(NSRange(location: 0, length: 0)) }
    }
}
