import Foundation

/// Always derive targets from the unfiltered config order, never the visible search results.
public struct ProjectControls: Sendable {
    public let project: ProjectView
    public let main: [ServiceView]
    public let auxiliary: [ServiceView]

    public init(_ project: ProjectView) {
        self.project = project
        main = project.services.filter { $0.followProject != false }
        auxiliary = project.services.filter { $0.followProject == false }
    }

    public var running: Int { main.filter { $0.state == .running }.count }
    public var auxiliaryActive: Int { auxiliary.filter { $0.state.isActive }.count }
    public var allStopped: Bool { !main.isEmpty && main.allSatisfy { $0.state.isStartable } }
    public var hasActive: Bool { main.contains { $0.state.isActive } }

    public var status: String {
        if main.isEmpty { return "仅辅助服务" }
        if main.contains(where: { $0.stopTimedOut }) { return "停止超时" }
        if main.contains(where: { $0.state == .unknown }) { return "状态未知" }
        if main.contains(where: { $0.state == .stopping }) { return "停止中" }
        if main.contains(where: { $0.state == .starting }) { return "启动中" }
        if main.contains(where: { $0.state == .failed }) { return "异常 \(running)/\(main.count)" }
        if running == 0 { return main.allSatisfy { $0.state == .idle } ? "未启动" : "已停止" }
        if running < main.count { return "部分运行 \(running)/\(main.count)" }
        if main.contains(where: { $0.currentRun?.ready?.state == .timedOut }) { return "就绪超时" }
        let state = main.allSatisfy { $0.currentRun?.ready?.state == .ready } ? "已就绪" : "运行中"
        return main.count == 1 ? state : "\(state) \(running)/\(main.count)"
    }

    /// Preview for availability and tooltips. The server re-evaluates scope at acceptance.
    public func targetIDs(_ action: ActionKind, includeIndependent: Bool = false) -> [ServiceID] {
        let targets = (includeIndependent ? project.services : main).filter { service in
            switch action {
            case .start: service.state.isStartable
            case .stop: service.state.isStoppable || service.pendingOperationId != nil
            case .restart: service.state == .running
            case .forceStop: service.stopTimedOut && service.state == .stopping
            default: false
            }
        }
        return targets.map(\.id)
    }

    public func request(_ action: ActionKind, includeIndependent: Bool = false) -> ActionRequest? {
        let ids = targetIDs(action, includeIndependent: includeIndependent)
        guard !ids.isEmpty else { return nil }
        // Explicit targets override followProject. Only send IDs for confirmed exceptions.
        if includeIndependent || action == .forceStop {
            return ActionRequest(projectId: project.id, serviceIds: ids, action: action)
        }
        return ActionRequest(projectId: project.id, action: action)
    }

    public var startTitle: String {
        let missing = main.filter { $0.state.isStartable }
        if !missing.isEmpty && missing.allSatisfy({ $0.state == .failed }) { return "重试" }
        return hasActive && !missing.isEmpty ? "补齐" : "启动"
    }
}

extension ProjectView {
    public func distinguishingName(in projects: [ProjectView]) -> String? {
        if let instance { return instance.displayText }
        let peers = projects.filter { $0.name == name }
        guard peers.count > 1 else { return nil }
        if peers.filter({ $0.root == root }).count > 1 { return id }
        func parent(_ p: ProjectView) -> String {
            URL(fileURLWithPath: p.root).deletingLastPathComponent().lastPathComponent
        }
        let folder = parent(self)
        if !folder.isEmpty && peers.filter({ parent($0) == folder }).count == 1 { return folder + "/" }
        return Format.tildePath(root)
    }
}
