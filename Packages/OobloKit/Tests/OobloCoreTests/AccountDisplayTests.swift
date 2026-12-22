import OobloCore
import Testing

@Test func disambiguateNamesOnlyWhileAccountsCollide() {
    let first = ProviderDefinition(id: ProviderID("a"), name: "First")
    let second = ProviderDefinition(id: ProviderID("b"), name: "Second")
    let work = AccountID(providerID: first.id, stableID: "1")
    let home = AccountID(providerID: second.id, stableID: "1")
    let team = AccountID(providerID: first.id, stableID: "2")
    var store = NotificationStore()
    store.register(NotificationAccount(id: work, name: "Sam"), provider: first)
    #expect(store.displayName(for: work) == "Sam")
    store.register(NotificationAccount(id: home, name: "Sam"), provider: second)
    #expect(store.displayName(for: work) == "Sam · First")
    #expect(store.displayName(for: home) == "Sam · Second")
    store.register(NotificationAccount(id: team, name: "Sam"), provider: first)
    #expect(store.displayName(for: team) == "Sam · First · 2")
    #expect(store.displayName(for: work) == "Sam · First · 1")
    store.removeAccount(home)
    store.removeAccount(team)
    #expect(store.displayName(for: work) == "Sam")
    #expect(store.displayName(for: home) == nil)
}
