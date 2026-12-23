import Observation
import OobloCore

@MainActor @Observable
final class SettingsNavigation {
    enum Page: String, CaseIterable {
        case accounts = "Accounts"
        case inbox = "Inbox"
        case notifications = "Notifications"
        case integrations = "Integrations"

        var symbol: String {
            switch self {
            case .accounts: "person.crop.circle"
            case .inbox: "tray"
            case .notifications: "bell"
            case .integrations: "arrow.triangle.branch"
            }
        }
    }

    enum Editor: Hashable {
        case add(ProviderID)
        case reconnect(AccountID)

        var providerID: ProviderID {
            switch self {
            case .add(let id): id
            case .reconnect(let id): id.providerID
            }
        }
    }

    var page = Page.accounts {
        didSet {
            if page != .accounts { editor = nil }
        }
    }
    var editor: Editor?

    func addAccount(from providers: [TokenProvider]) {
        page = .accounts
        editor = providers.count == 1 ? providers.first.map { .add($0.id) } : nil
    }
}
