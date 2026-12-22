#if OOBLO_BENCHMARK
    import AppKit
    import OobloCore
    import SwiftUI

    @MainActor
    final class BenchmarkInboxApp: NSObject, NSApplicationDelegate {
        private let coordinator = NotificationCoordinator()
        private let sessions: [BenchmarkSession]
        private let notificationCount: Int
        private let input = FileHandle.standardInput
        private var commands = ""
        private var latest = InboxData(store: NotificationStore())
        private var menuBar: MenuBarController?
        private weak var lastPanel: NSViewController?

        private init(fixturePath: String) throws {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let data = try Data(contentsOf: URL(fileURLWithPath: fixturePath))
            let rows = try decoder.decode([BenchmarkNotification].self, from: data)
            notificationCount = rows.count
            sessions = Dictionary(grouping: rows, by: \.accountID).map { BenchmarkSession($0.key, rows: $0.value) }
        }

        static func run(fixturePath: String) {
            do {
                let app = NSApplication.shared
                let delegate = try BenchmarkInboxApp(fixturePath: fixturePath)
                app.delegate = delegate
                withExtendedLifetime(delegate) { app.run() }
            } catch {
                FileHandle.standardError.write(Data("Inbox benchmark setup failed: \(error)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }

        func applicationDidFinishLaunching(_ notification: Notification) {
            let menuBar = MenuBarController { [weak self] size in
                guard let self else { return NSViewController() }
                let panel = NSHostingController(
                    rootView: InboxView(
                        size: size,
                        data: latest,
                        updates: { [coordinator] in await InboxData.updates(from: coordinator) },
                        markRead: { [coordinator] in await coordinator.markRead($0) }))
                lastPanel = panel
                return panel
            }
            self.menuBar = menuBar
            Task {
                for session in sessions { await coordinator.register(session) }
                for await _ in await coordinator.changes() {
                    let state = await coordinator.inboxSnapshot()
                    if state.sync.accounts.values.allSatisfy({ if case .current = $0 { true } else { false } }) {
                        menuBar.update(unreadCount: state.sync.unread.total)
                        write("ooblo-benchmark-ready \(notificationCount)")
                        startReading()
                        break
                    }
                }
            }
        }

        func applicationWillTerminate(_ notification: Notification) {
            input.readabilityHandler = nil
            menuBar?.stop()
        }

        private func startReading() {
            input.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    return
                }
                guard let text = String(bytes: data, encoding: .utf8) else { return }
                Task { @MainActor in await self?.handle(text) }
            }
        }

        private func handle(_ text: String) async {
            commands += text
            while let newline = commands.firstIndex(of: "\n") {
                let command = String(commands[..<newline])
                commands.removeSubrange(...newline)
                do {
                    let value = try await execute(command)
                    write("ooblo-benchmark-ok \(command) \(value)")
                } catch {
                    write("ooblo-benchmark-error \(command) \(error)")
                }
            }
        }

        private func execute(_ command: String) async throws -> String {
            let start = ContinuousClock.now
            switch command {
            case "open":
                try await openPanel()
            case "close":
                try await closePanel()
            case "cycle":
                for _ in 0..<10 {
                    try await openPanel()
                    try await closePanel()
                }
            case "mark":
                let snapshot = await coordinator.snapshot()
                let ids = Set(
                    snapshot.inbox(grouping: .timeline).groups.flatMap(\.notificationIDs)
                        .filter { snapshot.notification($0)?.isUnread == true }.prefix(100))
                let results = await coordinator.markRead(ids)
                for id in ids {
                    guard case .success? = results[id] else { throw BenchmarkFailure.write }
                }
                menuBar?.update(unreadCount: await coordinator.overview().unread.total)
                return "\(ids.count) \(start.duration(to: .now).seconds)"
            case "polls":
                var polls = 0
                for session in sessions { polls += await session.polls }
                return String(polls)
            default:
                throw BenchmarkFailure.command
            }
            return String(start.duration(to: .now).seconds)
        }

        private func openPanel() async throws {
            let state = await coordinator.inboxSnapshot()
            latest = InboxData(store: state.store, sync: state.sync)
            guard menuBar?.openBenchmarkPopover() == true, let panel = lastPanel else {
                throw BenchmarkFailure.open
            }
            panel.view.layoutSubtreeIfNeeded()
            panel.view.window?.displayIfNeeded()
            if let window = panel.view.window, let screen = window.screen, !screen.frame.contains(window.frame) {
                throw BenchmarkFailure.clippedPopover
            }
            let timeout = ContinuousClock.now + .seconds(2)
            while await coordinator.observationCount == 0 {
                guard ContinuousClock.now < timeout else { throw BenchmarkFailure.missingObserver }
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        private func closePanel() async throws {
            menuBar?.closePopover()
            let timeout = ContinuousClock.now + .seconds(2)
            while true {
                let observers = await coordinator.observationCount
                if lastPanel == nil, observers == 0 { break }
                guard ContinuousClock.now < timeout else { throw BenchmarkFailure.retainedPanelOrObserver }
                try await Task.sleep(for: .milliseconds(5))
            }
            latest = InboxData(store: NotificationStore())
        }

        private func write(_ message: String) {
            FileHandle.standardOutput.write(Data("\(message)\n".utf8))
        }

        private enum BenchmarkFailure: Error {
            case open, clippedPopover, missingObserver, retainedPanelOrObserver, write, command
        }
    }

    extension Duration {
        fileprivate var seconds: Double {
            Double(components.seconds) + Double(components.attoseconds) / 1e18
        }
    }
#endif
