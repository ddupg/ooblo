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

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
            let demo = CommandLine.arguments.contains("--menu-bar-demo") ? MenuBarDemo() : nil
            let menuBar = MenuBarController { NSHostingController(rootView: InboxPlaceholder(demo: demo)) }
            demo?.menuBar = menuBar
        #else
            let menuBar = MenuBarController { NSHostingController(rootView: InboxPlaceholder()) }
        #endif
        self.menuBar = menuBar
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBar?.stop()
        menuBar = nil
    }
}

struct InboxPlaceholder: View {
    #if DEBUG
        var demo: MenuBarDemo?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ooblo").font(.headline)
            Text("No accounts connected").foregroundStyle(.secondary)
            #if DEBUG
                if let demo {
                    MenuBarDemoControls(demo: demo)
                }
            #endif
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
