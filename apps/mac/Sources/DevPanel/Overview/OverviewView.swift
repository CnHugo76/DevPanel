import AppKit
import DevPanelKit
import SwiftUI

struct OverviewView: View {
    let model: AppModel
    let prefs: ViewPreferences
    let query: String
    let compact: Bool

    @Environment(EditorPresenter.self) private var editor: EditorPresenter?
    @State private var forceStop: ForceStopTarget?
    @State private var diagnosis: OverviewDiagnosis?
    @State private var filteredCollapsed = Set<String>()
    @State private var rowWidth: CGFloat = 0

    var body: some View {
        let sections = prefs.filteredSections(model, query: query)
        let list = CompactProjectList(sections: sections, filter: prefs.overviewFilter,
            pinnedIDs: prefs.library.pinned, isAcknowledged: prefs.isAcknowledged)
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let revealMatches = searching || prefs.overviewFilter != .all
        GeometryReader { geo in
            let width = max(0, geo.size.width - 50)
            let layout = ColumnLayout.make(tableWidth: width, compact: compact)
            VStack(spacing: 0) {
                ProjectColumnHeadings(compact: layout.compact)
                    .padding(.leading, 22)
                    .padding(.trailing, rowWidth > 0 ? max(0, geo.size.width - 22 - rowWidth) : 22)
                Divider()
                ScrollViewReader { proxy in
                    List {
                        ForEach(list.pinned) { item in
                            row(item, layout: layout, problems: list.problems[item.id] ?? [])
                        }
                        ForEach(list.sections) { section in
                            let collapsed = prefs.organization.collapseBinding(section.id, filtering: revealMatches, temporary: $filteredCollapsed)
                            if section.group != nil {
                                ProjectGroupHeader(organization: prefs.organization, section: section,
                                    projects: model.projects, collapsed: collapsed)
                                    .id(section.id)
                            }
                            if section.group == nil || !collapsed.wrappedValue {
                                ForEach(section.projects) { item in
                                    row(item, layout: layout, problems: list.problems[item.id] ?? [])
                                }
                                if section.group != nil && section.projects.isEmpty {
                                    Text(section.members.isEmpty ? "可拖入项目或在分组菜单中添加成员" : "匹配的项目已固定在顶部")
                                        .font(.callout).foregroundStyle(.secondary).padding(8)
                                }
                            }
                        }
                        if !revealMatches && !prefs.organization.groups(in: model.projects).isEmpty {
                            UngroupedDropArea(organization: prefs.organization, projects: model.projects)
                        }
                    }
                    .listStyle(.inset)
                    .environment(\.defaultMinListRowHeight, 32)
                    .overlay {
                        if list.pinned.isEmpty && list.sections.isEmpty {
                            ContentUnavailableView(sections.isEmpty ? EmptyStateCopy.noMatch(query) : "没有符合此状态的项目",
                                                   systemImage: "magnifyingglass")
                        }
                    }
                    .onChange(of: query) { filteredCollapsed.removeAll() }
                    .onChange(of: prefs.overviewFilter) { filteredCollapsed.removeAll() }
                    .onChange(of: editor?.revealGeneration) { _, _ in
                        if let id = editor?.revealProject, let p = model.project(id) { prefs.reveal(p) }
                    }
                    .onChange(of: prefs.locateGeneration) { _, _ in
                        guard let id = prefs.locateProject else { return }
                        Task { @MainActor in await Task.yield(); proxy.scrollTo(id, anchor: .top) }
                    }
                    .onChange(of: prefs.organization.revealGeneration) { _, _ in
                        guard let id = prefs.organization.revealGroup else { return }
                        prefs.overviewFilter = .all
                        Task { @MainActor in await Task.yield(); proxy.scrollTo(id, anchor: .top) }
                    }
                }
            }
        }
        .sheet(item: $diagnosis) { OverviewProblemSheet(model: model, diagnosis: $0) }
        .forceStopConfirmation(model: model, target: $forceStop)
    }

    private func row(_ item: FilteredProject, layout: ColumnLayout, problems: [OverviewProblem] = []) -> some View {
        CompactProjectRow(model: model, prefs: prefs, item: item, search: query.trimmingCharacters(in: .whitespacesAndNewlines),
                          layout: layout, problems: problems, forceStop: { forceStop = $0 }, diagnose: { diagnosis = $0 })
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                // The system reserves space for a legacy scrollbar only when needed.
                if width > 0 { rowWidth = width }
            }
            .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
            .listRowSeparator(.hidden)
            .id(item.id)
    }
}

/// Center the symbols and labels in the same columns at every sidebar width.
enum ProjectColumns {
    static func status(_ compact: Bool) -> CGFloat { compact ? 108 : 144 }
    static let profile: CGFloat = 84
    static func serviceIndent(_ compact: Bool) -> CGFloat { compact ? 24 : 46 }
    static let serviceIconAndGap: CGFloat = 26
    static func web(_ compact: Bool) -> CGFloat { compact ? 66 : 94 }
    static func button(_ compact: Bool) -> CGFloat { compact ? 28 : 36 }
}

private struct ProjectColumnHeadings: View {
    let compact: Bool
    var body: some View {
        HStack(spacing: 6) {
            Text("项目").padding(.leading, 22).frame(maxWidth: .infinity, alignment: .leading)
            Text("应用状态").frame(width: ProjectColumns.status(compact), alignment: .leading)
            if !compact {
                Text("下次启动").frame(width: ProjectColumns.profile, alignment: .leading)
            }
            Text("访问").frame(width: ProjectColumns.web(compact), alignment: .leading)
            ForEach(["日志", "配置", "启动", "重启", "停止"], id: \.self) { name in
                Text(name).frame(width: ProjectColumns.button(compact))
            }
            Color.clear.frame(width: 28, height: 1)
        }
        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(height: 30)
    }
}

func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

// MARK: - Result bar

struct ResultBar: View {
    let model: AppModel
    let project: ProjectView
    let result: ActionResult

    var body: some View {
        if let summary {
            let c = colors(summary.tone)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                (Text(summary.title + "：").fontWeight(.semibold).foregroundColor(c.fg)
                    + Text(itemsText(summary)).foregroundColor(Theme.text)
                    + Text(summary.hint.map { " " + $0 } ?? "").foregroundColor(Theme.text2)
                    + Text(summary.sourceNote.map { "（\($0)）" } ?? "").foregroundColor(Theme.text3))
                    .font(.system(size: 12.5))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                Button {
                    model.dismissResult(project.id)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text3)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(c.bg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(c.border))
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }

    private var summary: OperationSummary? {
        if let error = result.error { return .rejected(error) }
        guard let op = model.finishedOperation(for: project.id) else { return nil }
        return op.overviewSummary(in: project)
    }

    private func itemsText(_ s: OperationSummary) -> String {
        s.items.map { $0.name.isEmpty ? $0.text : "\($0.name) \($0.text)" }.joined(separator: " · ")
    }

    private func colors(_ tone: OperationSummary.Tone) -> (fg: Color, bg: Color, border: Color) {
        switch tone {
        case .ok: Theme.colors(.green)
        case .warn: Theme.colors(.amber)
        case .bad: Theme.colors(.red)
        }
    }
}

// MARK: - Flow layout

/// Wraps children onto new lines (option chips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = itemSize(subviews[i], width: bounds.width)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for i in subviews.indices {
            let size = itemSize(subviews[i], width: width)
            // A scheduled label can be absent before its threshold; it occupies no gap.
            guard size != .zero else { continue }
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row(indices: [], y: current.y + current.height + spacing)
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(i)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }

    private func itemSize(_ subview: LayoutSubview, width: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        return subview.sizeThatFits(ProposedViewSize(width: min(ideal.width, width), height: nil))
    }
}

extension ViewPreferences {
    func filteredSections(_ model: AppModel, query: String) -> [ProjectSection] {
        organization.sections(model.projects, query: query, aliases: library.aliases) { project, service in
            ServiceLinkSuggestions.ports(listening: model.listening(for: service, in: project.id),
                config: model.serviceConfig(project.id, service.id), params: model.params(project.id))
        }
    }
}
