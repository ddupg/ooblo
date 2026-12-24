import OobloCore
import SwiftUI

struct InboxGroupingMenu: View {
    let store: NotificationStore
    let presentation: InboxPresentation
    @Binding var grouping: GroupingMode

    var body: some View {
        Menu {
            ForEach(presentation.availableModes, id: \.self) { mode in
                Button {
                    grouping = mode
                } label: {
                    if presentation.mode == mode {
                        Label(groupingTitle(mode), systemImage: "checkmark")
                    } else {
                        Text(groupingTitle(mode))
                    }
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Group notifications")
        .help("Group notifications")
    }

    private func groupingTitle(_ mode: GroupingMode) -> String {
        switch mode {
        case .default: "Default"
        case .account: "By account"
        case .provider: "By source"
        case .timeline: "Timeline"
        case .dimension(let provider, let id):
            store.provider(provider)?.groupingDefinitions.first { $0.id == id }?.name ?? id
        }
    }
}
