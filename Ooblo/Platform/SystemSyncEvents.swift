import AppKit
import Network
import OobloCore

@MainActor
final class SystemSyncEvents {
    private let pathMonitor = NWPathMonitor()
    private let networkTask: Task<Void, Never>
    private let wakeObserver: any NSObjectProtocol

    init(coordinator: NotificationCoordinator) {
        let (paths, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        pathMonitor.pathUpdateHandler = { continuation.yield($0.status == .satisfied) }
        pathMonitor.start(queue: DispatchQueue(label: "Ooblo.network-path"))
        networkTask = Task {
            for await online in paths {
                await coordinator.setOnline(online)
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { await coordinator.didWake() }
        }
    }

    func stop() {
        pathMonitor.cancel()
        networkTask.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
    }
}
