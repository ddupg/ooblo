import Foundation
import OobloCore
import Testing

@testable import OobloGitHub

actor HTTPStub {
    struct Reply: Sendable {
        let status: Int
        var headers: [String: String] = [:]
        var body = ""
        var delay: Duration?
    }

    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Reply]) {
        self.replies = replies
    }

    nonisolated var transport: GitHubClient.Transport {
        { try await self.send($0) }
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let reply = try #require(replies.first)
        replies.removeFirst()
        if let delay = reply.delay {
            // Return a response even after cancellation to exercise the caller's cancellation fence.
            try? await Task.sleep(for: delay)
        }
        let url = try #require(request.url)
        return (
            Data(reply.body.utf8),
            try #require(
                HTTPURLResponse(
                    url: url, statusCode: reply.status, httpVersion: nil,
                    headerFields: reply.headers))
        )
    }
}

func user(_ id: Int = 10, login: String = "octocat", scopes: String = "notifications") -> HTTPStub.Reply {
    HTTPStub.Reply(status: 200, headers: ["X-OAuth-Scopes": scopes], body: #"{"id":\#(id),"login":"\#(login)"}"#)
}
