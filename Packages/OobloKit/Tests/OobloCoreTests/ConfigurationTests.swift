import Foundation
import OobloCore
import Testing

private let examples = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("examples")

@Test func configurationContract() throws {
    let decoder = JSONDecoder()
    let sample = try decoder.decode(
        Configuration.self, from: Data(contentsOf: examples.appendingPathComponent("config.json")))
    let provider = ProviderID("github")
    #expect(sample.notificationsEnabled)
    #expect(!sample.readVisibility.showsRead(for: AccountID(providerID: provider, stableID: "123")))
    #expect(sample.readVisibility.showsRead(for: AccountID(providerID: provider, stableID: "456")))
    let encoded = try JSONEncoder().encode(sample)
    #expect(try decoder.decode(Configuration.self, from: encoded) == sample)
    let minimal = try Data(contentsOf: examples.appendingPathComponent("fixtures/minimal.json"))
    #expect(try decoder.decode(Configuration.self, from: minimal) == Configuration())
}

@Test(arguments: ["future", "override", "unknown", "endpoint"])
func invalidConfiguration(_ name: String) throws {
    let data = try Data(contentsOf: examples.appendingPathComponent("fixtures/invalid-\(name).json"))
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(Configuration.self, from: data) }
}
