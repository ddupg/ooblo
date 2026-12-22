import Foundation
import Observation
import OobloCore

struct ConfigurationFile {
    let url: URL

    static func location(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        let root =
            environment["XDG_CONFIG_HOME"].flatMap {
                $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil
            } ?? home.appendingPathComponent(".config")
        return root.appendingPathComponent("ooblo/config.json")
    }

    func load(migrating defaults: UserDefaults) throws -> Configuration {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return try migrate(defaults)
        }
        return try JSONDecoder().decode(Configuration.self, from: data)
    }

    private func migrate(_ defaults: UserDefaults) throws -> Configuration {
        var value = Configuration()
        let alertsKey = "SystemNotificationsEnabled"
        let inboxKey = "InboxReadVisibility"
        guard defaults.object(forKey: alertsKey) != nil || defaults.object(forKey: inboxKey) != nil else {
            return value
        }
        if let raw = defaults.object(forKey: alertsKey) {
            guard let enabled = raw as? Bool else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: [], debugDescription: "Invalid legacy SystemNotificationsEnabled preference."))
            }
            value.notificationsEnabled = enabled
        }
        if defaults.object(forKey: inboxKey) != nil {
            value.readVisibility = try JSONDecoder().decode(
                InboxReadVisibility.self, from: defaults.data(forKey: inboxKey) ?? Data())
        }
        try save(value)
        defaults.removeObject(forKey: alertsKey)
        defaults.removeObject(forKey: inboxKey)
        return value
    }

    func save(_ value: Configuration) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        _ = try JSONDecoder().decode(Configuration.self, from: data)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

@MainActor @Observable
final class Preferences {
    private let file: ConfigurationFile?
    private(set) var value = Configuration()
    private(set) var problem: String?

    init(file: ConfigurationFile?, defaults: UserDefaults = .standard) {
        do {
            if let file { value = try file.load(migrating: defaults) }
            self.file = file
        } catch {
            self.file = nil
            problem =
                "Cannot load \(file?.url.path ?? "configuration"). \(Self.message(error)) Fix the file and restart Ooblo."
        }
    }

    private static func message(_ error: Error) -> String {
        let context: DecodingError.Context
        switch error {
        case DecodingError.dataCorrupted(let detail), DecodingError.typeMismatch(_, let detail),
            DecodingError.valueNotFound(_, let detail), DecodingError.keyNotFound(_, let detail):
            context = detail
        default: return error.localizedDescription
        }
        return (context.codingPath.map(\.stringValue) + [context.debugDescription]).joined(separator: ". ")
    }

    var readVisibility: InboxReadVisibility {
        get { value.readVisibility }
        set { update { $0.readVisibility = newValue } }
    }

    var notificationsEnabled: Bool {
        get { value.notificationsEnabled }
        set { update { $0.notificationsEnabled = newValue } }
    }

    @discardableResult
    func update(_ change: (inout Configuration) -> Void) -> Bool {
        guard let file else { return false }
        var next = value
        change(&next)
        guard next != value else { return true }
        do {
            try file.save(next)
            value = next
            problem = nil
            return true
        } catch {
            problem = "Cannot save \(file.url.path). \(error.localizedDescription)"
            return false
        }
    }
}
