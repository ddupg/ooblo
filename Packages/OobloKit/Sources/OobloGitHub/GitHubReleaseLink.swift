import Foundation

struct GitHubReleaseLink {
    private let repository: [String]

    init?(endpoint: URL) {
        let path = endpoint.pathComponents
        guard Self.isHTTPS(endpoint, host: "api.github.com"), path.count == 6,
            path[1] == "repos", path[4] == "releases", GitHubNotification.isNumericID(path[5])
        else { return nil }
        let repository = Array(path[2...3])
        guard repository.allSatisfy({ $0 != "." && $0 != ".." && $0.wholeMatch(of: /[a-zA-Z0-9_.-]+/) != nil })
        else { return nil }
        self.repository = repository.map { $0.lowercased() }
    }

    func matchesRepository(_ url: URL) -> Bool {
        url.pathComponents.dropFirst().prefix(2).map { $0.lowercased() } == repository
    }

    func webURL(from data: Data) throws -> URL {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let url = try decoder.decode(Response.self, from: data).htmlUrl
        let path = url.pathComponents
        guard Self.isHTTPS(url, host: "github.com"), path.count >= 6,
            matchesRepository(url), path[3] == "releases", path[4] == "tag"
        else { throw GitHubError.invalidResponse }
        return url
    }

    private static func isHTTPS(_ url: URL, host: String) -> Bool {
        url.scheme == "https" && url.host == host && url.port == nil && url.user == nil
            && url.password == nil && url.query == nil && url.fragment == nil
    }

    private struct Response: Decodable {
        let htmlUrl: URL
    }
}
