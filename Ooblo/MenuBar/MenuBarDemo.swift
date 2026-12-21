#if DEBUG
    import SwiftUI

    @MainActor
    @Observable
    final class MenuBarDemo {
        weak var menuBar: MenuBarController?
        private(set) var unreadCount = 0
        private(set) var isOnline = true

        func setUnread(_ count: Int) {
            unreadCount = max(0, count)
            updateSummary()
        }

        func toggleConnectivity() {
            isOnline.toggle()
            updateSummary()
        }

        private func updateSummary() {
            menuBar?.update(unreadCount: unreadCount, isOnline: isOnline)
        }
    }

    struct MenuBarDemoControls: View {
        let demo: MenuBarDemo

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("Add Unread") { demo.setUnread(demo.unreadCount + 1) }
                    Button("Mention") {
                        demo.setUnread(demo.unreadCount + 1)
                        demo.menuBar?.indicateMention()
                    }
                    .disabled(!demo.isOnline)
                    Button("Mark One Read") { demo.setUnread(demo.unreadCount - 1) }
                        .disabled(demo.unreadCount == 0)
                }
                HStack {
                    Button("Sync") { demo.menuBar?.indicateSync() }
                        .disabled(!demo.isOnline)
                    Button(demo.isOnline ? "Go Offline" : "Go Online") { demo.toggleConnectivity() }
                }
            }
        }
    }
#endif
