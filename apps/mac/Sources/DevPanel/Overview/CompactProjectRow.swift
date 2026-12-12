import AppKit
import DevPanelKit
import SwiftUI

struct CompactProjectRow: View {
    let model: AppModel
    let prefs: ViewPreferences
    let item: FilteredProject
    let search: String
    let layout: ColumnLayout
    let problems: [OverviewProblem]
    private var problem: OverviewProblem? { problems.first }
    let forceStop: (ForceStopTarget) -> Void
    let diagnose: (OverviewDiagnosis) -> Void

    @Environment(\.isStale) private var stale
    @Environment(\.hoverEnabled) private var hoverEnabled
    @State private var headerHovered = false
    @Environment(OptionPresenter.self) private var options: OptionPresenter?
    @Environment(EditorPresenter.self) private var editor: EditorPresenter?

    @State private var showPolicy = false
    private var project: ProjectView { item.project }

    @State private var collapsedSearch: String?
    @State private var digest: LogDigest?
    private var showMetrics: Bool { prefs.metricProjects.contains(project.id) }

    private var serviceMatch: Bool {
        guard !search.isEmpty else { return false }
        let group = prefs.organization.groupID(for: project).flatMap { id in
            prefs.organization.groups(in: model.projects).first(where: { $0.id == id })?.name
        }
        let identifiers = [project.name, project.root, project.id, prefs.library.aliases[project.id] ?? "", group ?? "", project.instance?.name ?? ""]
        return !identifiers.contains { $0.localizedCaseInsensitiveContains(search) }
            && (Int(search.hasPrefix(":") ? String(search.dropFirst()) : search) != nil || item.services.contains { $0.name.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search) })
    }

    private var collapsed: Bool { serviceMatch ? collapsedSearch == search : prefs.isCollapsed(project.id) }

    private var evidenceRunID: RunID? {
        guard model.isConnected, let problem, problem.isFailure else { return nil }
        return problem.runID
    }

    private func issueText(_ problem: OverviewProblem) -> String {
        guard problem.isFailure else { return problem.summary }
        return "运行失败 · " + (problem.evidence(in: digest) ?? problem.summary)
    }

    private var identity: String? {
        project.distinguishingName(in: model.projects) ?? prefs.library.aliases[project.id]
    }

    private var scope: ProjectControls { ProjectControls(project) }
    @State private var editingAlias = false
    @State private var alias = ""
    @State private var confirmStopAll = false
    @State private var editingScope: ProjectView?
    @State private var fileService: ServiceView?

    private var defaultFileService: ServiceView? {
        let candidates = scope.main.isEmpty ? project.services : scope.main
        return candidates.first { !prefs.library.files(ServiceRef(project.id, $0.id)).isEmpty }
            ?? candidates.first { service in
                guard let cmd = model.serviceConfig(project.id, service.id)?.command.first else { return false }
                return ["java", "mvn", "mvnw", "gradle", "gradlew"].contains((cmd as NSString).lastPathComponent)
            } ?? candidates.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let problem { warning(problem) }
            if let result = model.actionResults[project.id] {
                ResultBar(model: model, project: project, result: result)
            }
            if !collapsed {
                if showMetrics {
                    VStack(alignment: .leading, spacing: 8) {
                        ProjectIdentityCaption(project: project)
                        if project.services.contains(where: { $0.currentRun != nil }) {
                            ResourceUsageLabel { model.projectStats(project.id)?.total }
                        }
                        if !model.params(project.id).isEmpty {
                            ProjectOptionGroups(model: model, project: project, prefs: prefs)
                        }
                        QuickActionsRow(model: model, project: project)
                        ServiceTable(model: model, project: project, services: item.services,
                            params: model.params(project.id), layout: layout, forceStop: forceStop)
                    }
                    .padding(10)
                    .task(id: project.services.compactMap { $0.currentRun?.id }) {
                        for service in project.services {
                            if let run = service.currentRun { await model.loadRunDetail(run.id) }
                        }
                    }
                } else {
                    serviceRows(item.services.filter { $0.followProject != false })
                    let auxiliary = item.services.filter { $0.followProject == false }
                    if !auxiliary.isEmpty {
                        HStack(spacing: 10) {
                            Text("辅助服务").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text2)
                            Rectangle().fill(Theme.line2).frame(height: 0.5)
                        }
                        .padding(.leading, ProjectColumns.serviceIndent(layout.compact))
                        .padding(.trailing, 10).padding(.vertical, 5)
                        serviceRows(auxiliary)
                    }
                }
            }
        }
        .padding(.bottom, collapsed ? 0 : 4)
        .background {
            if !collapsed {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Theme.line2, lineWidth: 0.5)
                    .padding(.horizontal, -6)
            }
        }
        .onChange(of: search) { collapsedSearch = nil }
        .alert("搜索别名", isPresented: $editingAlias) {
            TextField("可选，留空清除", text: $alias)
            Button("保存") { prefs.library.setAlias(alias, for: project.id) }
            Button("取消", role: .cancel) {}
        }
        .alert("停止 \(project.name) 的全部服务？", isPresented: $confirmStopAll) {
            Button("停止全部", role: .destructive) {
                if let request = scope.request(.stop, includeIndependent: true), model.isConnected {
                    Task { await model.runAction(request) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("同时停止独立运行的辅助服务。") }
        .sheet(item: $editingScope) { ProjectScopeSheet(model: model, project: $0) }
        .sheet(item: $fileService) {
            ConfigurationPreview(model: model, project: project, service: $0, library: prefs.library)
        }
        .sheet(isPresented: $showPolicy) { PolicySheet(model: model, project: project) }
        .task(id: evidenceRunID) {
            guard let id = evidenceRunID, let client = model.client else { return }
            let result = try? await client.digest(id)
            guard !Task.isCancelled, result?.runId == id else { return }
            digest = result
        }
    }

    private func serviceRows(_ services: [ServiceView]) -> some View {
        ForEach(services) { service in
            if service.id != services.first?.id {
                Rectangle().fill(Theme.line).frame(height: 0.5)
                    .padding(.leading, ProjectColumns.serviceIndent(layout.compact) + ProjectColumns.serviceIconAndGap)
                    .padding(.trailing, 10)
            }
            ServiceRow(model: model, project: project, service: service, params: [],
                       layout: layout, forceStop: forceStop, simple: true)
        }
    }

    private func show(_ problem: OverviewProblem) {
        diagnose(OverviewDiagnosis(projectName: project.name, problem: problem,
            digest: digest?.runId == problem.runID ? digest : nil))
    }

    private func warning(_ problem: OverviewProblem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber)
            Text(problem.serviceName + " · " + issueText(problem)).lineLimit(1).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if problems.count > 1 {
                Menu("查看异常（\(problems.count)）") {
                    ForEach(problems) { issue in
                        Button(issue.serviceName + " · " + issue.summary) { show(issue) }
                    }
                }.fixedSize().disabled(stale)
            } else {
                if problem.isFailure, let service = project.service(problem.ref.serviceId), service.state.isStartable,
                   scope.main.contains(where: { $0.id == service.id }), scope.targetIDs(.start).count != 1 {
                    Button("重试 " + service.name) {
                        let request = ActionRequest(projectId: project.id, serviceIds: [service.id], action: .start)
                        Task { await model.runAction(request) }
                    }.disabled(stale || model.hasPendingAction(projectId: project.id, serviceId: service.id))
                }
                Button("查看错误") { show(problem) }.disabled(stale)
                    .accessibilityIdentifier("overview-error-" + project.id)
            }
            let failures = problems.filter(\.canAcknowledge)
            if problems.count == 1 && problem.canAcknowledge {
                Button("知道了") { prefs.acknowledge(problem) }
                    .help("收起这次失败提醒")
            } else if !failures.isEmpty {
                Menu("知道了") {
                    ForEach(failures) { failure in
                        Button(failure.serviceName + " · " + failure.summary) { prefs.acknowledge(failure) }
                    }
                }.fixedSize()
            }
        }
        .font(.callout).controlSize(.small)
        .padding(.leading, 40).padding(.trailing, 12).padding(.vertical, 5)
        .background(Theme.amberSoft)
    }

    private var needsAttention: Bool {
        scope.main.contains(where: { $0.state == .failed || $0.state == .unknown ||
            $0.stopTimedOut || $0.currentRun?.ready?.state == .timedOut })
    }

    private var statusColor: Color {
        if needsAttention { return Theme.amber }
        if scope.running == scope.main.count && scope.running > 0 { return Theme.green }
        return scope.hasActive ? Theme.accent2 : Theme.text3
    }

    private func toggleExpansion() {
        prefs.library.visit(project.id)
        if serviceMatch { collapsedSearch = collapsed ? nil : search }
        else { prefs.toggleCollapsed(project.id) }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button(action: toggleExpansion) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 16, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(collapsed ? "展开" : "折叠")
            ArrangementHandle(value: .project(project.id), label: "拖动项目 " + project.name,
                              symbol: "folder.fill", tint: collapsed ? .cyan : Theme.accent)
                .onTapGesture(perform: toggleExpansion)
            Button(action: toggleExpansion) {
                HStack(spacing: 6) {
                    Text(project.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    if let identity {
                        Text(identity).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    if prefs.library.pinned.contains(project.id) {
                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityLabel("已固定")
                    }
                }.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .font(.system(size: 13, weight: collapsed ? .medium : .semibold))
                .help(project.root + "\n" + project.id)
                .accessibilityValue(collapsed ? "已折叠" : "已展开")
                .accessibilityIdentifier("project-disclosure-" + project.id)
            Button { editingScope = project } label: {
                HStack(spacing: 6) {
                    statusIndicator
                    Text(scope.status).fontWeight(.medium).monospacedDigit().lineLimit(1).layoutPriority(1)
                        .foregroundStyle(scope.hasActive || needsAttention ? Theme.text : Theme.text2)
                    if scope.auxiliaryActive > 0 {
                        Text(layout.compact ? "辅 \(scope.auxiliaryActive)" : "辅助运行 \(scope.auxiliaryActive)").foregroundStyle(.secondary)
                            .font(.caption).lineLimit(1).help("单独运行，不随项目启停")
                    }
                }.font(.callout).frame(width: ProjectColumns.status(layout.compact), alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(stale).help("设置跟随项目启停的服务").staleDimmed()
            if !layout.compact {
                Text(LaunchProfile.summary(model.params(project.id)) ?? "")
                    .font(.callout.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).frame(width: ProjectColumns.profile, alignment: .leading)
                    .help("下次启动配置")
            }
            ProjectWebLinks(model: model, scope: scope, links: prefs.serviceLinks)
                .frame(width: ProjectColumns.web(layout.compact), alignment: .leading)
            logButton
            Button { fileService = defaultFileService } label: {
                Image(systemName: "doc.text")
                    .frame(width: ProjectColumns.button(layout.compact), height: 28).contentShape(Rectangle())
            }.buttonStyle(.borderless).foregroundStyle(.secondary).help("查看配置文件")
                .accessibilityLabel("查看 " + project.name + " 配置文件")
            ProjectControlsBar(model: model, prefs: prefs, scope: scope, compact: layout.compact)
            more
        }
        .frame(minHeight: collapsed ? 36 : 40)
        .background {
            if collapsed {
                RoundedRectangle(cornerRadius: 8).fill(headerHovered ? Theme.graySoft : .clear)
                    .padding(.horizontal, -6)
            } else {
                UnevenRoundedRectangle(topLeadingRadius: 11, topTrailingRadius: 11)
                    .fill(LinearGradient(colors: [Theme.accent.opacity(0.13), Theme.accent.opacity(0.045)],
                                         startPoint: .leading, endPoint: .trailing))
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 0.5) }
                    .padding(.horizontal, -6)
            }
        }
        .onHover { headerHovered = hoverEnabled && $0 }
        .contextMenu { projectMenu }
        .modifier(ArrangementDrop { value, after in
            switch value {
            case .project(let id):
                guard id != project.id, model.projects.contains(where: { $0.id == id }) else { return false }
                prefs.organization.placeProject(id, beside: project.id, after: after, projects: model.projects)
                return true
            case .group(let id):
                guard prefs.organization.groupID(for: project) == nil else { return false }
                prefs.organization.placeSection(id, beside: ProjectOrganization.projectSectionID(project.id), after: after, projects: model.projects)
                return true
            case .service: return false
            }
        })
    }

    @ViewBuilder private var statusIndicator: some View {
        let color = stale ? Theme.text2 : statusColor
        if needsAttention {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(color).frame(width: 14).accessibilityHidden(true)
        } else if scope.main.isEmpty {
            Image(systemName: "link").foregroundStyle(Theme.text2)
                .frame(width: 14).accessibilityHidden(true)
        } else if scope.hasActive {
            Circle().strokeBorder(color.opacity(0.2), lineWidth: 2.5)
                .overlay {
                    Circle().inset(by: 1.25)
                        .trim(from: 0, to: CGFloat(scope.running) / CGFloat(scope.main.count))
                        .stroke(color, lineWidth: 2.5)
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 14, height: 14).accessibilityHidden(true)
        } else {
            Image(systemName: "stop.circle").foregroundStyle(Theme.text2)
                .frame(width: 14).accessibilityHidden(true)
        }
    }

    private var logButton: some View {
        let symbol = Image(systemName: "terminal")
        let choices = scope.main.isEmpty ? project.services : scope.main
        return Group {
            if choices.count == 1, let service = choices.first {
                Button { model.openLogs(ServiceRef(project.id, service.id)) } label: {
                    symbol.frame(width: ProjectColumns.button(layout.compact), height: 28).contentShape(Rectangle())
                }.buttonStyle(.borderless)
            } else {
                Menu {
                    ForEach(choices, id: \.id) { service in
                        Button(service.name) { model.openLogs(ServiceRef(project.id, service.id)) }
                    }
                } label: { symbol }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Theme.text2)
                .fixedSize().frame(width: ProjectColumns.button(layout.compact))
            }
        }
        .foregroundStyle(.secondary).help("打开日志").accessibilityLabel("打开 " + project.name + " 日志")
    }

    private var more: some View {
        MoreMenu(help: project.name + " · 更多操作") { projectMenu }
    }

    @ViewBuilder private var projectMenu: some View {
        Button(prefs.library.pinned.contains(project.id) ? "取消固定" : "固定到顶部") {
            prefs.library.togglePin(project.id)
        }
        Button("项目启停范围…") { editingScope = project }.disabled(stale)
        Button("查看配置文件…") { fileService = defaultFileService }
        Button("搜索别名…") { alias = prefs.library.aliases[project.id] ?? ""; editingAlias = true }
        if !scope.auxiliary.isEmpty {
            Button("停止全部，含辅助服务…") { confirmStopAll = true }
                .disabled(stale || scope.request(.stop, includeIndependent: true) == nil)
        }
        if !project.actions.isEmpty {
            Menu("快捷操作") {
                ForEach(project.actions) { action in
                    Button(action.name) { model.requestQuickAction(project.id, actionId: action.id) }
                }
            }.disabled(stale)
        }
        Button(showMetrics && !collapsed ? "收起运行指标" : "查看运行指标与选项") {
            if showMetrics && !collapsed { prefs.metricProjects.remove(project.id) }
            else { prefs.metricProjects.insert(project.id) }
            collapsedSearch = nil
            prefs.setCollapsed(project.id, false)
        }
        Divider()
        ProjectArrangementMenu(organization: prefs.organization, project: project, projects: model.projects)
        Divider()
        if project.maven != nil { Button("Maven…") { model.selectProject(project.id, tab: .maven) }.disabled(stale) }
        Button("项目工具…") { model.selectProject(project.id) }
        Button("添加选项…") { options?.add(project.id) }.disabled(stale)
        Button("AI 权限…") { showPolicy = true }.disabled(stale)
        Button("编辑项目…") { editor?.edit(project.id) }
            .disabled(stale)
        Button("导出共享配置…") { editor?.portable(.export(project.id)) }.disabled(stale)
        Button("复制项目 ID") { copy(project.id) }
        Button("在 Finder 中显示") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.root)])
        }
        if let force = scope.request(.forceStop) {
            Divider()
            Button("强制停止…") { forceStop(ForceStopTarget(projectId: project.id, serviceIds: force.serviceIds)) }
                .disabled(stale)
        }
        Divider()
        Button("移除项目…") { editor?.remove(project.id) }
            .disabled(stale)
    }
}
