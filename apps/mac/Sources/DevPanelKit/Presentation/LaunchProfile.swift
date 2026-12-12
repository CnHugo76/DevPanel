import Foundation

/// Hints from saved options and the captured command. Neither proves which files were loaded.
public enum LaunchProfile {
    private static func sanitized(_ value: String) -> String? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 100, value.allSatisfy({
            $0.isLetter || $0.isNumber || "-_.,+".contains($0)
        }) else { return nil }
        return value
    }

    private static func recognized(_ key: String) -> Bool {
        let key = key.lowercased().filter(\.isLetter)
        return key.hasSuffix("profile") || key.hasSuffix("profiles") || key == "springprofilesactive"
    }

    public static func summary(_ params: [ParamConfig], service: ServiceID? = nil) -> String? {
        let values: [String] = params.compactMap { param in
            guard recognized(param.key), !param.isSecret, case .string(let value) = param.value else { return nil }
            if let service, let refs = param.usedBy, !refs.contains(where: { $0.serviceId == service || $0.isProjectLevel }) { return nil }
            return sanitized(value)
        }
        return Set(values).count == 1 ? values.first : nil
    }

    public static func current(_ run: RunDetail?) -> String? {
        guard let run else { return nil }
        for arg in run.command.reversed() {
            for prefix in ["--spring.profiles.active=", "-Dspring.profiles.active=", "-Dspring-boot.run.profiles="]
                where arg.hasPrefix(prefix) {
                return sanitized(String(arg.dropFirst(prefix.count)))
            }
        }
        let executable = (run.command.first as NSString?)?.lastPathComponent.lowercased() ?? ""
        if ["vite", "npm", "npx", "pnpm", "yarn", "bun", "bunx"].contains(executable) {
            for (index, arg) in run.command.enumerated().reversed() {
                let value: String
                if arg == "--mode", index + 1 < run.command.count { value = run.command[index + 1] }
                else if arg.hasPrefix("--mode=") { value = String(arg.dropFirst("--mode=".count)) }
                else { continue }
                guard !value.hasPrefix("-") else { return nil }
                return sanitized(value)
            }
        }
        let values = run.params.compactMap { key, option -> String? in
            guard recognized(key), case .value(.string(let value)) = option else { return nil }
            return sanitized(value)
        }
        return Set(values).count == 1 ? values.first : nil
    }
}
