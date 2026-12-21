#if OOBLO_BENCHMARK
    import AppKit

    @MainActor
    final class BenchmarkApp: NSObject, NSApplicationDelegate {
        private struct FixtureNotification: Decodable {
            let accountID: String
            let remoteID: String
            let repository: String
            let title: String
            let url: URL
            let updatedAt: Date
            let reason: String
            let unread: Bool
        }

        private let notifications: [FixtureNotification]?
        private let showMenuBar: Bool
        private var menuBar: MenuBarController?

        private init(fixturePath: String?, showMenuBar: Bool) throws {
            self.showMenuBar = showMenuBar
            if let fixturePath {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let data = try Data(contentsOf: URL(fileURLWithPath: fixturePath))
                notifications = try decoder.decode([FixtureNotification].self, from: data)
            } else {
                notifications = nil
            }
        }

        func applicationDidFinishLaunching(_ notification: Notification) {
            if showMenuBar {
                let menuBar = MenuBarController(makeContent: nil)
                menuBar.update(unreadCount: notifications?.count(where: \.unread) ?? 0)
                self.menuBar = menuBar
            }
            let workload = notifications.map { String($0.count) } ?? "empty"
            FileHandle.standardOutput.write(Data("ooblo-benchmark-ready \(workload)\n".utf8))
        }

        func applicationWillTerminate(_ notification: Notification) {
            menuBar?.stop()
        }

        static func run(fixturePath: String?, showMenuBar: Bool) {
            do {
                let app = NSApplication.shared
                let delegate = try BenchmarkApp(fixturePath: fixturePath, showMenuBar: showMenuBar)
                app.delegate = delegate
                // NSApplication holds its delegate weakly. Keep the decoded snapshot alive.
                withExtendedLifetime(delegate) { app.run() }
            } catch {
                FileHandle.standardError.write(Data("Benchmark setup failed: \(error)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
    }
#endif
