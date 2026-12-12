import Foundation

/// Config mutations for the add / edit project sheet and "移除项目" (F5).
/// Every successful call stores the returned config in `configs`.
extension AppModel {
    private func connectedClient() throws -> DaemonClient {
        guard let client, isConnected else { throw ApiError.unreachable("管理服务未连接") }
        return client
    }

    /// `POST /config/validate`: checks and resolves only, never saves or runs anything.
    public func validateConfig(_ config: ProjectConfig) async throws -> ValidateResult {
        try await connectedClient().validate(config)
    }

    /// `GET /projects/:id` (fresh, secrets masked).
    public func fetchProject(_ id: ProjectID) async throws -> Project {
        let p = try await connectedClient().project(id)
        storeConfig(p)
        return p
    }

    /// `POST /projects`. 201 → created; 200 → the same config was already registered.
    public func registerProject(_ config: ProjectConfig) async throws -> RegisterResponse {
        let r = try await connectedClient().register(config)
        storeConfig(r.project)
        return r
    }

    /// `PUT /projects/:id` with `ifRevision`. Never starts or restarts anything.
    public func updateProject(_ id: ProjectID, ifRevision: Int, config: ProjectConfig) async throws -> UpdateResponse {
        let r = try await connectedClient().update(id, UpdateRequest(ifRevision: ifRevision, config: config))
        storeConfig(r.project)
        return r
    }

    public var supportsProjectScope: Bool { daemon?.capabilities?.contains("project-scope-v1") == true }

    /// Use the revision the user actually saw. Never overwrite a concurrent config edit.
    public func setProjectScope(_ view: ProjectView, following: Set<ServiceID>) async throws {
        guard let project = configs[view.id], project.revision == view.revision else {
            throw ApiError(code: .badRequest, message: "配置已更新，请重新打开项目启停范围。")
        }
        var config = project.config
        for i in config.services.indices {
            let enabled = following.contains(config.services[i].id)
            if enabled != (config.services[i].followProject != false) { config.services[i].followProject = enabled }
        }
        guard config != project.config else { return }
        config.params = config.params?.map(\.forRequest)
        _ = try await updateProject(view.id, ifRevision: project.revision, config: config)
    }

    /// `DELETE /projects/:id`: removes config, runs and logs only, never files under the root.
    /// The `project.remove` event updates `projects`.
    public func removeProject(_ id: ProjectID) async throws {
        try await connectedClient().deleteProject(id)
        if selectedProjectId == id { select(nil) }
    }
}
