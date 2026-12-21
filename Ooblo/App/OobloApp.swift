import AppKit
import SwiftUI

@main
enum OobloApp {
    @MainActor
    static func main() {
        #if OOBLO_BENCHMARK
            let arguments = CommandLine.arguments.dropFirst()
            if arguments.first == "--benchmark" {
                BenchmarkApp.run(
                    fixturePath: arguments.dropFirst().first { $0 != "--menu-bar" },
                    showMenuBar: arguments.contains("--menu-bar"))
                return
            }
        #endif

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    #if DEBUG
        private let demo = CommandLine.arguments.contains("--menu-bar-demo") ? MenuBarDemo() : nil
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menuBar = MenuBarController { [weak self] in
            #if DEBUG
                if let demo = self?.demo {
                    return NSHostingController(rootView: MenuBarDemoPanel(demo: demo))
                }
            #endif
            return NSHostingController(rootView: InboxView())
        }
        #if DEBUG
            demo?.menuBar = menuBar
        #endif
        self.menuBar = menuBar
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBar?.stop()
        menuBar = nil
    }
}

#if DEBUG
    private struct MenuBarDemoPanel: View {
        let demo: MenuBarDemo

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Ooblo").font(.headline)
                Text("No accounts connected").foregroundStyle(.secondary)
                MenuBarDemoControls(demo: demo)
                Divider()
                HStack {
                    Spacer()
                    Button("Quit Ooblo") { NSApp.terminate(nil) }.keyboardShortcut("q")
                }
            }
            .padding(16)
            .frame(width: 400)
        }
    }
#endif
