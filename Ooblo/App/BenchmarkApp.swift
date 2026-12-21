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

        private init(fixturePath: String?) throws {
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
            let workload = notifications.map { String($0.count) } ?? "empty"
            FileHandle.standardOutput.write(Data("ooblo-benchmark-ready \(workload)\n".utf8))
        }
        static func run(fixturePath: String?) {
            do {
                let app = NSApplication.shared
                let delegate = try BenchmarkApp(fixturePath: fixturePath)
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
