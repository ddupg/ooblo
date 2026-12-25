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
        private var delivery: WebhookDelivery?
        private var commands = ""
        private var rendered = false
        private let preferences = Preferences(file: nil)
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
                var inbox = InboxView(
                    size: size, inboxPreferences: preferences,
                    updates: { [coordinator] in await InboxData.updates(from: coordinator) },
                    markRead: { [coordinator] in await coordinator.markRead($0) },
                    resolveInboxDetails: { [coordinator] requests, registration in
                        try await coordinator.resolveInboxDetails(requests, in: registration)
                    })
                inbox.snapshotRendered = { [weak self] in self?.rendered = true }
                let panel = NSHostingController(rootView: inbox)
                lastPanel = panel
                return panel
            }
            self.menuBar = menuBar
            Task {
                await coordinator.setReadVisibility(preferences.readVisibility)
                for session in sessions { await coordinator.register(session) }
                var ready = false
                for await _ in await coordinator.changes() {
                    let sync = await coordinator.overview()
                    menuBar.update(unreadCount: sync.unread.total)
                    if !ready, sync.accounts.values.allSatisfy({ if case .current = $0 { true } else { false } }) {
                        ready = true
                        write("ooblo-benchmark-ready \(notificationCount)")
                        startReading()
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
                return try await markRead(start: start)
            case "scroll":
                guard let view = lastPanel?.view, let scroll = scrollView(in: view) else {
                    throw BenchmarkFailure.command
                }
                var point = scroll.contentView.bounds.origin
                point.y += scroll.contentView.bounds.height
                scroll.contentView.scroll(to: point)
                scroll.reflectScrolledClipView(scroll.contentView)
            default:
                return try await fixtureCommand(command)
            }
            return String(start.duration(to: .now).seconds)
        }

        private func fixtureCommand(_ command: String) async throws -> String {
            switch command {
            case "delivery":
                return String(delivery?.records.count ?? 0)
            case "idle", "burst", "retry":
                return try await benchmarkDelivery(command)
            case "authors":
                var batches = 0
                var subjects = 0
                for session in sessions {
                    batches += await session.authorBatches
                    subjects += await session.authorSubjects
                }
                return "\(batches) \(subjects)"
            case "polls":
                var polls = 0
                for session in sessions { polls += await session.polls }
                return String(polls)
            default:
                throw BenchmarkFailure.command
            }
        }

        private func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
        }

        private func markRead(start: ContinuousClock.Instant) async throws -> String {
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
        }

        private func benchmarkDelivery(_ mode: String) async throws -> String {
            guard let port = ProcessInfo.processInfo.environment["OOBLO_BENCHMARK_PORT"].flatMap(UInt16.init),
                let session = sessions.first(where: { $0.account.id.stableID == "work" })
            else { throw BenchmarkFailure.command }
            let target = try WebhookEndpoint(address: "http://127.0.0.1:\(port)/\(mode)")
            let queue = WebhookDelivery { _, body in try await WebhookClient.post(to: target, body: body) }
            delivery = queue
            let rule = IntegrationRule(
                name: "Benchmark", account: session.account.id,
                filters: [IntegrationFilter(field: "title", operation: "contains", values: ["documentation"])],
                destination: IntegrationDestination())
            queue.configure(rules: [rule], providers: [session.provider])
            await coordinator.setActivitySink(queue)
            let snapshot = await coordinator.snapshot()
            let rows = snapshot.inbox(in: .account(session.account.id), grouping: .timeline)
            let count = mode == "idle" ? 0 : (mode == "retry" ? 1 : 32)
            for id in rows.groups.flatMap(\.notificationIDs).prefix(count) {
                guard let item = snapshot.notification(id) else { throw BenchmarkFailure.command }
                queue.receive(NotificationActivity(account: session.account, notification: item))
            }
            return String(count)
        }

        private func openPanel() async throws {
            rendered = false
            guard menuBar?.openBenchmarkPopover() == true, let panel = lastPanel else {
                throw BenchmarkFailure.open
            }
            let timeout = ContinuousClock.now + .seconds(2)
            while !rendered {
                guard ContinuousClock.now < timeout else { throw BenchmarkFailure.missingSnapshot }
                try await Task.sleep(for: .milliseconds(5))
            }
            guard await coordinator.observationCount == 2 else { throw BenchmarkFailure.missingObserver }
            panel.view.layoutSubtreeIfNeeded()
            guard let window = panel.view.window, NSApp.isActive, window.isKeyWindow else {
                throw BenchmarkFailure.inactivePopover
            }
            window.displayIfNeeded()
            if let screen = window.screen, !screen.frame.contains(window.frame) {
                throw BenchmarkFailure.clippedPopover
            }
        }

        private func closePanel() async throws {
            menuBar?.closePopover()
            let timeout = ContinuousClock.now + .seconds(2)
            while true {
                let observers = await coordinator.observationCount
                if lastPanel == nil, observers == 1 { break }
                guard ContinuousClock.now < timeout else { throw BenchmarkFailure.retainedPanelOrObserver }
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        private func write(_ message: String) {
            FileHandle.standardOutput.write(Data("\(message)\n".utf8))
        }

        private enum BenchmarkFailure: Error {
            case open, missingSnapshot, inactivePopover, clippedPopover, missingObserver, retainedPanelOrObserver,
                write, command
        }
    }

    extension Duration {
        fileprivate var seconds: Double {
            Double(components.seconds) + Double(components.attoseconds) / 1e18
        }
    }
#endif
