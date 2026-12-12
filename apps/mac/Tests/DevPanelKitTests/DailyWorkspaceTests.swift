import Foundation
import Testing
@testable import DevPanelKit

func projectScopeDaemonInfo() throws -> Data {
    var info = try Fixture.decode(DaemonInfo.self, "recorded/daemon-info.json")
    info.capabilities = ["project-scope-v1"]
    return try ContractCoding.encoder().encode(info)
}

@Suite("Daily workspace")
struct DailyWorkspaceTests {
    private func project(_ id: String = "atlas", root: String = "/testing/a/atlas") -> ProjectView {
        var ssh = ServiceView(id: "ssh", name: "Tunnel", state: .running)
        ssh.followProject = false
        let services = [ServiceView(id: "web", name: "Web", state: .running),
                        ServiceView(id: "api", name: "Server", state: .stopped), ssh]
        return ProjectView(id: id, name: "Atlas", root: root, revision: 1,
                           aggregate: .partial, runningCount: 2, serviceCount: 3, services: services)
    }

    @Test func rejectsImplicitControlAndConfigurationOnAnOlderDaemon() async throws {
        let info = try Fixture.data("recorded/daemon-info.json")
        let transport = FakeTransport { _ in (200, info) }
        let client = testClient(transport)
        let cfg = ProjectConfig(name: "P", root: "/tmp/demo", services: [
            ServiceConfig(id: "ssh", name: "Tunnel", cwd: ".", command: ["ssh"], followProject: false)
        ])
        do { _ = try await client.register(cfg); Issue.record("saved to an unsupported daemon") }
        catch { #expect(error.localizedDescription.contains("不支持项目启停范围")) }
        do { _ = try await client.createOperation(ActionRequest(projectId: "p", action: .restart)); Issue.record("accepted unsafe operation") }
        catch { #expect(error.localizedDescription.contains("不支持项目启停范围")) }
        #expect(transport.requests.current.map { $0.httpMethod } == ["GET", "GET"])
    }

    @Test func projectActionsUseTheFullScopeAndNeverSubmitEmptyTargets() throws {
        var p = project()
        let matches = OverviewFilter.apply([p], query: ":8900", ports: { _, service in service.id == "ssh" ? [8900] : [] })
        let item = try #require(matches.first)
        #expect(item.services.map(\.id) == ["ssh"])
        let scope = ProjectControls(item.project)
        for action in [ActionKind.start, .restart, .stop] {
            let request = try #require(scope.request(action))
            #expect(request.serviceIds == nil, "Project buttons must not bypass the current daemon scope")
        }
        #expect(scope.targetIDs(.restart) == ["web"])
        #expect(scope.targetIDs(.start) == ["api"])
        #expect(scope.startTitle == "补齐")
        #expect(scope.targetIDs(.stop) == ["web"])
        #expect(scope.request(.stop, includeIndependent: true)?.serviceIds == ["web", "ssh"])
        #expect(scope.status == "部分运行 1/2")
        p.services[0].state = .stopped
        #expect(ProjectControls(p).status == "已停止")
        #expect(ProjectControls(p).auxiliaryActive == 1)
        #expect(ProjectControls(p).request(.restart) == nil)
        p.services[1].state = .failed
        p.services[0].state = .running
        #expect(ProjectControls(p).startTitle == "重试")
        #expect(ProjectControls(p).targetIDs(.start) == ["api"])
        p.services[0].state = .unknown
        #expect(ProjectControls(p).targetIDs(.start) == ["api"])
        #expect(ProjectControls(p).request(.restart) == nil)
        p.services[1].pendingOperationId = "op_pending"
        #expect(ProjectControls(p).targetIDs(.stop) == ["web", "api"])
        for i in p.services.indices { p.services[i].followProject = false }
        for action in ActionKind.known { #expect(ProjectControls(p).request(action) == nil) }
    }

    @Test @MainActor func pinsAliasesHistoryAndPresentationDoNotAlterMembership() throws {
        let suite = "devpanel-tests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = ViewPreferences(defaults: defaults)
        let projects = [project(), project("other", root: "/testing/b/atlas")]
        let ref = ServiceRef("other", "api")
        prefs.library.togglePin("other")
        prefs.library.toggleFile("src/main/resources/application.yml", for: ref)
        prefs.library.rememberFile("config/custom.toml", for: ref)
        prefs.library.setAlias("蓝鲸", for: "other")
        prefs.library.visit("atlas")
        let saved = ViewPreferences(defaults: defaults)
        let sections = saved.organization.sections(projects)
        let list = CompactProjectList(sections: sections, filter: .all, pinnedIDs: saved.library.pinned)
        #expect(list.pinned.map(\.id) == ["other"])
        #expect(list.sections.flatMap(\.projects).map(\.id) == ["atlas"])
        #expect(saved.library.lastFile(ref) == "config/custom.toml")
        #expect(saved.library.files(ref) == ["src/main/resources/application.yml"])
        #expect(saved.library.ranked(sections.flatMap(\.projects), query: "").first?.id == "atlas")
        #expect(saved.organization.sections(projects, query: "蓝鲸", aliases: saved.library.aliases)
            .flatMap(\.projects).map(\.id) == ["other"])
        #expect(projects[0].distinguishingName(in: projects) == "a/")
        saved.overviewFilter = .attention
        saved.reveal(projects[1])
        #expect(saved.overviewFilter == .all && !saved.isCollapsed("other"))
        #expect(saved.locateProject == "other" && saved.library.recent.first == "other")
    }

    @Test @MainActor func serviceScopeSavesOneRevisionWithoutRunningAnything() async throws {
        let daemon = FakeDaemon(), stream = try daemon.connectedStream()
        daemon.enqueue(.stream(stream))
        var registered = try Fixture.decode(Project.self, "recorded/project-order-service.json")
        registered.id = "atlas"
        registered.revision = 1
        registered.config.services = ["web", "api", "ssh"].map {
            ServiceConfig(id: $0, name: $0, cwd: ".", command: ["node", "fixture"])
        }
        var updated = registered
        updated.revision = 2
        updated.config.services[2].followProject = false
        let response = try ContractCoding.encoder().encode(updated)
        daemon.transport.setHandler { request in
            if request.url?.path == "/api/v1/daemon" { return (200, try projectScopeDaemonInfo()) }
            if request.httpMethod == "PUT" { return (200, response) }
            return (404, Data())
        }
        let model = AppModel(environment: .init(discover: { testDiscovery }, makeClient: {
            DaemonClient(discovery: $0, transport: daemon.transport)
        }))
        model.start()
        defer { model.stop(); stream.finish() }
        await eventually { model.isConnected }
        var view = project()
        view.services[2].followProject = nil
        model.apply(.projectUpsert(view))
        model.storeConfig(registered)
        try await model.setProjectScope(view, following: ["web", "api"])
        #expect(model.serviceConfig(view.id, "ssh")?.followProject == false)
        do { try await model.setProjectScope(view, following: []); Issue.record("stale edit accepted") }
        catch { #expect(error.localizedDescription.contains("配置已更新")) }
        let writes = daemon.transport.requests.current.filter { $0.httpMethod != "GET" }
        #expect(writes.map(\.httpMethod) == ["PUT"])
        let body = try ContractCoding.decoder().decode(UpdateRequest.self, from: #require(writes.first?.httpBody))
        #expect(body.ifRevision == 1)
        #expect(body.config.services.map(\.followProject) == [nil, nil, false])
        #expect(body.config.params == registered.config.params?.map(\.forRequest))
    }

    @Test func configRoundTripPreservesChoiceAndDoesNotFabricateMissingFields() throws {
        let config = ProjectConfig(name: "Fixture", root: "/tmp/demo", services: [
            ServiceConfig(id: "web", name: "Web", cwd: ".", command: ["node"]),
            ServiceConfig(id: "ssh", name: "Tunnel", cwd: ".", command: ["ssh"], followProject: false)
        ])
        let draft = ProjectDraft(config: config)
        let built = draft.build().config
        #expect(built.services.map(\.followProject) == [nil, false])
        let decoded = try JSONDecoder().decode(ProjectConfig.self, from: JSONEncoder().encode(built))
        #expect(decoded.services == config.services)
    }

    @Test func profileHintsComeFromNonSecretOptionsOrTheCapturedCommand() throws {
        var run = try Fixture.decode(RunDetail.self, "recorded/run-detail-failed.json")
        run.command = ["java", "-Dspring.profiles.active=dev,db"]
        #expect(LaunchProfile.current(run) == "dev,db")
        run.command = ["mvn", "-Dspring-boot.run.profiles=local"]
        #expect(LaunchProfile.current(run) == "local")
        let next = ParamConfig(key: "backendProfile", label: "Profile", type: .string, value: .string("test"),
                               usedBy: [ParamReference(serviceId: "api", where: .command)])
        let secret = ParamConfig(key: "profile", label: "Profile", type: .string, value: .string("private"), secret: true)
        #expect(LaunchProfile.summary([secret, next], service: "api") == "test")
        #expect(LaunchProfile.summary([next], service: "web") == nil)
        #expect(LaunchProfile.summary([secret]) == nil)
    }

    @Test func frontendConfigDiscoveryAndMode() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let web = root.appendingPathComponent("web", isDirectory: true)
        try fm.createDirectory(at: web, withIntermediateDirectories: true)
        for file in ["vite.config.ts", "package.json", "tsconfig.app.json", ".env.staging", ".env.staging.local", "main.ts", "other.json"] {
            try "export default {}".write(to: web.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        let store = ConfigurationFiles(root: root.path, cwd: "web")
        let files = store.discover(pinned: [], profile: "staging")
        #expect(Set(files) == ["web/vite.config.ts", "web/package.json", "web/tsconfig.app.json", "web/.env.staging", "web/.env.staging.local"])
        #expect(files.first == "web/.env.staging.local")
        #expect(try store.preview("web/vite.config.ts") == "export default {}")
        #expect(store.fileURL("web/main.ts") == nil)
        var run = try Fixture.decode(RunDetail.self, "recorded/run-detail-failed.json")
        run.params = [:]
        for command in [["vite", "--mode", "staging"], ["pnpm", "dev", "--mode=staging"], ["npm", "run", "dev", "--", "--mode", "staging"]] {
            run.command = command
            #expect(LaunchProfile.current(run) == "staging")
        }
        for command in [["worker", "--mode", "batch"], ["vite", "--mode", "--host"], ["vite", "--mode=••••"]] {
            run.command = command
            #expect(LaunchProfile.current(run) == nil)
        }
    }

    @Test @MainActor func emptyAndFullyPinnedGroupsRemainReachable() throws {
        let org = ProjectOrganization(defaults: nil)
        let projects = [project()]
        let group = try #require(org.createGroup("Demo", projects: projects))
        #expect(org.sections(projects, query: "group:Demo").map(\.id) == [group])
        #expect(org.sections(projects, query: "missing").isEmpty)
        org.moveProject("atlas", to: group, projects: projects)
        let list = CompactProjectList(sections: org.sections(projects), filter: .all, pinnedIDs: ["atlas"])
        #expect(list.sections.map(\.id) == [group])
        #expect(list.sections.flatMap(\.projects).isEmpty)
        #expect(list.pinned.map(\.id) == ["atlas"])
    }

    @Test func discoveryIsBoundedToTheProjectAndMasksSensitiveValues() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("demo", isDirectory: true)
        let resources = root.appendingPathComponent("api/src/main/resources", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        try "server:\n  port: 8080\n  password: hidden-one\n  api-key: |\n    hidden-two\n  url: mysql://user:hidden-three@local"
            .write(to: resources.appendingPathComponent("application-dev.yml"), atomically: true, encoding: .utf8)
        try "name: demo".write(to: resources.appendingPathComponent("application.yaml"), atomically: true, encoding: .utf8)
        try "VAR=hidden-four".write(to: root.appendingPathComponent(".env.local"), atomically: true, encoding: .utf8)
        try "foo=bar".write(to: root.appendingPathComponent("other.toml"), atomically: true, encoding: .utf8)
        let outside = base.appendingPathComponent("outside.yaml")
        try Data("outside".utf8).write(to: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("application.yaml"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("config"), withDestinationURL: base)
        let store = ConfigurationFiles(root: root.path, cwd: "api")
        let files = store.discover(pinned: ["other.toml", "missing.json"], profile: "dev")
        #expect(files.first == "other.toml")
        #expect(files.dropFirst().first == "api/src/main/resources/application-dev.yml")
        #expect(files.count == 4)
        let value = try store.preview(files[1])
        #expect(value.contains("8080"))
        #expect(!value.contains("hidden"))
        let env = try store.preview(".env.local")
        #expect(env == "VAR= ••••")
        for path in ["../outside.yaml", "application.yaml", "config/outside.yaml", "/outside.yaml", "other.sh"] {
            #expect(throws: ConfigurationFiles.ReadFailure.self) { _ = try store.preview(path) }
        }
        #expect(store.relative(outside) == nil)
        try Data(repeating: 65, count: ConfigurationFiles.limit + 1).write(to: root.appendingPathComponent("large.txt"))
        try Data([0, 1]).write(to: root.appendingPathComponent("binary.ini"))
        #expect(throws: ConfigurationFiles.ReadFailure.self) { _ = try store.preview("large.txt") }
        #expect(throws: ConfigurationFiles.ReadFailure.self) { _ = try store.preview("binary.ini") }
    }

    @Test @MainActor func searchRemembersEachLogWithoutMixingRuns() {
        let inspector = InspectorState()
        let first = LogTarget(projectId: "atlas", serviceId: "web", runId: "r1")
        let second = LogTarget(projectId: "atlas", serviceId: "web", runId: "r2")
        inspector.pointLogs(at: first)
        inspector.search.setQuery("Timeout")
        inspector.pointLogs(at: second)
        #expect(inspector.search.query.isEmpty)
        inspector.search.setQuery("Order")
        inspector.pointLogs(at: nil)
        #expect(inspector.search.query.isEmpty)
        inspector.pointLogs(at: first)
        #expect(inspector.search.query == "Timeout")
        inspector.pointLogs(at: second)
        #expect(inspector.search.query == "Order")
        inspector.pointLogs(at: nil)
    }
}
