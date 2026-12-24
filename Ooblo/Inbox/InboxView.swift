import OobloCore
import SwiftUI

struct InboxView: View {
    enum SettingsRequest { case preferences, addAccount }

    @Environment(\.locale) private var locale
    @State private var projection = InboxProjection()
    @State private var data: InboxData
    @State private var scope = InboxScope.all
    @State private var filter = Filter.all
    @State private var grouping = GroupingMode.default
    @State private var collapsed: Set<NotificationGroup.ID> = []
    @State private var reading = InboxReadState()
    @State private var isConfirming = false

    #if OOBLO_BENCHMARK
        var snapshotRendered: (() -> Void)?
    #endif

    @State private var alertUnavailable = false
    private let navigation: InboxNavigation?
    private let size: CGSize
    private let inboxPreferences: Preferences?
    private let updates: (() async -> AsyncStream<InboxData>)?
    private let refresh: ((InboxScope) -> Void)?
    private let openSettings: ((SettingsRequest) -> Void)?
    private let markRead: InboxReadState.Submit?
    private let markScopeRead: InboxReadState.SubmitScope?
    private let resolveLink: ((NotificationID) async throws -> URL)?
    private let resolveInboxDetail: ((NotificationID, String) async throws -> String?)?

    init(
        size: CGSize,
        navigation: InboxNavigation? = nil,
        data: InboxData = InboxData(store: NotificationStore()),
        inboxPreferences: Preferences? = nil,
        updates: (() async -> AsyncStream<InboxData>)? = nil,
        refresh: ((InboxScope) -> Void)? = nil,
        openSettings: ((SettingsRequest) -> Void)? = nil,
        markRead: InboxReadState.Submit? = nil,
        markScopeRead: InboxReadState.SubmitScope? = nil,
        resolveLink: ((NotificationID) async throws -> URL)? = nil,
        resolveInboxDetail: ((NotificationID, String) async throws -> String?)? = nil
    ) {
        self.size = size
        self.navigation = navigation
        _data = State(initialValue: data)
        self.inboxPreferences = inboxPreferences
        self.updates = updates
        self.refresh = refresh
        self.openSettings = openSettings
        self.markRead = markRead
        self.markScopeRead = markScopeRead
        self.resolveLink = resolveLink
        self.resolveInboxDetail = resolveInboxDetail
    }

    private var store: NotificationStore { data.store }

    private var inboxPresentation: InboxPresentation {
        projection.presentation(
            for: store, scope: scope, reason: filter.reason, mode: grouping,
            visibility: inboxPreferences?.readVisibility)
    }

    var body: some View {
        let accounts = sortedAccounts
        let presentation = inboxPresentation
        let selected = eligibleReadIDs(reading.selected)
        let retry = eligibleReadIDs(reading.failed)
        let canSubmit = markRead != nil && data.sync?.isOnline != false && !reading.isSubmitting
        let receiveRead: ((Set<ReadTarget>) -> Void)? = markRead == nil ? nil : { submitRead($0) }
        return VStack(spacing: 10) {
            toolbar(accounts: accounts, presentation: presentation)
            if alertUnavailable {
                HStack {
                    Text("Couldn’t open this notification. Check the inbox for updates.").font(.caption)
                    Button("Dismiss") { alertUnavailable = false }.buttonStyle(.plain)
                }
            }
            if !accounts.isEmpty {
                filters(summary: store.unreadSummary(in: scope))
            }
            if presentation.groups.isEmpty {
                emptyState(hasAccounts: !accounts.isEmpty)
            } else {
                InboxRows(
                    store: store, presentation: presentation,
                    showAccounts: accounts.count > 1 && !hasSingleAccountScope,
                    collapsed: $collapsed, reading: reading, readEnabled: canSubmit,
                    submitRead: receiveRead,
                    markReadOnOpen: markRead,
                    confirmRead: confirmRead,
                    resolveLink: resolveLink, resolveInboxDetail: resolveInboxDetail,
                    isOnline: data.sync?.isOnline != false)
            }
            Divider()
            if let receiveRead, presentation.canMarkRead || reading.isSubmitting || !reading.feedback.isEmpty {
                InboxReadFooter(
                    state: reading, syncStatus: data.syncStatus(in: scope, locale: locale), selected: selected,
                    retry: retry, names: accountNames, canSelect: presentation.canMarkRead, canSubmit: canSubmit,
                    onSubmit: receiveRead)
            } else {
                footer
            }
        }
        .padding(12)
        .onChange(of: navigation?.request, initial: true) { applyNavigation() }
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: scope) {
            cancelReadSelection()
            reading.clearFeedback()
        }
        .onChange(of: filter) { cancelReadSelection() }
        .confirmationDialog(
            "Mark notifications as read?", isPresented: $isConfirming, titleVisibility: .visible,
            presenting: reading.confirmation
        ) { confirmation in
            Button("Mark as read") {
                switch confirmation {
                case .notifications(let targets): submitRead(targets)
                case .scope(let target, _):
                    if let markScopeRead {
                        reading.submit(target, through: Date(), names: accountNames, using: markScopeRead)
                    }
                }
            }
            Button("Cancel", role: .cancel) { reading.confirmation = nil }
        } message: { confirmation in
            Text(confirmation.message)
        }
        #if OOBLO_BENCHMARK
            .onChange(of: data.sync != nil) { _, ready in
                if ready { snapshotRendered?() }
            }
        #endif
        .task {
            guard let updates else { return }
            for await value in await updates() {
                update(value)
            }
        }
    }

    private var sortedAccounts: [NotificationAccount] {
        store.accounts.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            if order != .orderedSame { return order == .orderedAscending }
            return ($0.id.providerID.rawValue, $0.id.stableID) < ($1.id.providerID.rawValue, $1.id.stableID)
        }
    }

    private var hasSingleAccountScope: Bool {
        if case .account = scope { return true }
        if case .provider(let id) = scope { return store.accounts.filter { $0.id.providerID == id }.count == 1 }
        return false
    }

    private var footer: some View {
        HStack {
            Text(data.syncStatus(in: scope, locale: locale))
                .foregroundStyle(.secondary)
                .font(.caption)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 24)
    }

    private func applyNavigation() {
        guard data.sync != nil, let request = navigation?.request else { return }
        navigation?.request = nil
        let account = request.account.flatMap { store.account($0) }
        scope = account.map { .account($0.id) } ?? .all
        filter = .all
        grouping = .default
        collapsed.removeAll()
        reading.cancelSelection()
        isConfirming = false
        alertUnavailable = request.unavailable || account == nil
    }

    private func normalizeQuery() {
        if let reason = filter.reason, !store.filterReasons(in: scope).contains(reason) { filter = .all }
        grouping = inboxPresentation.mode
    }

    private func update(_ value: InboxData) {
        data = value
        applyNavigation()
        switch scope {
        case .provider(let id) where store.provider(id) == nil:
            scope = .all
        case .account(let id) where store.account(id) == nil:
            scope = .all
        default:
            if store.accounts.count <= 1 { scope = .all }
        }
        normalizeQuery()
        if !inboxPresentation.canMarkRead { reading.cancelSelection() }
        let activeAccounts = Set(store.accounts.map(\.id))
        collapsed = collapsed.filter { identity in
            switch identity {
            case .account(let id), .dimension(let id, _, _), .ungrouped(let id, _): activeAccounts.contains(id)
            case .provider(let id): store.provider(id) != nil
            case .timeline: false
            }
        }
    }
}

extension InboxView {
    private var accountNames: [AccountID: String] {
        Dictionary(uniqueKeysWithValues: store.accounts.map { ($0.id, store.displayName(for: $0.id) ?? $0.name) })
    }

    private func eligibleReadIDs(_ ids: Set<ReadTarget>) -> Set<ReadTarget> {
        // Eligible targets are unread, so the read-visibility preference cannot hide them.
        ids.filter { target in
            let id = target.id
            guard store.readTarget(for: id) == target else { return false }
            if let reason = filter.reason, store.notification(id)?.reason != reason { return false }
            switch scope {
            case .all: return true
            case .account(let account): return id.accountID == account
            case .provider(let provider): return id.accountID.providerID == provider
            }
        }
    }

    private func submitRead(_ ids: Set<ReadTarget>) {
        guard let markRead else { return }
        reading.submit(eligibleReadIDs(ids), names: accountNames, using: markRead)
    }

    private func cancelReadSelection() {
        reading.cancelSelection()
        reading.confirmation = nil
        isConfirming = false
    }

    private func confirmRead(_ group: NotificationGroup) {
        let scope = filter == .all && markScopeRead != nil ? store.scopedReadTarget(for: group.id) : nil
        if let scope, let name = store.displayName(for: scope.scope.accountID) {
            let message =
                group.descriptor.map { "All notifications in \($0.title) for \(name) up to now" }
                ?? "All notifications for \(name) up to now"
            reading.confirmation = .scope(scope, message: message)
        } else {
            let targets = eligibleReadIDs(Set(group.notificationIDs.compactMap(store.readTarget)))
            guard !targets.isEmpty else { return }
            reading.confirmation = .notifications(targets)
        }
        isConfirming = true
    }

    private func toolbar(accounts: [NotificationAccount], presentation: InboxPresentation) -> some View {
        HStack(spacing: 12) {
            if accounts.count > 1 {
                scopeMenu(accounts)
            } else {
                Text("ooblo")
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .accessibilityLabel("Ooblo")
            }
            Spacer(minLength: 0)
            if !accounts.isEmpty {
                InboxGroupingMenu(store: store, presentation: presentation, grouping: $grouping)
                Button {
                    reading.clearFeedback()
                    refresh?(scope)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(refresh == nil || data.sync?.isOnline == false)
                .accessibilityLabel("Refresh")
                .help("Refresh")
            }
            if let openSettings {
                Button {
                    openSettings(.preferences)
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Settings")
                .help("Settings")
            } else {
                Menu {
                    Button("Quit Ooblo") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Ooblo menu")
            }
        }
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 4)
        .frame(height: 32)
    }

    private func scopeMenu(_ accounts: [NotificationAccount]) -> some View {
        let providers = Set(accounts.map { $0.id.providerID }).sorted { $0.rawValue < $1.rawValue }
        return Menu {
            scopeButton("All accounts", target: .all)
            Divider()
            ForEach(providers, id: \.self) { provider in
                let name = store.provider(provider)?.name ?? provider.rawValue
                Section(name) {
                    if providers.count > 1 { scopeButton(name, target: .provider(provider)) }
                    ForEach(accounts.filter { $0.id.providerID == provider }) { account in
                        scopeButton(store.displayName(for: account.id) ?? account.name, target: .account(account.id))
                    }
                }
            }
            if let openSettings {
                Divider()
                Button("Add account…") { openSettings(.addAccount) }
            }
        } label: {
            Label(scopeTitle, systemImage: "tray")
                .font(.system(size: 16, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Account scope")
    }

    private func scopeButton(_ title: String, target: InboxScope) -> some View {
        let label = store.supportsReadStatus(in: target) ? "\(title)  \(store.unreadSummary(in: target).total)" : title
        return Button {
            scope = target
            normalizeQuery()
        } label: {
            if scope == target {
                Label(label, systemImage: "checkmark")
            } else {
                Text(label)
            }
        }
    }

    private var scopeTitle: String {
        switch scope {
        case .all: "All accounts"
        case .provider(let id): store.provider(id)?.name ?? "All accounts"
        case .account(let id): store.displayName(for: id) ?? "All accounts"
        }
    }

    @ViewBuilder
    private func filters(summary: UnreadSummary) -> some View {
        let reasons = store.filterReasons(in: scope)
        let showCounts = store.supportsReadStatus(in: scope)
        if !reasons.isEmpty {
            Picker("Notification filter", selection: $filter) {
                ForEach(Filter.allCases.filter { $0.reason.map(reasons.contains) ?? true }) { filter in
                    Text(showCounts ? "\(filter.rawValue)  \(filter.count(in: summary))" : filter.rawValue).tag(filter)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.large)
        }
    }

    private func emptyState(hasAccounts: Bool) -> some View {
        VStack(spacing: 9) {
            Image(systemName: hasAccounts ? "tray" : "person.crop.circle.badge.plus")
                .font(.system(size: 27))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(hasAccounts ? "No notifications" : "No accounts connected")
                .font(.headline)
            if !hasAccounts, let openSettings {
                Button("Connect an account") { openSettings(.addAccount) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
