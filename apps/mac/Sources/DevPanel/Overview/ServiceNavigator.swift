import DevPanelKit
import SwiftUI

/// A narrow source list leaves the detail pane to the selected service's logs.
struct ServiceNavigator: View {
    let model: AppModel
    let prefs: ViewPreferences
    let query: String

    @State private var filteredCollapsed = Set<String>()
    @State private var expanded = Set<ProjectID>()
    @State private var collapsed = Set<ProjectID>()

    var body: some View {
        let list = CompactProjectList(sections: prefs.filteredSections(model, query: query), filter: .all,
            pinnedIDs: prefs.library.pinned)
        ScrollViewReader { proxy in
            List {
                let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if !list.pinned.isEmpty {
                    Section("已固定") {
                        ForEach(list.pinned) { item in project(item).id(item.id) }
                    }
                }
                ForEach(list.sections) { section in
                    let folded = prefs.organization.collapseBinding(section.id, filtering: searching, temporary: $filteredCollapsed)
                    if section.group != nil {
                        ProjectGroupHeader(organization: prefs.organization, section: section,
                                           projects: model.projects, collapsed: folded, compact: true)
                            .id(section.id)
                    }
                    if section.group == nil || !folded.wrappedValue {
                        ForEach(section.projects) { item in project(item).id(item.id) }
                    }
                }
                if !searching && !prefs.organization.groups(in: model.projects).isEmpty {
                    UngroupedDropArea(organization: prefs.organization, projects: model.projects)
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if list.pinned.isEmpty && list.sections.isEmpty {
                    Text(EmptyStateCopy.noMatch(query)).foregroundStyle(.secondary).padding()
                }
            }
            .onChange(of: query) { filteredCollapsed.removeAll() }
            .onChange(of: model.selectedProjectId, initial: true) { _, id in
                guard let id else { return }
                collapsed.remove(id)
                Task { @MainActor in await Task.yield(); proxy.scrollTo(id) }
            }
            .onChange(of: prefs.organization.revealGeneration) { _, _ in
                if let id = prefs.organization.revealGroup {
                    Task { @MainActor in
                        await Task.yield()
                        proxy.scrollTo(id, anchor: .top)
                    }
                }
            }
        }
    }

    private func project(_ item: FilteredProject) -> some View {
        let selected = model.selectedProjectId == item.id
        let open = !collapsed.contains(item.id) && (selected || expanded.contains(item.id) || !query.isEmpty)
        let scope = ProjectControls(item.project)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Button {
                    if open { collapsed.insert(item.id); expanded.remove(item.id) }
                    else { collapsed.remove(item.id); expanded.insert(item.id) }
                } label: {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text2).frame(width: 14, height: 26)
                }.buttonStyle(.plain).accessibilityLabel(open ? "折叠" : "展开")
                ArrangementHandle(value: .project(item.id), label: "拖动项目 \(item.project.name)", symbol: "folder.fill")
                Button {
                    if item.services.count == 1, let service = item.services.first {
                        model.openLogs(ServiceRef(item.id, service.id))
                        collapsed.remove(item.id)
                    } else if open {
                        collapsed.insert(item.id)
                        expanded.remove(item.id)
                    } else {
                        collapsed.remove(item.id)
                        expanded.insert(item.id)
                    }
                } label: {
                    HStack(spacing: 4) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.project.name).font(.body).foregroundStyle(Theme.text)
                            if let identity = item.project.distinguishingName(in: model.projects) {
                                Text(identity).font(.caption).foregroundStyle(Theme.text2)
                            }
                        }.lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        Spacer(minLength: 0)
                        Circle().fill(scope.main.contains(where: { $0.state == .failed || $0.stopTimedOut || $0.currentRun?.ready?.state == .timedOut }) ? Theme.amber :
                            scope.hasActive ? Theme.green : Theme.text3).frame(width: 6, height: 6)
                            .accessibilityLabel(scope.status)
                    }.frame(minHeight: 28).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if open || selected {
                    Button { model.selectProject(item.id) } label: {
                        Image(systemName: "wrench.and.screwdriver").foregroundStyle(Theme.text2).frame(width: 20, height: 25)
                    }.buttonStyle(.plain).help("项目工具").accessibilityLabel("项目工具 " + item.project.name)
                }
            }
                .padding(.horizontal, 1)
                .background(model.inspectorSelection == .project(item.id) ? Theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 6))
                .help(item.project.root + "\n" + item.project.id)
                .contextMenu {
                    Button("项目工具…") { model.selectProject(item.id) }
                    ProjectArrangementMenu(organization: prefs.organization, project: item.project, projects: model.projects)
                }
                .modifier(ArrangementDrop { value, after in
                    switch value {
                    case .project(let id):
                        guard id != item.id, model.projects.contains(where: { $0.id == id }) else { return false }
                        prefs.organization.placeProject(id, beside: item.id, after: after, projects: model.projects)
                        return true
                    case .group(let id):
                        guard prefs.organization.groupID(for: item.project) == nil else { return false }
                        prefs.organization.placeSection(id, beside: ProjectOrganization.projectSectionID(item.id), after: after, projects: model.projects)
                        return true
                    case .service: return false
                    }
                })
            if open {
                let auxiliary = Set(scope.auxiliary.map(\.id))
                ForEach(item.services, id: \.id) { service in
                    ServiceNavigationRow(model: model, project: item.project, service: service,
                                         independent: auxiliary.contains(service.id)).padding(.leading, 17)
                }
            }
        }
    }
}

private struct ServiceNavigationRow: View {
    let model: AppModel
    let project: ProjectView
    let service: ServiceView
    let independent: Bool
    @Environment(ProjectOrganization.self) private var organization
    private var ref: ServiceRef { ServiceRef(project.id, service.id) }

    var body: some View {
        HStack(spacing: 8) {
            ServiceHandle(model: model, projectID: project.id, service: service, selected: model.selection == ref)
            Text(service.name).lineLimit(1)
            if independent { Text("辅助").font(.caption) }
            Spacer(minLength: 0)
        }
            .font(.body).foregroundStyle(model.selection == ref ? Color(nsColor: .alternateSelectedControlTextColor) : Theme.text)
            .padding(.horizontal, 6).padding(.vertical, 6).contentShape(Rectangle())
            .background(model.selection == ref ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 6))
            .onTapGesture { model.openLogs(ref) }
            .focusable()
            .onKeyPress(.return) { model.openLogs(ref); return .handled }
            .onKeyPress(.space) { model.openLogs(ref); return .handled }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(service.name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(model.selection == ref ? .isSelected : [])
            .accessibilityAction { model.openLogs(ref) }
            .contextMenu {
                Button("上移服务") { organization.shiftService(service.id, in: project, down: false) }
                Button("下移服务") { organization.shiftService(service.id, in: project, down: true) }
            }
            .modifier(ArrangementDrop(accept: acceptDrop))
    }

    private func acceptDrop(_ value: ArrangementDrag, _ after: Bool) -> Bool {
        guard case .service(let projectID, let serviceID) = value,
              projectID == project.id, serviceID != service.id,
              project.services.contains(where: { $0.id == serviceID }) else { return false }
        organization.placeService(serviceID, in: project, beside: service.id, after: after)
        return true
    }
}
