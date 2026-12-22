#if DEBUG
    import Foundation
    import OSLog

    /// One aggregate per poll, identified only by a random ID for this session.
    struct GitHubPollMetrics {
        private static let logger = Logger(subsystem: "io.github.ddupg.Ooblo", category: "GitHubSync")
        private let session = UUID().uuidString
        private var start = ContinuousClock.now
        private var wrote = false
        private(set) var followsWrite = false
        private(set) var pages = 0
        private(set) var bytes = 0
        private(set) var status = 0

        mutating func recordWrite() {
            wrote = true
        }

        mutating func begin() {
            start = .now
            followsWrite = wrote
            pages = 0
            bytes = 0
            status = 0
        }

        mutating func received(statusCode: Int, bodyBytes: Int) {
            pages += 1
            bytes += bodyBytes
            if pages == 1 { status = statusCode }
        }

        mutating func finish(completed: Bool, includingRead: Bool) {
            if completed { wrote = false }
            let elapsed = start.duration(to: .now)
            let summary =
                "session=\(session) all=\(includingRead) afterWrite=\(followsWrite) complete=\(completed) "
                + "firstStatus=\(status) pages=\(pages) bodyBytes=\(bytes) duration=\(elapsed)"
            Self.logger.debug("\(summary, privacy: .public)")
        }
    }
#endif
