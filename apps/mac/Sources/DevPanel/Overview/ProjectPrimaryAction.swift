import DevPanelKit
import SwiftUI

struct ProjectControlsBar: View {
    let model: AppModel
    let prefs: ViewPreferences
    let scope: ProjectControls
    var compact = false
    @Environment(\.isStale) private var stale

    var body: some View {
        HStack(spacing: 6) {
            control(.start, title: scope.startTitle, symbol: "play.fill", tint: Theme.accent)
            control(.restart, title: "重启", symbol: "arrow.clockwise", tint: Theme.text)
            control(.stop, title: "停止", symbol: "stop.fill", tint: Theme.red)
        }
        .fixedSize()
        .background(Theme.graySoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func control(_ action: ActionKind, title: String, symbol: String, tint: Color) -> some View {
        let request = scope.request(action)
        let ids = scope.targetIDs(action)
        let busy = action != .stop && ids.contains { model.hasPendingAction(projectId: scope.project.id, serviceId: $0) }
        let disabled = stale || !model.isConnected || !model.supportsProjectScope || request == nil || busy || (request.map(model.isPending) ?? false)
        let names = scope.main.filter { ids.contains($0.id) }.map(\.name).joined(separator: "、")
        return Button {
            guard let request else { return }
            prefs.library.visit(scope.project.id)
            Task { await model.runAction(request) }
        } label: {
            Group {
                if action == .start && title != "启动" {
                    Text(title).font(.callout).lineLimit(1)
                } else {
                    Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                }
            }
            .frame(width: ProjectColumns.button(compact), height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(disabled ? Theme.text3 : tint)
        .disabled(disabled)
        .help(stale ? Copy.staleReason : !model.supportsProjectScope ? "请升级管理服务后使用项目启停，仍可单独控制服务" : title + (names.isEmpty ? "" : " · " + names))
        .accessibilityLabel(scope.project.name + " · " + title + " " + names)
        .accessibilityIdentifier("project-" + action.rawValue + "-" + scope.project.id)
    }
}

struct ProjectWebLinks: View {
    let model: AppModel
    let scope: ProjectControls
    let links: ServiceLinkPreferences
    @Environment(\.openURL) private var openURL
    @Environment(\.isStale) private var stale

    private struct Destination: Identifiable {
        let name: String
        let url: URL
        var id: URL { url }
        var title: String {
            if let port = url.port, ["localhost", "127.0.0.1", "::1"].contains(url.host ?? "") {
                return String(port)
            }
            return url.host ?? name
        }
    }

    private var destinations: [Destination] {
        var seen: Set<URL> = []
        return scope.main.flatMap { service in
            let ref = ServiceRef(scope.project.id, service.id)
            let urls = service.overviewURLs(customURL: links.customURL(for: ref),
                listening: model.listening(for: service, in: scope.project.id),
                command: model.serviceConfig(scope.project.id, service.id)?.command ?? [])
            return urls.filter { seen.insert($0).inserted }.map { Destination(name: service.name, url: $0) }
        }
    }

    var body: some View {
        let choices = destinations
        Group {
            if choices.count == 1, let first = choices.first {
                Button { openURL(first.url) } label: {
                    HStack(spacing: 3) {
                        Text(first.title).fontWeight(.semibold).monospacedDigit().lineLimit(1).truncationMode(.middle)
                        Image(systemName: "arrow.up.right").font(.caption2)
                    }
                }.buttonStyle(.plain).foregroundStyle(Theme.accent2).help(first.url.absoluteString)
            } else if choices.count > 1 {
                Menu("选择地址 (\(choices.count))") {
                    ForEach(choices) { item in
                        Button(item.name + " · " + item.url.absoluteString) { openURL(item.url) }
                    }
                }.menuStyle(.borderlessButton)
            } else { Color.clear.frame(height: 1) }
        }
        .font(.system(size: 12)).disabled(stale)
    }
}
