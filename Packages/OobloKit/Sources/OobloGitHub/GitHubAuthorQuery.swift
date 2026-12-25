import Foundation
import OobloCore

struct GitHubAuthorQuery {
    let body: Data
    private let keys: [String]

    init(keys: [String]) throws {
        self.keys = keys
        var parameters: [String] = []
        var selections: [String] = []
        var variables: [String: String] = [:]
        for (index, key) in keys.enumerated() {
            guard let endpoint = URL(string: key),
                GitHubNotificationLink(endpoint: endpoint, kind: .issue) != nil
                    || GitHubNotificationLink(endpoint: endpoint, kind: .pullRequest) != nil,
                let number = endpoint.pathComponents.last.flatMap(Int32.init), number > 0
            else { throw GitHubError.invalidResponse }

            let path = endpoint.pathComponents
            let field = path[4] == "pulls" ? "pullRequest" : "issue"
            parameters += ["$owner\(index): String!", "$repo\(index): String!"]
            variables["owner\(index)"] = path[2]
            variables["repo\(index)"] = path[3]
            selections.append(
                "item\(index): repository(owner: $owner\(index), name: $repo\(index)) { "
                    + "subject: \(field)(number: \(number)) { author { login } } }")
        }
        let query = "query InboxAuthors(\(parameters.joined(separator: ", "))) { \(selections.joined(separator: " ")) }"
        body = try JSONEncoder().encode(Request(query: query, variables: variables))
    }

    func authors(from data: Data, response: HTTPURLResponse) throws -> [String: String] {
        let result = try JSONDecoder().decode(Response.self, from: data)
        if result.errors?.contains(where: { $0.type == "RATE_LIMITED" }) == true {
            let retryAt = response.value(forHTTPHeaderField: "X-RateLimit-Reset")
                .flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
            throw ProviderSessionError.rateLimited(retryAt: retryAt)
        }
        // GitHub may return partial data when a repository or subject is unavailable.
        guard let repositories = result.data else { throw GitHubError.invalidResponse }
        var authors: [String: String] = [:]
        for (index, key) in keys.enumerated() {
            if let repository = repositories["item\(index)"] ?? nil, let login = repository.subject?.author?.login {
                authors[key] = "@\(login)"
            }
        }
        return authors
    }

    private struct Request: Encodable {
        let query: String
        let variables: [String: String]
    }

    private struct Response: Decodable {
        let data: [String: Repository?]?
        let errors: [GraphQLError]?
    }

    private struct GraphQLError: Decodable {
        let type: String?
    }

    private struct Repository: Decodable {
        let subject: Subject?
    }

    private struct Subject: Decodable {
        let author: Author?
    }

    private struct Author: Decodable {
        let login: String
    }
}
