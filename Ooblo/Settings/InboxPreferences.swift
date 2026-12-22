import Foundation
import Observation
import OobloCore

@Observable @MainActor
final class InboxPreferences {
    private static let visibilityKey = "InboxReadVisibility"
    private let preferences: UserDefaults

    var readVisibility: InboxReadVisibility {
        didSet {
            if let data = try? JSONEncoder().encode(readVisibility) {
                preferences.set(data, forKey: Self.visibilityKey)
            }
        }
    }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        readVisibility =
            preferences.data(forKey: Self.visibilityKey)
            .flatMap { try? JSONDecoder().decode(InboxReadVisibility.self, from: $0) } ?? InboxReadVisibility()
    }
}
