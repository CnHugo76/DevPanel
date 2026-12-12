import Foundation
import Testing
@testable import DevPanelKit

@Suite("Compact project overview")
struct CompactOverviewTests {
    @Test @MainActor func attentionKeepsVisibleFailuresOnceAndPreservesGroupOrder() throws {
        let org = ProjectOrganization(defaults: nil)
        let stopped = ServiceView(id: "web", name: "Web", state: .stopped)
        let failed = ServiceView(id: "api", name: "API", state: .failed)
        func project(_ id: String, _ services: [ServiceView]) -> ProjectView {
            ProjectView(id: id, name: id, root: "/tmp/" + id, revision: 1, aggregate: .stopped,
                        runningCount: 0, serviceCount: services.count, services: services)
        }
        let projects = [project("one", [stopped]), project("two", [stopped, failed]), project("three", [stopped])]
        let group = try #require(org.createGroup("Work", projects: projects))
        for p in projects { org.moveProject(p.id, to: group, projects: projects) }
        org.toggleCollapsed(group)
        let list = CompactProjectList(sections: org.sections(projects), filter: .all)
        #expect(list.attention.map(\.id) == ["two"])
        #expect(list.sections.flatMap(\.projects).map(\.id) == ["one", "two", "three"])
        #expect(list.otherCount == 3)
        #expect(CompactProjectList(sections: org.sections(projects), filter: .running).attention.count == 1)
        let search = CompactProjectList(sections: org.sections(projects, query: "web"), filter: .all)
        #expect(search.attention.isEmpty && search.otherCount == 3)
        #expect(org.isCollapsed(group))
    }

    @Test @MainActor func acknowledgingOneFailureReturnsTheProjectAfterItsLastIssue() throws {
        let suite = "compact-overview-tests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = ViewPreferences(defaults: defaults)
        var run = try Fixture.decode(RunDetail.self, "recorded/run-detail-failed.json").summary
        run.state = .failed
        let failed = ServiceView(id: run.serviceId, name: "API", state: .failed, lastRun: run)
        let rejected = ServiceView(id: "worker", name: "Worker", state: .failed, stateSince: "2026-11-23T01:00:00Z")
        var project = ProjectView(id: run.projectId, name: "One", root: "/tmp/one", revision: 1,
                                  aggregate: .failed, runningCount: 0, serviceCount: 2, services: [failed, rejected])
        func list(_ preferences: ViewPreferences) -> CompactProjectList {
            CompactProjectList(sections: preferences.organization.sections([project]), filter: .all,
                               isAcknowledged: preferences.isAcknowledged)
        }
        let first = try #require(list(prefs).attention.first?.problems.first)
        prefs.acknowledge(first)
        let remaining = try #require(list(prefs).attention.first)
        #expect(remaining.problems.map(\.ref.serviceId) == ["worker"])
        prefs.acknowledge(try #require(remaining.problems.first))
        #expect(list(ViewPreferences(defaults: defaults)).attention.isEmpty)
        #expect(list(prefs).sections.flatMap(\.projects).first?.services.first?.state == .failed)
        project.services[0].lastRun?.id = "next-run"
        #expect(list(prefs).attention.first?.problems.map(\.ref.serviceId) == [run.serviceId])
        project.services[0].state = .running
        project.services[1].stateSince = "2026-11-23T01:01:00Z"
        #expect(list(prefs).attention.first?.problems.map(\.ref.serviceId) == ["worker"])
        project.services[1].state = .unknown
        let activeProblem = try #require(list(prefs).attention.first?.problems.first)
        #expect(!activeProblem.canAcknowledge)
        prefs.acknowledge(activeProblem)
        #expect(list(prefs).attention.count == 1)
    }

    @Test func successfulLaunchBannerOnlyDescribesTheSameLiveRun() throws {
        var op = try Fixture.decode(Operation.self, "recorded/operation-finished.json")
        var run = try Fixture.decode(RunDetail.self, "recorded/run-detail.json").summary
        run.id = try #require(op.results.first?.runId)
        let service = ServiceView(id: op.serviceIds[0], name: "API", state: .running, currentRun: run)
        var project = ProjectView(id: op.projectId, name: "One", root: "/tmp/one", revision: 1,
                                  aggregate: .running, runningCount: 1, serviceCount: 1, services: [service])
        #expect(op.overviewSummary(in: project)?.title == "已启动")
        project.services[0].currentRun?.id = "later-run"
        #expect(op.overviewSummary(in: project) == nil)
        project.services[0].currentRun = nil
        project.services[0].state = .failed
        #expect(op.overviewSummary(in: project) == nil)
        op.state = .failed
        #expect(op.overviewSummary(in: project)?.title == "启动失败")
    }

    @Test @MainActor func evidenceAndBrowserAddressesMustBelongToTheCurrentRun() throws {
        var run = try Fixture.decode(RunDetail.self, "recorded/run-detail.json").summary
        run.state = .running
        var service = ServiceView(id: run.serviceId, name: "前端", state: .running, currentRun: run)
        let socket = ListeningPort(port: 4100, address: "127.0.0.1", family: .ipv4, scope: .loopback, pid: 2)
        var sample = ServiceStats(runId: run.id, status: .ok, listening: [socket, socket])
        let store = ServiceStatsStore()
        store.update(sample)
        #expect(service.overviewURLs(customURL: nil, listening: store.listening(for: run.id), command: []).map(\.port) == [4100])
        sample.runId = "previous-run"
        store.update(sample)
        #expect(service.overviewURLs(customURL: nil, listening: store.listening(for: run.id), command: []).isEmpty)
        let custom = try #require(URL(string: "https://localhost:4400/app"))
        #expect(service.overviewURLs(customURL: custom, listening: nil, command: []) == [custom])
        service.state = .failed
        service.currentRun = nil
        service.lastRun = run
        #expect(service.overviewURLs(customURL: custom, listening: sample.listening, command: []).isEmpty)
        #expect(OverviewProblem(projectID: run.projectId, service: service)?.runID == nil)
        service.lastRun?.state = .failed
        let problem = try #require(OverviewProblem(projectID: run.projectId, service: service))
        var digest = LogDigest(runId: run.id, scannedLines: 1, errorBlocks: 1, blocks: [
            .init(kind: .error, firstSeq: 4, lastSeq: 4, occurrences: 1, lastOccurrenceSeq: 4,
                  lines: [.init(seq: 4, stream: .err, text: "Port 4100 was already in use.")])
        ], omitted: .init(errorBlocks: 0, bytes: 0), truncated: false, runEnded: true)
        #expect(problem.evidence(in: digest) == "日志提示 4100 端口已被占用")
        digest.blocks[0].lines[0].text = "Failed to bind port 4100"
        #expect(problem.evidence(in: digest) == "日志提示无法绑定 4100 端口")
        digest.runId = "previous-run"
        #expect(problem.evidence(in: digest) == nil)
    }
}
