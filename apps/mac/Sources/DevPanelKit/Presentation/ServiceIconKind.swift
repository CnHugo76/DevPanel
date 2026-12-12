import Foundation

/// A visual hint only. Project scope, readiness and browser links use their own evidence.
public enum ServiceIconKind: Sendable, Equatable {
    case frontend, backend, aiRuntime, tunnel, worker, database, cache, queue, terminal
}

public extension ServiceView {
    func iconKind(command: [String] = []) -> ServiceIconKind {
        let text = (id + " " + name).lowercased()
        let words = Set(text.split { !$0.isASCII || !$0.isLetter && !$0.isNumber }.map(String.init))
        func has(_ candidates: String...) -> Bool { !words.isDisjoint(with: candidates) }
        let executable = command.first.map { ($0 as NSString).lastPathComponent.lowercased() } ?? ""

        // A tunnel often includes its destination's role, e.g. "Redis SSH 隧道".
        if ["ssh", "autossh"].contains(executable) || has("ssh", "autossh", "tunnel") || text.contains("隧道") {
            return .tunnel
        }
        if text.contains("前端") || has("frontend", "ui", "website", "www", "vite", "nuxt", "react", "vue") {
            return .frontend
        }
        if (has("agent", "ai", "llm") && (has("runtime") || text.contains("运行时")))
            || has("agentruntime", "airuntime", "ollama", "vllm") || text.contains("智能体") || text.contains("模型推理") {
            return .aiRuntime
        }
        if text.contains("后端") || has("api", "backend", "fastapi", "springboot") { return .backend }
        if has("web") { return .frontend }
        if has("worker", "celery", "scheduler", "cron") || text.contains("后台任务") || text.contains("定时任务") {
            return .worker
        }
        if has("redis", "valkey", "memcached", "cache") || text.contains("缓存") { return .cache }
        if has("db", "database", "mysql", "postgres", "postgresql", "mongodb", "mariadb") || text.contains("数据库") {
            return .database
        }
        if has("kafka", "rabbitmq", "queue", "rocketmq") || text.contains("消息队列") { return .queue }

        // Check tool names only, never parse shell scripts, environment values or arbitrary arguments.
        switch executable {
        case "ollama", "vllm": return .aiRuntime
        case "uvicorn", "gunicorn", "fastapi": return .backend
        case "redis-server", "valkey-server", "memcached": return .cache
        case "postgres", "mysqld", "mongod": return .database
        case "celery": return .worker
        case "mvn", "mvnw", "gradle", "gradlew":
            if command.contains("spring-boot:run") || command.contains("bootRun") { return .backend }
        default: break
        }
        let webTools = ["vite", "next", "nuxt", "astro", "webpack-dev-server", "react-scripts"]
        if webTools.contains(executable) { return .frontend }
        if ["pnpm", "npm", "yarn", "npx", "bun"].contains(executable) {
            let tool = command.dropFirst().drop { $0 == "exec" || $0 == "run" }.first
            if let tool, webTools.contains(tool) { return .frontend }
        }
        return .terminal
    }
}
