import AppKit
import SwiftUI
import UserNotifications

@main
enum OobloApp {
    @MainActor
    static func main() {
        #if OOBLO_BENCHMARK
            let arguments = CommandLine.arguments.dropFirst()
            if arguments.first == "--benchmark-inbox", let fixturePath = arguments.dropFirst().first {
                BenchmarkInboxApp.run(fixturePath: fixturePath)
                return
            }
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
        app.mainMenu = ApplicationMenu.make(
            settingsTarget: delegate, settingsAction: #selector(AppDelegate.showSettings(_:)))
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var pendingResponse: Data?

    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let info = response.notification.request.content.userInfo
        let data = info[SystemNotifications.destinationKey] as? Data ?? Data()
        await handleResponse(data)
    }

    private func handleResponse(_ data: Data) {
        if let runtime {
            runtime.openAlert(data)
        } else {
            pendingResponse = data
        }
    }

    private var runtime: AppContainer?
    #if DEBUG
        private var demoMenuBar: MenuBarController?
        private var demo: MenuBarDemo?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
            if CommandLine.arguments.contains("--menu-bar-demo") {
                let demo = MenuBarDemo()
                let menuBar = MenuBarController { size in
                    NSHostingController(rootView: MenuBarDemoPanel(demo: demo, width: size.width))
                }
                demo.menuBar = menuBar
                demoMenuBar = menuBar
                self.demo = demo
                return
            }
        #endif
        let runtime = AppContainer()
        self.runtime = runtime
        runtime.start()
        if let pendingResponse {
            self.pendingResponse = nil
            runtime.openAlert(pendingResponse)
        }
    }

    @objc func showSettings(_ sender: Any?) {
        runtime?.showSettings()
    }

    func applicationWillTerminate(_ notification: Notification) {
        runtime?.stop()
        runtime = nil
        #if DEBUG
            demoMenuBar?.stop()
            demoMenuBar = nil
            demo = nil
        #endif
    }
}

#if DEBUG
    private struct MenuBarDemoPanel: View {
        let demo: MenuBarDemo
        let width: CGFloat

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
            .frame(width: width)
        }
    }
#endif
