import Foundation

extension NotificationCoordinator {
    /// A coalescing stream of invalidations. Observers pull summaries or snapshots as needed.
    public func changes() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        continuation.yield()
        return stream
    }

    #if OOBLO_BENCHMARK
        public var observationCount: Int { subscribers.count }
    #endif

    private func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    func publish() {
        for subscriber in subscribers.values { subscriber.yield() }
    }
}
