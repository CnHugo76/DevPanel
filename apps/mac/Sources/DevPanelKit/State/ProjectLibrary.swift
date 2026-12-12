import Foundation
import Observation

/// Display preferences never change the registration order or the selected runtime.
@Observable @MainActor
public final class ProjectLibrary {
    @ObservationIgnored private let defaults: UserDefaults?
    public private(set) var pinned: [ProjectID]
    public private(set) var recent: [ProjectID]
    public private(set) var aliases: [ProjectID: String]
    private var lastFiles: [ProjectID: [ServiceID: String]]
    private var favorites: [ProjectID: [ServiceID: [String]]]

    public init(defaults: UserDefaults?) {
        self.defaults = defaults
        pinned = defaults?.stringArray(forKey: "library.pins") ?? []
        recent = defaults?.stringArray(forKey: "library.recent") ?? []
        aliases = defaults?.dictionary(forKey: "library.aliases") as? [String: String] ?? [:]
        lastFiles = defaults?.dictionary(forKey: "library.lastFiles") as? [String: [String: String]] ?? [:]
        favorites = defaults?.dictionary(forKey: "library.files") as? [String: [String: [String]]] ?? [:]
    }

    public func togglePin(_ id: ProjectID) {
        if pinned.contains(id) { pinned.removeAll { $0 == id } } else { pinned.append(id) }
        defaults?.set(pinned, forKey: "library.pins")
    }

    public func visit(_ id: ProjectID) {
        guard recent.first != id else { return }
        recent = [id] + recent.filter { $0 != id }.prefix(9)
        defaults?.set(recent, forKey: "library.recent")
    }

    public func setAlias(_ name: String, for id: ProjectID) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        aliases[id] = name.isEmpty ? nil : name
        defaults?.set(aliases, forKey: "library.aliases")
    }

    public func lastFile(_ ref: ServiceRef) -> String? { lastFiles[ref.projectId]?[ref.serviceId] }

    public func rememberFile(_ path: String, for ref: ServiceRef) {
        guard path != lastFile(ref) else { return }
        lastFiles[ref.projectId, default: [:]][ref.serviceId] = path
        defaults?.set(lastFiles, forKey: "library.lastFiles")
    }

    public func files(_ ref: ServiceRef) -> [String] { favorites[ref.projectId]?[ref.serviceId] ?? [] }

    public func toggleFile(_ relativePath: String, for ref: ServiceRef) {
        var files = files(ref)
        if files.contains(relativePath) { files.removeAll { $0 == relativePath } }
        else { files.insert(relativePath, at: 0) }
        favorites[ref.projectId, default: [:]][ref.serviceId] = files
        defaults?.set(favorites, forKey: "library.files")
    }

    /// Reorder only explicit search results. Normal refreshes never move rows.
    public func ranked(_ items: [FilteredProject], query: String) -> [FilteredProject] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func rank(_ item: FilteredProject) -> Int {
            let names = [item.project.name.lowercased(), aliases[item.id]?.lowercased() ?? ""]
            if !q.isEmpty {
                if names.contains(q) { return 0 }
                if names.contains(where: { $0.hasPrefix(q) }) { return 1 }
                if names.contains(where: { $0.contains(q) }) { return 2 }
                return 3
            }
            if let i = recent.firstIndex(of: item.id) { return i }
            if let i = pinned.firstIndex(of: item.id) { return recent.count + i }
            return recent.count + pinned.count
        }
        return items.sorted { rank($0) < rank($1) }
    }
}
