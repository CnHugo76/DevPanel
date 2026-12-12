import Testing
@testable import DevPanelKit

@Suite("Service icons")
struct ServiceIconTests {
    @Test func mixedRolesUseTheServiceRatherThanItsDestination() {
        let examples: [(String, String, ServiceIconKind)] = [
            ("api-worker", "Java API 与 Worker (18083)", .backend),
            ("app", "React / Vite 前端", .frontend),
            ("app", "Agent 运行时", .aiRuntime),
            ("ai-runtime", "Inference", .aiRuntime),
            ("tunnel", "公司模型 Batch SSH 隧道 (4200)", .tunnel),
            ("redis-ssh", "Redis", .tunnel),
            ("web-api", "订单后端", .backend),
            ("jobs", "定时任务", .worker),
            ("data", "PostgreSQL", .database),
            ("local", "Redis 缓存", .cache),
            ("queue", "消息队列", .queue),
        ]
        for (id, name, expected) in examples {
            let service = ServiceView(id: id, name: name, state: .running)
            #expect(service.iconKind() == expected, "\(name) (\(id))")
        }
    }

    @Test func commandHintsAreLimitedToRecognizedTools() {
        let service = ServiceView(id: "build", name: "自定义脚本", state: .idle)
        #expect(service.iconKind(command: ["/bin/ssh", "-N"]) == .tunnel)
        #expect(service.iconKind(command: ["pnpm", "exec", "vite"]) == .frontend)
        #expect(service.iconKind(command: ["./mvnw", "spring-boot:run"]) == .backend)
        #expect(service.iconKind(command: ["ollama", "serve"]) == .aiRuntime)
        #expect(service.iconKind(command: ["pnpm", "dev"]) == .terminal)
        #expect(service.iconKind(command: ["node", "task.js", "--target", "vite"]) == .terminal)
        #expect(service.iconKind(command: ["sh", "-c", "ssh demo"]) == .terminal)
    }

    @Test func scopeAndStateAreIndependentOfTheIcon() {
        var web = ServiceView(id: "frontend", name: "控制台", state: .stopped)
        web.followProject = false
        #expect(web.iconKind() == .frontend)
        var tunnel = ServiceView(id: "api", name: "API", state: .running)
        tunnel.followProject = true
        #expect(tunnel.iconKind(command: ["/usr/bin/ssh", "-N"]) == .tunnel)
        #expect(tunnel.followProject == true)
    }
}
