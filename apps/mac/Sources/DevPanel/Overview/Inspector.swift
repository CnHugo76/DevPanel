import DevPanelKit
import SwiftUI

/// The split view owns resizing. Give the remaining width to the active workspace.
struct InspectorContainer: View {
    let model: AppModel
    let ref: ServiceRef?
    let project: ProjectView?

    var body: some View {
        Group {
            if let ref { InspectorView(model: model, ref: ref) }
            else if let project { ProjectInspectorView(model: model, project: project) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bar)
    }
}
