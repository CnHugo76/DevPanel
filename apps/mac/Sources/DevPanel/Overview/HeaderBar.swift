import DevPanelKit
import SwiftUI

struct WorkspaceToolbar: ViewModifier {
    let model: AppModel
    @Bindable var prefs: ViewPreferences
    @Binding var query: String
    @Environment(AppController.self) private var app: AppController?
    @Environment(EditorPresenter.self) private var editor: EditorPresenter?
    @State private var creatingGroup = false
    @State private var showingResources = false

    @State private var searchPresented = false

    func body(content: Content) -> some View {
        content
            .searchable(text: $query, isPresented: $searchPresented, placement: .toolbar,
                        prompt: "搜索项目、服务或端口")
            .onChange(of: app?.overviewFocus) { _, _ in searchPresented = true }
            .toolbar {
                if model.hasInspectorSelection {
                    ToolbarItem(placement: .navigation) {
                        Button { model.select(nil) } label: {
                            Label("返回总览", systemImage: "chevron.backward")
                        }.help("返回总览").keyboardShortcut("[", modifiers: .command)
                    }
                }
                if model.connectionStatus != .connected {
                    ToolbarItem(placement: .status) { ConnectionStatusLabel(model: model) }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { prefs.switchingProject = true } label: {
                        Label("快速定位", systemImage: "rectangle.and.text.magnifyingglass")
                    }.help("快速定位（⌘K）").disabled(model.projects.isEmpty)
                    Button { editor?.openNew() } label: {
                        Label("添加项目", systemImage: "plus")
                    }.help("添加项目（⌘N）").disabled(!model.isConnected)
                    options
                }
            }
            .sheet(isPresented: $creatingGroup) {
                ProjectGroupEditor(organization: prefs.organization, projects: model.projects)
            }
            .sheet(isPresented: $prefs.switchingProject) {
                ProjectSwitcher(model: model, prefs: prefs) { project in
                    prefs.switchingProject = false
                    query = ""
                    model.select(nil)
                    prefs.reveal(project)
                }
            }
            .sheet(isPresented: $showingResources) {
                VStack(alignment: .trailing, spacing: 0) {
                    ToolResourceDetails(readout: model.toolResources.currentReadout)
                    Button("关闭") { showingResources = false }.keyboardShortcut(.cancelAction).padding(12)
                }
            }
            .onChange(of: prefs.organization.groups(in: model.projects)) { old, groups in
                guard query.hasPrefix("group:"), let previous = old.first(where: { "group:" + $0.name == query }),
                      !groups.contains(where: { $0.id == previous.id }) else { return }
                query = ""
            }
            .onChange(of: prefs.organization.revealGeneration) { _, _ in query = "" }
    }

    private var options: some View {
        Menu {
            if !model.hasInspectorSelection {
                Button("详情视图") { app?.toggleInspector() }
            }
            Button("新建项目组…") { creatingGroup = true }
            Button("DevPanel 自身资源…") { showingResources = true }
            Divider()
            Button("停止所有服务并退出管理服务…") { app?.requestShutdown() }
                .disabled(!model.isConnected || app?.shutdownBusy == true)
            Divider()
            Button("关于 DevPanel") { NSApplication.shared.orderFrontStandardAboutPanel(nil) }
        } label: {
            Label("更多", systemImage: "ellipsis.circle")
        }.help("更多").menuIndicator(.hidden)
    }
}

/// Quiet running count while connected; connection problems replace it entirely.
struct ConnectionStatusLabel: View {
    let model: AppModel

    var body: some View {
        TimeCell(model: model, rules: model.connection.retryAt.map { [.countdown(until: $0)] } ?? [], freezesWhenStale: false) { now in
            let connection = model.connection
            let text = connection.summary(
                running: model.runningServiceCount,
                projectCount: model.projects.count, now: now)
            let color = Theme.color(for: connection.tone)
            HStack(spacing: 6) {
                if connection.status != .connected {
                    Image(systemName: connection.status == .connecting ? "arrow.triangle.2.circlepath" : "exclamationmark.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(color)
                        .accessibilityHidden(true)
                }
                Text(text)
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(connection.status == .connected ? Theme.text2 : color)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .help(connection.status == .connected
                  ? "已连接管理服务 · 共 \(model.serviceCount) 个服务"
                  : "服务运行状态未知；连接恢复后更新")
        }
    }
}

/// ui-design v2 §7: "与管理服务的连接中断，下面是 hh:mm:ss 的状态，可能已过期；操作暂时不可用".
struct StaleBanner: View {
    let connection: ConnectionState

    var body: some View {
        HStack(spacing: 8) {
            Text("⚠ 与管理服务的连接中断")
                .fontWeight(.semibold)
                .foregroundStyle(Theme.amber)
            Text(StaleCopy.banner(syncedAt: connection.syncedAt))
                .foregroundStyle(Theme.text)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(Theme.amberSoft)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.amber.opacity(0.35)).frame(height: 1) }
    }
}
