import Darwin
import Foundation

/// Client-only preview of text inside a registered project. No shell, daemon or index.
public struct ConfigurationFiles: Sendable {
    public let root: URL
    private let cwd: URL
    public static let limit = 512 * 1024

    public enum ReadFailure: Error, LocalizedError {
        case inaccessible, tooLarge, notText

        public var errorDescription: String? {
            switch self {
            case .inaccessible: "无法读取文件。请检查路径和访问权限，预览不跟随符号链接。"
            case .tooLarge: "文件超过 512 KB，请在编辑器中打开。"
            case .notText: "仅支持 UTF-8 文本文件。"
            }
        }
    }

    public init(root: String, cwd: String) {
        let base = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
        self.root = base
        self.cwd = URL(fileURLWithPath: cwd, isDirectory: true, relativeTo: base).standardizedFileURL.absoluteURL
    }

    public func relative(_ url: URL) -> String? {
        let prefix = root.path + "/"
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(prefix), root.path != "/", !path.contains("\0") else { return nil }
        let result = String(path.dropFirst(prefix.count))
        return result.isEmpty ? nil : result
    }

    // Only expose named configuration modules, never arbitrary JS/TS sources.
    private static func configModule(_ name: String) -> Bool {
        let file = name as NSString
        return ["vite.config", "vitest.config", "next.config", "nuxt.config", "vue.config", "webpack.config"]
            .contains(file.deletingPathExtension) &&
            ["js", "ts", "mjs", "cjs", "mts", "cts"].contains(file.pathExtension)
    }

    public static func supported(_ name: String) -> Bool {
        let lower = name.lowercased()
        return configModule(lower) || lower == ".env" || lower.hasPrefix(".env.") ||
            ["yml", "yaml", "properties", "toml", "json", "conf", "ini", "xml", "env", "txt"].contains((lower as NSString).pathExtension)
    }

    private static func automatic(_ name: String) -> Bool {
        guard supported(name) else { return false }
        let lower = name.lowercased()
        if configModule(lower) || lower == "package.json" ||
            (lower.hasPrefix("tsconfig.") || lower.hasPrefix("jsconfig.")) && lower.hasSuffix(".json") { return true }
        return ["application", "bootstrap", ".env", "appsettings", "config"].contains { base in
            lower == base || lower.hasPrefix(base + ".") || lower.hasPrefix(base + "-")
        } || lower.hasSuffix(".properties")
    }

    // Open every component relative to a verified directory descriptor, so a symlink
    // swap cannot redirect a preview outside the project. Never block on a FIFO.
    private func descriptor(_ path: String, directory: Bool) throws -> Int32 {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard root.path != "/", !path.contains("\0"),
              (path.isEmpty && directory || components.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." })) else {
            throw ReadFailure.inaccessible
        }
        var fd = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw ReadFailure.inaccessible }
        if path.isEmpty { return fd }
        for (i, part) in components.enumerated() {
            let dir = directory || i < components.count - 1
            let next = openat(fd, String(part), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | (dir ? O_DIRECTORY : 0))
            close(fd)
            guard next >= 0 else { throw ReadFailure.inaccessible }
            fd = next
        }
        return fd
    }

    private func entries(_ directory: String) -> [(String, Bool)] {
        guard let fd = try? descriptor(directory, directory: true) else { return [] }
        guard let stream = fdopendir(fd) else { close(fd); return [] }
        defer { closedir(stream) }
        var result: [(String, Bool)] = []
        while result.count < 800, !Task.isCancelled, let next = readdir(stream) {
            let type = Int32(next.pointee.d_type)
            guard type == DT_REG || type == DT_DIR else { continue }
            let name = withUnsafePointer(to: &next.pointee.d_name) {
                String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
            }
            if name != "." && name != ".." { result.append((name, type == DT_DIR)) }
        }
        return result
    }

    public static func matchesProfile(_ path: String, profile: String?) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return (profile ?? "").lowercased().split(separator: ",").contains { value in
            name.hasPrefix("application-" + value + ".") || name == ".env." + value || name == ".env." + value + ".local"
        }
    }

    public func discover(pinned: [String], profile: String?, last: String? = nil) -> [String] {
        guard cwd.path == root.path || relative(cwd) != nil else { return [] }
        let base = relative(cwd) ?? ""
        func path(_ folder: String, _ file: String) -> String { folder.isEmpty ? file : folder + "/" + file }
        var found = Set<String>()
        var visited = Set<String>()
        func scan(_ folder: String) {
            guard visited.insert(folder).inserted else { return }
            for (name, dir) in entries(folder) where !dir && Self.automatic(name) {
                found.insert(path(folder, name))
            }
        }
        // Conventional locations only. For a Maven aggregator check its immediate modules too.
        let excluded = ["src", "config", "build", "dist", "target", "out", "vendor", "node_modules", "logs"]
        for (name, _) in entries(base).filter({ $0.1 && !$0.0.hasPrefix(".") && !excluded.contains($0.0) })
            .sorted(by: { $0.0 < $1.0 }).prefix(48) {
            scan(path(base, name + "/src/main/resources"))
            scan(path(base, name + "/src/main/resources/config"))
        }
        for sub in ["", "config", "src/main/resources", "src/main/resources/config"] {
            scan(sub.isEmpty ? base : path(base, sub))
        }
        if !base.isEmpty { scan(""); scan("config") }
        let favorites = pinned.filter { fileURL($0) != nil }
        if let last, fileURL(last) != nil { found.insert(last) }
        found.subtract(favorites)
        let profiles = (profile ?? "").lowercased().split(separator: ",").map(String.init)
        func rank(_ file: String) -> Int {
            let name = (file as NSString).lastPathComponent.lowercased()
            if profiles.contains(where: { name == ".env." + $0 + ".local" }) { return -1 }
            if Self.matchesProfile(name, profile: profile) { return 0 }
            if Self.configModule(name) { return name.hasPrefix("vitest.") ? 3 : 1 }
            if name == "package.json" { return 3 }
            if name.hasPrefix("application.") { return 1 }
            if name.hasPrefix("application-") { return 2 }
            if name.hasPrefix("bootstrap") { return 3 }
            return 4
        }
        return favorites + found.sorted { (rank($0), $0) < (rank($1), $1) }
    }

    public func fileURL(_ path: String) -> URL? {
        guard Self.supported((path as NSString).lastPathComponent),
              let fd = try? descriptor(path, directory: false) else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return root.appendingPathComponent(path)
    }

    public func preview(_ path: String) throws -> String {
        guard Self.supported((path as NSString).lastPathComponent) else { throw ReadFailure.inaccessible }
        let fd = try descriptor(path, directory: false)
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw ReadFailure.inaccessible }
        guard info.st_size <= Self.limit else { throw ReadFailure.tooLarge }
        let data = try handle.read(upToCount: Self.limit + 1) ?? Data()
        guard data.count <= Self.limit else { throw ReadFailure.tooLarge }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw ReadFailure.notText }
        let name = (path as NSString).lastPathComponent.lowercased()
        return Self.mask(text, environment: name.hasPrefix(".env") || name.hasSuffix(".env"))
    }

    /// Conservative, best-effort masking of common credential forms. Only the rendered text
    /// enters the view. Never send a file body to the daemon or include it in diagnostics.
    static func mask(_ text: String, environment: Bool) -> String {
        let sensitive = ["password", "passwd", "passphrase", "pwd", "secret", "token", "key", "credential",
                         "authorization", "cookie", "username", "private", "bearer", "signature", "accessid"]
        var block: Int?
        var pem = false
        var continued = false
        return text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines).map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return "" }
            if trimmed.contains("-----BEGIN ") { pem = true }
            if pem {
                if trimmed.contains("-----END ") { pem = false }
                return "••••"
            }
            let indent = line.prefix(while: { $0.isWhitespace }).count
            if let block, indent > block { return String(line.prefix(indent)) + "••••" }
            block = nil
            if continued { continued = trimmed.hasSuffix("\\"); return "••••" }
            let lower = trimmed.lowercased()
            let normalized = lower.filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
            let hide = environment || sensitive.contains(where: { normalized.contains($0) })
                || (lower.contains("://") && lower.contains("@")) || lower.contains("bearer ")
            guard hide else { return line }
            continued = trimmed.hasSuffix("\\")
            block = indent
            guard let i = line.firstIndex(where: { $0 == ":" || $0 == "=" }),
                  line[..<i].allSatisfy({ $0.isLetter || $0.isNumber || " \t_-.'\"".contains($0) }) else { return "••••" }
            return String(line[...i]) + " ••••"
        }.joined(separator: "\n")
    }
}
