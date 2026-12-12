import DevPanelKit
import SwiftUI

struct ProjectSwitcher: View {
    let model: AppModel
    let prefs: ViewPreferences
    let choose: (ProjectView) -> Void
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let matches = prefs.filteredSections(model, query: query).flatMap(\.projects)
        let items = prefs.library.ranked(matches, query: query)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.text2)
                TextField("项目、别名、服务或端口", text: $query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onChange(of: query) { index = 0 }
                    .onSubmit { if items.indices.contains(index) { choose(items[index].project) } }
                    .onKeyPress(.downArrow) { index = min(index + 1, max(0, items.count - 1)); return .handled }
                    .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.borderless)
            }.padding(16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        if items.isEmpty { Text(EmptyStateCopy.noMatch(query)).foregroundStyle(Theme.text2).padding() }
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            Button { choose(item.project) } label: {
                                HStack {
                                    Image(systemName: prefs.library.pinned.contains(item.id) ? "star.fill" : "folder")
                                        .foregroundStyle(Theme.text2).frame(width: 18)
                                    Text(item.project.name).fontWeight(.medium)
                                    Text(item.project.distinguishingName(in: model.projects) ?? Format.tildePath(item.project.root))
                                        .font(.callout).foregroundStyle(Theme.text2).truncationMode(.middle)
                                    Spacer()
                                    Text(ProjectControls(item.project).status).foregroundStyle(Theme.text2)
                                    Image(systemName: "return").opacity(i == index ? 1 : 0)
                                }
                                .lineLimit(1).padding(.horizontal, 10).frame(height: 35)
                                .contentShape(Rectangle())
                                .background(i == index ? Theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain).id(i)
                        }
                    }.padding(6)
                }
                .onChange(of: index) { proxy.scrollTo(index) }
                .onChange(of: items.count) { if index >= items.count { index = 0 } }
            }
        }
        .frame(width: 592, height: 392)
        .onAppear { focused = true }
    }
}
