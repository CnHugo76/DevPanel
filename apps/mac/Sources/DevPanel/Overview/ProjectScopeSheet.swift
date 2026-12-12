import DevPanelKit
import SwiftUI

struct ProjectScopeSheet: View {
    let model: AppModel
    let project: ProjectView
    @Environment(\.dismiss) private var dismiss
    @State private var following: Set<ServiceID>
    @State private var saving = false
    @State private var error: String?

    init(model: AppModel, project: ProjectView) {
        self.model = model
        self.project = project
        _following = State(initialValue: Set(ProjectControls(project).main.map(\.id)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(project.name + " · 跟随项目启停").font(.headline)
            Text("未勾选的服务单独控制。保存不影响当前运行。").foregroundStyle(Theme.text2)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(project.services) { service in
                        let on = following.contains(service.id)
                        HStack {
                            Toggle(service.name, isOn: Binding(get: { following.contains(service.id) }, set: { value in
                                if value { following.insert(service.id) } else { following.remove(service.id) }
                            }))
                            Text(service.id).font(.caption.monospaced()).foregroundStyle(Theme.text2)
                            Spacer()
                            if !on { Text("辅助服务").foregroundStyle(Theme.text2) }
                        }
                        .frame(minHeight: 34)
                        Divider()
                    }
                }
            }
            .frame(height: min(360, CGFloat(project.services.count) * 36))
            .disabled(saving || !model.supportsProjectScope)
            if !model.supportsProjectScope {
                Text("请升级管理服务后设置项目启停范围。").foregroundStyle(Theme.amber)
            } else if following.isEmpty {
                Text("没有跟随服务，项目启停按钮将停用。").foregroundStyle(Theme.amber)
            }
            if let error { Text(error).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                Button("保存") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            try await model.setProjectScope(project, following: following)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(saving || !model.supportsProjectScope || !model.isConnected)
            }
        }
        .padding(20).frame(width: 452).interactiveDismissDisabled(saving)
    }
}
