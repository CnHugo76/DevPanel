import DevPanelKit
import SwiftUI

private extension ServiceIconKind {
    var style: (symbol: String, tint: Color, title: String) {
        switch self {
        case .frontend: ("macwindow", Color(rgb: 0x098C89), "前端")
        case .backend: ("server.rack", .blue, "后端")
        case .aiRuntime: ("cpu", Color(rgb: 0x874BD6), "AI 运行时")
        case .tunnel: ("link", Color(rgb: 0x647795), "隧道")
        case .worker: ("gearshape.2.fill", .brown, "后台任务")
        case .database: ("cylinder.split.1x2.fill", .indigo, "数据库")
        case .cache: ("bolt.fill", Color(rgb: 0xCC730B), "缓存")
        case .queue: ("square.stack.3d.up.fill", Color(rgb: 0xBF507C), "消息队列")
        case .terminal: ("terminal", .gray, "服务")
        }
    }
}

struct ServiceHandle: View {
    let model: AppModel
    let projectID: ProjectID
    let service: ServiceView
    var selected = false

    var body: some View {
        let command = model.serviceConfig(projectID, service.id)?.command ?? []
        let icon = service.iconKind(command: command).style
        ArrangementHandle(value: .service(project: projectID, service: service.id),
                          label: "拖动服务 \(service.name) · \(icon.title)",
                          symbol: icon.symbol, selected: selected, tint: icon.tint)
    }
}
