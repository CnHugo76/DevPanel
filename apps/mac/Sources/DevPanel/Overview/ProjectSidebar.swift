import DevPanelKit
import SwiftUI

/// State and groups are filters. Pinned and recent items reveal a project in its normal position.
struct ProjectSidebar: View {
    let model: AppModel
    let prefs: ViewPreferences
    @Binding var query: String

    private enum Destination: Hashable {
        case state(OverviewStateFilter), group(String), project(ProjectID)
    }

    private var selection: Binding<Destination?> {
        Binding {
            if query.hasPrefix("group:") { return .group(String(query.dropFirst(6))) }
            return .state(prefs.overviewFilter)
        } set: { value in
            switch value {
            case .state(let state):
                if query.hasPrefix("group:") { query = "" }
                prefs.overviewFilter = state
            case .group(let name):
                prefs.overviewFilter = .all
                query = "group:" + name
            case .project(let id):
                if let project = model.project(id) {
                    query = ""
                    prefs.reveal(project)
                }
            case nil: break
            }
        }
    }

    var body: some View {
        let pinned = prefs.library.pinned.compactMap(model.project)
        let recent = prefs.library.recent.filter { !prefs.library.pinned.contains($0) }
            .compactMap(model.project).prefix(5)
        let groups = prefs.organization.groups(in: model.projects)
        let issues = model.projects.filter { project in
            project.services.contains { service in
                guard let problem = OverviewProblem(projectID: project.id, service: service) else { return false }
                return !prefs.isAcknowledged(problem)
            }
        }
        List(selection: selection) {
            category("全部项目", icon: "square.grid.2x2", destination: .state(.all), count: model.projects.count)
            category("运行中", icon: "play.circle", destination: .state(.running),
                     count: model.projects.filter { ProjectControls($0).hasActive }.count)
            category("未运行", icon: "stop.circle", destination: .state(.stopped))
            category("需要处理", icon: "exclamationmark.triangle", destination: .state(.attention),
                     count: issues.count)

            if !pinned.isEmpty {
                Section(header: Text("已固定").foregroundStyle(Theme.text2)) {
                    ForEach(pinned, id: \.id) { project in shortcut(project, icon: "pin") }
                }
            }
            if !groups.isEmpty {
                Section(header: Text("项目组").foregroundStyle(Theme.text2)) {
                    ForEach(groups) { group in
                        category(group.name, icon: "folder", destination: .group(group.name))
                    }
                }
            }
            if !recent.isEmpty {
                Section(header: Text("最近使用").foregroundStyle(Theme.text2)) {
                    ForEach(recent, id: \.id) { project in shortcut(project, icon: "clock") }
                }
            }
        }
        .listStyle(.sidebar)
        .lineLimit(1)
    }

    private func category(_ name: String, icon: String, destination: Destination, count: Int = 0) -> some View {
        let selected = selection.wrappedValue == destination
        let foreground = selected ? Color(nsColor: .alternateSelectedControlTextColor) : Theme.text
        return Label {
            Text(name).foregroundStyle(foreground)
        } icon: {
            Image(systemName: icon).foregroundStyle(selected ? foreground : Theme.accent)
        }
        .badge(count > 0 ? Text(String(count)).foregroundColor(selected ? foreground : Theme.text2) : nil)
        .tag(destination)
    }

    private func shortcut(_ project: ProjectView, icon: String) -> some View {
        let identity = project.distinguishingName(in: model.projects)
        return Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).foregroundStyle(Theme.text)
                if let identity { Text(identity).font(.caption).foregroundStyle(Theme.text2) }
            }.truncationMode(.middle)
        } icon: { Image(systemName: icon).foregroundStyle(Theme.accent) }
            .tag(Destination.project(project.id))
            .help(project.root)
            .contextMenu {
                Button(prefs.library.pinned.contains(project.id) ? "取消固定" : "固定到顶部") {
                    prefs.library.togglePin(project.id)
                }
            }
    }
}
