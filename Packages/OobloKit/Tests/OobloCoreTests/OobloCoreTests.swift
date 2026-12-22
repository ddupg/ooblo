import OobloCore
import Testing

@Test func bulkReadsAdvanceAccountsIndependentlyAndKeepExactTargets() throws {
    var store = NotificationStore()
    var targets = Set<ReadTarget>()
    for name in ["A", "B"] {
        let account = StubProvider.account(name)
        let registration = store.register(account, provider: StubProvider.grouped)
        let items = (0..<(name == "A" ? 3 : 1)).map { StubProvider.item(String($0), account: account) }
        let snapshot = try StubProvider.snapshot(account, items)
        store.apply(NotificationSyncResult(update: .snapshot(snapshot)), to: registration)
        targets.formUnion(items.compactMap { store.readTarget(for: $0.id) })
    }
    var batch = ReadBatch(targets)
    let first = batch.nextRound()
    #expect(Set(first.map(\.id.accountID)).count == 2)
    #expect(batch.remaining == 2)
    let second = batch.nextRound()
    let third = batch.nextRound()
    #expect(second.count == 1 && third.count == 1)
    #expect(first.union(second).union(third) == targets)
    #expect(batch.nextRound().isEmpty)
}

@Test func groupingUsesOnlyTheLocalSnapshot() async throws {
    let accountA = StubProvider.account("a")
    let accountB = StubProvider.account("b")
    let accountC = StubProvider.account("a", provider: StubProvider.ungrouped)
    let itemA = StubProvider.item("1", account: accountA, time: 2)
    let itemB = StubProvider.item("1", account: accountB, time: 3, reason: .reviewRequested)
    let itemC = StubProvider.item("1", account: accountC, time: 1, memberships: [:])
    let sessions = try [
        StubProvider.session(accountA, [itemA]),
        StubProvider.session(accountB, [itemB]),
        StubProvider.session(accountC, [itemC], provider: StubProvider.ungrouped),
    ]
    var store = NotificationStore()
    for session in sessions {
        let registration = store.register(session.account, provider: session.provider)
        let result = await session.sync(validator: nil)
        #expect(store.apply(result, to: registration) == true)
    }

    let defaultView = store.inbox()
    #expect(
        defaultView.groups.map(\.id) == [
            .dimension(account: accountB.id, dimension: "project", group: "shared"),
            .dimension(account: accountA.id, dimension: "project", group: "shared"),
            .timeline(.all),
        ])
    #expect(store.inbox(grouping: .timeline).groups.first?.notificationIDs == [itemB.id, itemA.id, itemC.id])
    let sourceScope = InboxScope.provider(StubProvider.grouped.id)
    let project = GroupingMode.dimension(provider: StubProvider.grouped.id, id: "project")
    let team = GroupingMode.dimension(provider: StubProvider.grouped.id, id: "team")
    #expect(
        store.inbox(in: sourceScope, grouping: team).groups.map(\.id) == [
            .dimension(account: accountB.id, dimension: "team", group: "shared"),
            .dimension(account: accountA.id, dimension: "team", group: "shared"),
        ])
    expectGroupingModes(
        store, in: .all, ids: [itemA.id, itemB.id, itemC.id], modes: [.default, .timeline, .account, .provider])
    expectGroupingModes(
        store, in: sourceScope, ids: [itemA.id, itemB.id], modes: [.default, .timeline, .account, team, project])
    expectGroupingModes(store, in: .account(accountB.id), ids: [itemB.id], modes: [.default, .timeline, team, project])
    expectGroupingModes(store, in: .account(accountC.id), ids: [itemC.id], modes: [.default, .timeline])
    for scope in [InboxScope.all, .account(accountC.id)] {
        let fallback = store.inbox(in: scope, grouping: team)
        #expect(fallback.mode == .default)
        #expect(fallback.groups.map(\.id) == store.inbox(in: scope).groups.map(\.id))
    }
    for session in sessions {
        #expect(await session.syncCalls == 1)
        #expect(await session.operationCalls == 0)
    }
}

private func expectGroupingModes(
    _ store: NotificationStore, in scope: InboxScope, ids: [NotificationID], modes: [GroupingMode]
) {
    #expect(store.inbox(in: scope).availableModes == modes)
    for mode in modes {
        let groups = store.inbox(in: scope, grouping: mode).groups
        let displayed = groups.flatMap(\.notificationIDs)
        #expect(displayed.count == ids.count)
        #expect(Set(displayed) == Set(ids))
        #expect(groups.map(\.unreadCount).reduce(0, +) == ids.count)
        #expect(Set(groups.map(\.id)).count == groups.count)
        for group in groups {
            switch mode {
            case .account:
                #expect(group.notificationIDs.allSatisfy { group.id == .account($0.accountID) })
            case .provider:
                #expect(group.notificationIDs.allSatisfy { group.id == .provider($0.accountID.providerID) })
            default:
                break
            }
        }
    }
}

@Test func sharedPullRequestKeepsIndependentReadState() async throws {
    let accountA = StubProvider.account("a")
    let accountB = StubProvider.account("b")
    let itemA = StubProvider.item("shared-thread", account: accountA)
    let itemB = StubProvider.item("shared-thread", account: accountB, reason: .reviewRequested)
    let session = try StubProvider.session(accountA, [itemA])
    var store = NotificationStore()
    let registrationA = store.register(accountA, provider: StubProvider.grouped)
    let registrationB = store.register(accountB, provider: StubProvider.grouped)
    let update = await session.sync(validator: nil)
    #expect(store.apply(update, to: registrationA) == true)
    #expect(
        store.apply(try .init(update: .snapshot(StubProvider.snapshot(accountB, [itemB]))), to: registrationB) == true)
    #expect(store.unreadSummary().total == 2)
    #expect(store.unreadSummary().mentions == 1)
    #expect(store.unreadSummary().reviewRequests == 1)
    #expect(store.unreadSummary(in: .account(accountA.id)).reviewRequests == 0)
    #expect(store.unreadSummary(in: .account(accountB.id)).mentions == 0)
    #expect(store.inbox(reason: .mention).groups.flatMap(\.notificationIDs) == [itemA.id])
    #expect(store.inbox(in: .account(accountB.id), reason: .mention).groups.isEmpty)
    let source = InboxScope.provider(StubProvider.grouped.id)
    #expect(store.inbox(in: source, reason: .reviewRequested).groups.flatMap(\.notificationIDs) == [itemB.id])
    #expect(store.inbox().groups.map(\.descriptor?.title) == ["Shared", "Shared"])
    #expect(Set(store.inbox().groups.map(\.id)).count == 2)

    let results = await session.perform(.markRead, on: [itemA.id, itemB.id])
    #expect(throws: ProviderSessionError.wrongAccount) { try results[itemB.id]?.get() }
    #expect(store.applyMarkReadResults(results, to: registrationA) == true)
    #expect(store.applyMarkReadResults([itemA.id: .success(()), itemB.id: .success(())], to: registrationA) == true)
    #expect(store.notification(itemA.id)?.isUnread == false)
    #expect(store.notification(itemB.id)?.isUnread == true)
    #expect(store.unreadSummary().total == 1)
    #expect(store.unreadSummary(in: .account(accountA.id)).mentions == 0)
    #expect(store.unreadSummary(in: .account(accountB.id)).reviewRequests == 1)
    #expect(store.inbox(readVisibility: InboxReadVisibility()).groups.flatMap(\.notificationIDs) == [itemB.id])
    #expect(Set(store.inbox().groups.flatMap(\.notificationIDs)) == [itemA.id, itemB.id])
}

@Test func usesAccountOverridesAndProviderDefaultsAcrossTheInbox() throws {
    let code = StubProvider.grouped
    let mail = StubProvider.ungrouped
    let feed = ProviderDefinition(id: ProviderID("feed"), name: "Feed")
    let work = StubProvider.account("shared", provider: code)
    let personal = StubProvider.account("personal", provider: code)
    let mailbox = StubProvider.account("shared", provider: mail)
    let feedAccount = StubProvider.account("shared", provider: feed)
    let workUnread = StubProvider.item("unread", account: work)
    let workRead = StubProvider.item("read", account: work, unread: false)
    let personalRead = StubProvider.item("read", account: personal, unread: false)
    let mailRead = StubProvider.item("read", account: mailbox, unread: false)
    let feedItem = StubProvider.item("read", account: feedAccount, unread: false)
    var store = NotificationStore()
    for (provider, account, items) in [
        (code, work, [workUnread, workRead]), (code, personal, [personalRead]),
        (mail, mailbox, [mailRead]), (feed, feedAccount, [feedItem]),
    ] {
        let registration = store.register(account, provider: provider)
        let snapshot = try StubProvider.snapshot(account, items, provider: provider)
        let applied = store.apply(NotificationSyncResult(update: .snapshot(snapshot)), to: registration)
        #expect(applied)
    }

    var visibility = InboxReadVisibility()
    let initial = store.inbox(readVisibility: visibility).groups.flatMap(\.notificationIDs)
    #expect(Set(initial) == [workUnread.id, feedItem.id])

    visibility.showReadByProvider[mail.id] = true
    visibility.showReadByAccount[personal.id] = true
    let mixed = store.inbox(grouping: .timeline, readVisibility: visibility).groups.flatMap(\.notificationIDs)
    #expect(Set(mixed) == [workUnread.id, personalRead.id, mailRead.id, feedItem.id])
    #expect(store.unreadSummary().total == 1)

    visibility.showReadByProvider[code.id] = true
    visibility.showReadByAccount[personal.id] = false
    let codeView = store.inbox(in: .provider(code.id), reason: .mention, readVisibility: visibility)
    #expect(Set(codeView.groups.flatMap(\.notificationIDs)) == [workUnread.id, workRead.id])
    #expect(store.inbox(in: .account(personal.id), readVisibility: visibility).groups.isEmpty)
    visibility.showReadByAccount[personal.id] = nil
    let personalView = store.inbox(in: .account(personal.id), readVisibility: visibility)
    #expect(personalView.groups.flatMap(\.notificationIDs) == [personalRead.id])
}

@Test func renamingAndMissingMembershipPreserveGroupIdentityAndActions() async throws {
    let account = StubProvider.account("a")
    let shared = StubProvider.item("1", account: account, time: 4)
    let sameName = StubProvider.item("2", account: account, time: 3, memberships: ["project": "separate"])
    let missing = StubProvider.item("3", account: account, time: 2, memberships: [:])
    let dangling = StubProvider.item("4", account: account, time: 1, memberships: ["project": "unknown"])
    let items = [shared, sameName, missing, dangling]
    let initial = try StubProvider.snapshot(account, items)
    let renamed = try StubProvider.snapshot(account, items, projectTitle: "Renamed")
    var store = NotificationStore()
    let registration = store.register(account, provider: StubProvider.grouped)
    #expect(store.apply(.init(update: .snapshot(initial)), to: registration) == true)

    let before = store.inbox().groups
    #expect(before.map(\.descriptor?.title) == ["Shared", "Shared", nil])
    #expect(
        before.map(\.id) == [
            .dimension(account: account.id, dimension: "project", group: "shared"),
            .dimension(account: account.id, dimension: "project", group: "separate"),
            .ungrouped(account: account.id, dimension: "project"),
        ])
    #expect(before.last?.notificationIDs == [missing.id, dangling.id])
    #expect(store.apply(.init(update: .snapshot(renamed)), to: registration) == true)
    let after = store.inbox().groups
    #expect(after.map(\.id) == before.map(\.id))
    #expect(after.map(\.descriptor?.title) == ["Renamed", "Shared", nil])
    #expect(store.notification(missing.id)?.actions == [.markRead])
    #expect(store.notification(missing.id)?.link == missing.link)
    let session = StubProviderSession(account: account, provider: StubProvider.grouped, snapshot: renamed)
    var result = await session.perform(.markRead, on: [missing.id])
    result[dangling.id] = .failure(ProviderSessionError.rateLimited(retryAt: nil))
    #expect(store.applyMarkReadResults(result, to: registration) == true)
    #expect(store.inbox().groups.last?.unreadCount == 1)
    #expect(store.inbox(reason: .mention).groups.last?.notificationIDs == [missing.id, dangling.id])
}

@Test func snapshotsDeduplicateReplaceAndKeepUnchangedState() throws {
    let accountA = StubProvider.account("a")
    let accountB = StubProvider.account("b")
    let earlier = StubProvider.item("1", account: accountA, time: 1)
    let latest = StubProvider.item("1", account: accountA, time: 2, reason: .reviewRequested)
    let removed = StubProvider.item("2", account: accountA, reason: .other("updated"), unread: false)
    let foreign = StubProvider.item("1", account: accountB)
    let snapshot = try StubProvider.snapshot(accountA, [latest, earlier, removed])
    #expect(throws: NotificationSnapshot.ValidationError.wrongAccount(foreign.id)) {
        try StubProvider.snapshot(accountA, [latest, foreign])
    }

    var store = NotificationStore()
    let registration = store.register(accountA, provider: StubProvider.grouped)
    #expect(store.apply(.init(update: .snapshot(snapshot)), to: registration) == true)
    #expect(store.inbox(grouping: .timeline).groups.first?.notificationIDs == [latest.id, removed.id])
    #expect(store.notification(latest.id)?.updatedAt == latest.updatedAt)
    #expect(store.unreadSummary().total == 1)
    #expect(store.unreadSummary().mentions == 0)
    #expect(store.unreadSummary().reviewRequests == 1)
    #expect(store.apply(.init(update: .unchanged, pollInterval: .seconds(120)), to: registration) == true)
    #expect(store.unreadSummary().total == 1)
    #expect(
        store.apply(try .init(update: .snapshot(StubProvider.snapshot(accountB, [foreign]))), to: registration) == false
    )
    #expect(store.unreadSummary().total == 1)
    #expect(store.apply(try .init(update: .snapshot(StubProvider.snapshot(accountA, []))), to: registration) == true)
    #expect(store.inbox().groups.isEmpty)
    #expect(store.unreadSummary().total == 0)
}

@Test func removedRegistrationRejectsLateResultsAfterReconnecting() throws {
    let account = StubProvider.account("a")
    let item = StubProvider.item("1", account: account)
    let snapshot = try StubProvider.snapshot(account, [item])
    var store = NotificationStore()
    let old = store.register(account, provider: StubProvider.grouped)
    #expect(store.apply(.init(update: .snapshot(snapshot)), to: old) == true)
    store.removeAccount(account.id)
    #expect(store.unreadSummary().total == 0)
    #expect(store.provider(account.id.providerID) == nil)
    #expect(store.apply(.init(update: .snapshot(snapshot)), to: old) == false)
    let current = store.register(account, provider: StubProvider.grouped)
    #expect(store.apply(.init(update: .snapshot(snapshot)), to: old) == false)
    #expect(store.apply(.init(update: .snapshot(snapshot)), to: current) == true)
    #expect(store.applyMarkReadResults([item.id: .success(())], to: old) == false)
    #expect(store.unreadSummary().total == 1)
}

@Test func presentationRevisionTracksContentChangesOnly() throws {
    var store = NotificationStore()
    let account = StubProvider.account("A")
    let empty = store.revision
    let registration = store.register(account, provider: StubProvider.grouped)
    #expect(store.revision != empty)
    let item = StubProvider.item("1", account: account)
    let snapshot = try StubProvider.snapshot(account, [item])
    let registered = store.revision
    store.apply(NotificationSyncResult(update: .snapshot(snapshot)), to: registration)
    let loaded = store.revision
    #expect(registered != loaded)
    store.apply(NotificationSyncResult(update: .unchanged), to: registration)
    store.applyMarkReadResults([item.id: .failure(MarkReadError.offline)], to: registration)
    #expect(store.revision == loaded)
    store.applyMarkReadResults([item.id: .success(())], to: registration)
    let marked = store.revision
    #expect(marked != loaded)
    store.removeAccount(account.id)
    #expect(store.revision != marked)
}
