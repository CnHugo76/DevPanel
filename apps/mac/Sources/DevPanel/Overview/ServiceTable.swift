import AppKit
import DevPanelKit
import SwiftUI

/// Service table of one project card: fixed column widths shared by every card, so columns line
/// up across cards (not SwiftUI `Table`).
struct ServiceTable: View {
    let model: AppModel
    let project: ProjectView
    let services: [ServiceView]
    let params: [ParamConfig]
    let layout: ColumnLayout
    let forceStop: (ForceStopTarget) -> Void

    var body: some View {
        VStack(spacing: 0) {
            headerRow
            ForEach(Array(services.enumerated()), id: \.element.id) { index, service in
                if index > 0 { Rectangle().fill(Theme.line).frame(height: 1) }
                ServiceRow(
                    model: model, project: project, service: service, params: params, layout: layout,
                    forceStop: forceStop)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            ForEach(layout.columns, id: \.self) { column in
                Text(column.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(width: CGFloat(layout.width(column) ?? 0), alignment: column.trailing ? .trailing : .leading)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card2)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

struct ServiceRow: View {
    let model: AppModel
    let project: ProjectView
    let service: ServiceView
    let params: [ParamConfig]
    let layout: ColumnLayout
    let forceStop: (ForceStopTarget) -> Void

    var simple = false

    @Environment(\.isStale) private var stale
    @Environment(\.hoverEnabled) private var hoverEnabled
    @Environment(ServiceLinkPreferences.self) private var links
    @Environment(ProjectOrganization.self) private var organization
    @Environment(ProjectLibrary.self) private var library
    @State private var filesPresented = false
    @State private var savingScope = false
    @State private var hover = false
    @State private var editingLink = false
    @State private var editingPort: Int?

    private var ref: ServiceRef { ServiceRef(project.id, service.id) }
    private var selected: Bool { model.selection == ref }
    private var narrowStatus: Bool { (layout.width(.status) ?? 112) < 112 }

    var body: some View {
        Group {
            if simple {
                compactRow
            } else {
                detailedRow
            }
        }
        .background(selected ? Theme.sel : hover ? Theme.graySoft : .clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 && hoverEnabled }
        .onTapGesture { model.openLogs(ref) }
        .sheet(isPresented: $filesPresented) {
            ConfigurationPreview(model: model, project: project, service: service, library: library)
        }
        .contextMenu {
            serviceOrderMenu
            Button("编辑快捷打开地址…") { editingPort = nil; editingLink = true }
            Button(service.locked == true ? "解锁" : "锁定") { Task { await model.setServiceLocked(ref, locked: service.locked != true) } }.disabled(stale)
        }
        .sheet(isPresented: $editingLink) {
            ServiceLinkSheet(links: links, ref: ref, serviceName: service.name,
                             ports: editingPort.map { preferred in [preferred] + model.shortcutPorts(ref).filter { $0 != preferred } } ?? model.shortcutPorts(ref))
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .modifier(ArrangementDrop { value, after in
            guard case .service(let projectID, let serviceID) = value,
                  projectID == project.id, serviceID != service.id,
                  project.services.contains(where: { $0.id == serviceID }) else { return false }
            organization.placeService(serviceID, in: project, beside: service.id, after: after)
            return true
        })
    }

    private var compactRow: some View {
        let active = service.currentRun != nil
        // Leave enough space for the service name beside the fixed action columns.
        let inlineMetrics = layout.totalWidth >= 1100
        let button = ProjectColumns.button(layout.compact)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ServiceHandle(model: model, projectID: project.id, service: service)
                Button(service.name) { model.openLogs(ref) }
                    .buttonStyle(.plain).font(.system(size: 12.5)).lineLimit(1).help(service.name)
                if service.locked == true { Image(systemName: "lock").help("AI 操作已锁定") }
                Spacer(minLength: 0)
                if active && inlineMetrics {
                    resourceUsage(inline: true).padding(.trailing, 14)
                }

                TimeCell(model: model, rules: service.statusRefresh) { now in
                    StatusPill(label: service.status(now: now), highlighted: true)
                }.frame(width: ProjectColumns.status(layout.compact), alignment: .leading)
                if !layout.compact { Color.clear.frame(width: ProjectColumns.profile, height: 1) }
                Group {
                    if active, let ports = model.listening(for: service, in: project.id), !ports.isEmpty {
                        portsCell(PortCell.make(ports, active: true))
                    } else { Color.clear.frame(height: 1) }
                }.frame(width: ProjectColumns.web(layout.compact), alignment: .leading).clipped()
                Button { model.openLogs(ref) } label: {
                    Image(systemName: "terminal").frame(width: button, height: 28).contentShape(Rectangle())
                }.buttonStyle(.borderless).foregroundStyle(.secondary).help("打开日志").accessibilityLabel("打开日志")
                Button { filesPresented = true } label: {
                    Image(systemName: "doc.text").frame(width: button, height: 28).contentShape(Rectangle())
                }.buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("查看配置文件").accessibilityLabel("查看 " + service.name + " 配置文件")
                actionsCell
            }
            if active && !inlineMetrics {
                resourceUsage(inline: false).padding(.leading, ProjectColumns.serviceIconAndGap).padding(.bottom, 5)
            }
            if service.hold != nil { SupervisionNote(model: model, project: project, service: service) }
        }
        .font(.callout).padding(.leading, ProjectColumns.serviceIndent(layout.compact)).frame(minHeight: 39)
    }

    private func resourceUsage(inline: Bool) -> some View {
        ResourceUsageLabel(inline: inline) {
            Metrics.currentSample(service, model.serviceStats(project.id, service.id))?.sample
        }
    }

    private var detailedRow: some View {
        let sample = Metrics.currentSample(service, model.serviceStats(project.id, service.id))
        let active = service.currentRun != nil
        return HStack(spacing: 0) {
            ForEach(layout.columns, id: \.self) { column in
                cell(column, sample: sample, active: active)
                    .padding(.leading, column == .status && narrowStatus ? 4 : 10)
                    .padding(.trailing, column == .actions || (column == .status && narrowStatus) ? 4 : 10)
                    .frame(width: CGFloat(layout.width(column) ?? 0), alignment: column.trailing ? .trailing : .leading)
                    .clipped()
            }
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    @ViewBuilder
    private func cell(_ column: OverviewColumn, sample: ServiceStats?, active: Bool) -> some View {
        switch column {
        case .service: nameCell
        case .command: commandCell
        case .status:
            VStack(alignment: .leading, spacing: 3) {
                TimeCell(model: model, rules: service.statusRefresh) { now in
                    let full = service.status(now: now)
                    let parts = full.text.components(separatedBy: " · ")
                    VStack(alignment: .leading, spacing: 2) {
                        StatusPill(label: StatusLabel(glyph: full.glyph, text: narrowStatus ? (parts.first ?? full.text) : full.text, tone: full.tone), compact: narrowStatus)
                        if narrowStatus, parts.count > 1 {
                            Text(parts.dropFirst().joined(separator: " · ")).font(.system(size: 10.5)).foregroundStyle(Theme.text3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }.help(full.text)
                }
                ReadyBadge(ready: service.currentRun?.ready)
            }
        case .ports: portsCell(PortCell.make(sample?.listening, active: active))
        case .uptime:
            TimeCell(model: model, rules: service.uptimeRefresh) { now in MetricCell(metric: Metrics.uptime(service, now: now)) }
        case .cpu: MetricCell(metric: Metrics.cpu(sample?.sample, active: active))
        case .memory: MetricCell(metric: Metrics.memory(sample?.sample, active: active))
        case .actions: actionsCell
        }
    }

    private var nameCell: some View {
        let paramChanged = model.hasPendingParams(project.id, service.id)
        return HStack(spacing: 9) {
            ServiceHandle(model: model, projectID: project.id, service: service)
            ServiceIdentityMark(color: Theme.process(ProcessPalette.index(of: service.id, in: project)))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                if service.followProject == false {
                    Text("辅助").font(.caption).foregroundStyle(Theme.text2)
                }
                if service.locked == true { Image(systemName: "lock.fill").help("已锁定：AI 不能操作此服务") }
                Text(service.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                }
                HStack(spacing: 10) {
                    ForEach(model.serviceTabs(ref).filter { $0 == .git || $0 == .maven }) { tab in
                        Button(tab.title) { model.selectServiceTab(tab, for: ref) }
                            .buttonStyle(.plain).foregroundStyle(Theme.accent2)
                            .help("打开 " + service.name + " 的 " + tab.title)
                    }
                }.font(.system(size: 11))
                SupervisionNote(model: model, project: project, service: service)
                TimeCell(model: model, rules: service.uptimeRefresh) { now in Text(service.actorNote(now: now)).font(.system(size: 10)).foregroundStyle(Theme.text3).lineLimit(1) }
                TimeCell(model: model, rules: service.noteRefresh) { now in
                    if let note = service.note(paramChanged: paramChanged, now: now) {
                        Text(note.text)
                            .font(.system(size: 11))
                            .foregroundStyle(noteColor(note.tone))
                            .lineLimit(1)
                            .help(note.text)
                    }
                }
            }
        }
        .help(service.name)
    }

    private func noteColor(_ tone: ServiceNote.Tone) -> Color {
        switch tone {
        case .warning: Theme.amber
        case .negative: Theme.red
        case .muted: Theme.text3
        }
    }

    @ViewBuilder private var commandCell: some View {
        if let config = model.serviceConfig(project.id, service.id) {
            let template = CommandText.join(config.command)
            Text(template)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(commandHelp(config, template: template))
        } else {
            Text("—").foregroundStyle(Theme.text3).help("配置读取中")
        }
    }

    private func commandHelp(_ config: ServiceConfig, template: String) -> String {
        guard CommandText.hasPlaceholders(config.command) else { return template }
        let preview = CommandText.join(CommandText.substitute(config.command, params: params))
        return "\(template)\n\n按当前选项值：\n\(preview)"
    }

    @ViewBuilder private func portsCell(_ cell: PortCell) -> some View {
        switch cell {
        case .ports(let chips):
            // All chips if they fit; then with "局域网" shortened to a dot; then the first ones
            // plus "+N" (every port is in the help).
            ViewThatFits(in: .horizontal) {
                chipRow(chips, count: chips.count, short: false)
                chipRow(chips, count: chips.count, short: true)
                ForEach(Array(stride(from: chips.count - 1, through: 1, by: -1)), id: \.self) { n in
                    chipRow(chips, count: n, short: true)
                }
            }
            .staleDimmed()
        default:
            Text("—")
                .foregroundStyle(Theme.text3)
                .help(cell.help ?? "")
        }
    }

    private func chipRow(_ chips: [PortChip], count: Int, short: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(chips.prefix(count)) { chip in
                PortChipView(chip: chip, targetURL: links.url(for: ref, port: chip.port),
                             editLink: { editingPort = chip.port; editingLink = true }, shortLAN: short)
            }
            if count < chips.count {
                Text("+\(chips.count - count)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text3)
                    .help(chips.map { String($0.port) }.joined(separator: "、"))
            }
        }
        .fixedSize()
    }

    private var actionsCell: some View {
        let actions = stale ? .none : service.availableActions
        let reason = stale ? Copy.staleReason : nil
        let ids = [service.id]
        let button = simple ? ProjectColumns.button(layout.compact) : 26
        return HStack(spacing: simple ? 6 : 2) {
            if service.availableActions.forceStop {
                ForceStopButton(enabled: !stale) {
                    forceStop(ForceStopTarget(projectId: project.id, serviceIds: ids))
                }
                .frame(width: simple ? button * 3 + 12 : nil)
            } else {
                if simple || service.state.isStartable {
                    IconButton(symbol: "play.fill", role: .play, size: button, help: reason ?? "启动",
                        enabled: actions.start, pending: model.isPending(request(.start))) { run(.start) }
                } else {
                    stopButton(size: button)
                }
                IconButton(symbol: "arrow.clockwise", size: button, help: reason ?? "重启",
                    enabled: actions.restart, pending: model.isPending(request(.restart))) { run(.restart) }
                if simple { stopButton(size: button) }
            }
            MoreMenu(size: simple ? 28 : service.availableActions.forceStop ? 22 : 26) {
                serviceOrderMenu
                Button("显示详情") { model.select(ref) }
                Button("打开日志") { model.openLogs(ref) }
                Button("编辑快捷打开地址…") { editingPort = nil; editingLink = true }
                Button(service.locked == true ? "解锁" : "锁定") { Task { await model.setServiceLocked(ref, locked: service.locked != true) } }.disabled(stale)
                Button("复制服务 ID") { copy(service.id) }
            }
        }
    }

    private func stopButton(size: CGFloat) -> some View {
        IconButton(symbol: "stop.fill", role: .stop, size: size,
            help: stale ? Copy.staleReason : "停止", enabled: !stale && service.availableActions.stop,
            pending: model.isPending(request(.stop))) { run(.stop) }
    }

    private func setFollowing(_ enabled: Bool) {
        var ids = Set(ProjectControls(project).main.map(\.id))
        if enabled { ids.insert(service.id) } else { ids.remove(service.id) }
        savingScope = true
        Task {
            defer { savingScope = false }
            do { try await model.setProjectScope(project, following: ids) }
            catch { model.projectInspector.error = error.localizedDescription }
        }
    }

    private var serviceOrderMenu: some View {
        Group {
            Toggle("跟随项目启停", isOn: Binding(
                get: { service.followProject != false },
                set: { enabled in setFollowing(enabled) }
            ))
                .disabled(stale || savingScope || !model.supportsProjectScope)
            Button("查看配置文件…") { filesPresented = true }
            Divider()
            Button("上移服务") { organization.shiftService(service.id, in: project, down: false) }
            Button("下移服务") { organization.shiftService(service.id, in: project, down: true) }
            Divider()
        }
    }

    private func request(_ action: ActionKind) -> ActionRequest {
        ActionRequest(projectId: project.id, serviceIds: [service.id], action: action)
    }

    private func run(_ action: ActionKind) {
        let r = request(action)
        Task { await model.runAction(r) }
    }
}
