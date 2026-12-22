import Foundation
import OobloCore
import OobloGitHub

extension TokenProvider {
    static var github: TokenProvider {
        TokenProvider(
            definition: GitHubSession.definition,
            credentials: KeychainCredentials(
                service: "io.github.ddupg.Ooblo.github", providerID: GitHubSession.definition.id),
            fieldLabel: "Classic personal access token",
            help: (
                "Create a GitHub token with the notifications scope",
                URL(string: "https://github.com/settings/tokens/new?scopes=notifications")!
            ),
            authenticate: { try await GitHubSession.authenticate(token: $0) },
            restore: { try GitHubSession.restore($0, token: $1) },
            sample: GitHubSession.exampleActivity,
            connectionProblem: { error in
                switch error {
                case GitHubError.missingNotificationsScope:
                    "Use a classic GitHub token with the notifications scope."
                case ProviderSessionError.authenticationRequired:
                    "GitHub rejected this token. Check that it is valid and current."
                case ProviderSessionError.rateLimited:
                    "GitHub has limited requests. Try again after the rate limit resets."
                default:
                    "Ooblo could not connect to GitHub. Check the connection and try again."
                }
            })
    }
}
