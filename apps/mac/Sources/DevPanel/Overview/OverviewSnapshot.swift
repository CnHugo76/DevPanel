import AppKit
import DevPanelKit

/// Acceptance-only scrolling of the actual overview, after SwiftUI has laid it out.
@MainActor enum OverviewSnapshot {
    static func scroll(_ arguments: [String], window: NSWindow) throws {
        guard let raw = AppSnapshot.value("--overview-scroll", arguments) else { return }
        guard let offset = Double(raw), offset.isFinite, offset >= 0 else {
            throw SnapshotError("--overview-scroll 需要非负的点数")
        }
        guard let content = window.contentView else { throw SnapshotError("没有内容视图") }
        content.layoutSubtreeIfNeeded()
        guard let scroll = overviewScrollView(in: content), let document = scroll.documentView else {
            throw SnapshotError("没有可滚动的总览")
        }
        let y = min(offset, max(0, document.frame.height - scroll.contentView.bounds.height))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        content.layoutSubtreeIfNeeded()
        FileHandle.standardOutput.write(Data("overview-scroll: \(scroll.contentView.bounds.origin.y) pt\n".utf8))
    }

    static func verifyReturn(_ arguments: [String], window: NSWindow, model: AppModel) async throws {
        guard arguments.contains("--verify-overview-return") else { return }
        guard !model.hasInspectorSelection, let content = window.contentView,
              let before = overviewScrollView(in: content),
              let project = model.projects.first, let service = project.services.first else {
            throw SnapshotError("需要有服务的总览窗口")
        }
        let y = before.contentView.bounds.minY
        model.openLogs(ServiceRef(project.id, service.id))
        try await Task.sleep(for: .milliseconds(300))
        guard model.hasInspectorSelection else { throw SnapshotError("未进入详情") }
        model.select(nil)
        try await Task.sleep(for: .milliseconds(300))
        guard let after = overviewScrollView(in: content), before === after,
              abs(y - after.contentView.bounds.minY) < 1 else {
            throw SnapshotError("返回总览后位置改变")
        }
        FileHandle.standardOutput.write(Data("overview-return: same-list true · \(y) pt\n".utf8))
    }

    // Both columns have a list. AppKit can change their traversal order as the sidebar collapses.
    private static func overviewScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.compactMap { overviewScrollView(in: $0) }.max { $0.bounds.width < $1.bounds.width }
    }
}
