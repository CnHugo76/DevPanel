import Foundation

public enum OverviewStateFilter: String, CaseIterable, Sendable {
    case all = "全部", running = "运行中", stopped = "未运行", attention = "需要处理"
}

public struct CompactProjectList {
    public struct AttentionProject: Identifiable {
        public let item: FilteredProject
        public let problems: [OverviewProblem]
        public var id: ProjectID { item.id }
    }

    public var attention: [AttentionProject] = []
    public var pinned: [FilteredProject] = []
    public var sections: [ProjectSection] = []
    public var otherCount = 0
    public private(set) var problems: [ProjectID: [OverviewProblem]] = [:]

    public init(sections: [ProjectSection], filter: OverviewStateFilter,
                pinnedIDs: [ProjectID] = [],
                isAcknowledged: (OverviewProblem) -> Bool = { _ in false }) {
        var favorites: [ProjectID: FilteredProject] = [:]
        for var section in sections {
            section.projects = section.projects.filter { item in
                let issues = item.services.compactMap { OverviewProblem(projectID: item.id, service: $0) }
                    .filter { !isAcknowledged($0) }
                if !issues.isEmpty {
                    attention.append(AttentionProject(item: item, problems: issues))
                    problems[item.id] = issues
                }
                let scope = ProjectControls(item.project)
                switch filter {
                case .running where !scope.hasActive: return false
                case .stopped where scope.main.isEmpty || !scope.main.allSatisfy({ $0.state.isStartable }): return false
                case .attention where issues.isEmpty: return false
                default: break
                }
                if pinnedIDs.contains(item.id) {
                    favorites[item.id] = item
                    return false
                }
                return true
            }
            otherCount += section.projects.count
            if !section.projects.isEmpty || (section.group != nil && filter == .all && section.members.isEmpty) {
                self.sections.append(section)
            }
        }
        pinned = pinnedIDs.compactMap { favorites[$0] }
    }
}
