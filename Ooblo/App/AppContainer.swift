import AppKit
import OobloCore
import SwiftUI

@MainActor
final class AppContainer: NSObject, NSWindowDelegate {
    private let coordinator: NotificationCoordinator
    private let integrations: IntegrationSettings
    private let settings: AccountSettings
    private let inboxPreferences: Preferences
    private let notifications: SystemNotifications
    private let navigation = InboxNavigation()
    private var alertTask: Task<Void, Never>?
    private var menuBar: MenuBarController?
    private var events: SystemSyncEvents?
    private var overviewTask: Task<Void, Never>?
    private var restoreTask: Task<Void, Never>?
    private var settingsWindow: NSWindow?
    private weak var settingsNavigation: SettingsNavigation?
    private var refreshSequence: UInt64 = 0
    private var mentionSequence: UInt64 = 0

    override init() {
        let preferences = Preferences(file: ConfigurationFile(url: ConfigurationFile.location()))
        inboxPreferences = preferences
        let secrets = WebhookSecrets()
        let delivery = WebhookDelivery { id, body in
            let endpoint = try await secrets.load(id)
            return try await WebhookClient.post(to: endpoint, body: body)
        }
        let notifications = SystemNotifications(preferences: preferences)
        self.notifications = notifications
        coordinator = NotificationCoordinator(initiallyOnline: false) { account, activity in
            await notifications.deliver(for: account, activity: activity)
        }
        settings = AccountSettings(coordinator: coordinator, providers: [.github])
        integrations = IntegrationSettings(
            preferences: preferences, providers: settings.providers, coordinator: coordinator, secrets: secrets,
            delivery: delivery)
        super.init()
    }

    func start() {
        menuBar = MenuBarController { [weak self] size in
            guard let self else { return NSViewController() }
            return NSHostingController(rootView: makeInbox(size: size))
        }
        overviewTask = Task { [weak self, coordinator] in
            for await _ in await coordinator.changes() {
                guard let self else { return }
                await updateMenuBar(await coordinator.overview())
            }
        }
        restoreTask = Task { [settings, coordinator, inboxPreferences, integrations] in
            await integrations.apply()
            await coordinator.setReadVisibility(inboxPreferences.readVisibility)
            await settings.restore()
        }
    }

    func openAlert(_ payload: Data) {
        alertTask?.cancel()
        alertTask = Task { [weak self, restoreTask, coordinator] in
            await restoreTask?.value
            guard !Task.isCancelled, let self else { return }
            let alert = try? JSONDecoder().decode(NotificationAlert.self, from: payload)
            let destination: NotificationAlert.Destination
            if let alert {
                destination = await coordinator.destination(for: alert)
            } else {
                destination = .unavailable(nil)
            }
            guard !Task.isCancelled else { return }
            switch destination {
            case .open(let url, let target):
                if NSWorkspace.shared.open(url) {
                    if let target { _ = await coordinator.markRead([target]) }
                    return
                }
                navigation.show(alert?.accountID, unavailable: true)
            case .inbox(let id):
                navigation.show(id, unavailable: false)
            case .unavailable(let id):
                navigation.show(id, unavailable: true)
            }
            menuBar?.showPopover()
        }
    }

    func stop() {
        alertTask?.cancel()
        alertTask = nil
        overviewTask?.cancel()
        overviewTask = nil
        restoreTask?.cancel()
        restoreTask = nil
        events?.stop()
        events = nil
        menuBar?.stop()
        menuBar = nil
        settingsWindow?.close()
    }

    private func updateMenuBar(_ overview: SyncOverview) async {
        if overview.accounts.isEmpty {
            if let events {
                events.stop()
                self.events = nil
                await coordinator.setOnline(false)
            }
        } else if events == nil {
            events = SystemSyncEvents(coordinator: coordinator)
        }
        menuBar?.update(unreadCount: overview.unread.total, isOnline: overview.isOnline || overview.accounts.isEmpty)
        if overview.refreshSequence != refreshSequence {
            refreshSequence = overview.refreshSequence
            menuBar?.indicateSync()
        }
        if overview.mentionSequence != mentionSequence {
            mentionSequence = overview.mentionSequence
            menuBar?.indicateMention()
        }
    }

    private func makeInbox(size: NSSize) -> InboxView {
        InboxView(
            size: size,
            navigation: navigation,
            inboxPreferences: inboxPreferences,
            updates: { [coordinator] in await InboxData.updates(from: coordinator) },
            refresh: { [coordinator] scope in
                Task { await coordinator.refresh(scope) }
            },
            openSettings: { [weak self] in self?.showSettings($0) },
            markRead: { [coordinator] ids in await coordinator.markRead(ids) },
            markScopeRead: { [coordinator] target, cutoff in try await coordinator.markRead(target, through: cutoff) },
            resolveLink: { [coordinator] id in try await coordinator.resolveLink(for: id) },
            resolveInboxDetails: { [coordinator] requests, registration in
                try await coordinator.resolveInboxDetails(requests, in: registration)
            })
    }

    func showSettings(_ request: InboxView.SettingsRequest = .preferences) {
        menuBar?.closePopover()
        if settingsWindow == nil {
            let controller = NSHostingController(
                rootView: SettingsView(
                    settings: settings, notifications: notifications,
                    inboxPreferences: inboxPreferences, integrations: integrations))
            settingsNavigation = controller.rootView.navigation
            let window = NSWindow(contentViewController: controller)
            window.setContentSize(NSSize(width: 720, height: 464))
            window.title = "Ooblo Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        let firstConnection = settings.accounts.isEmpty && settingsWindow?.isVisible != true
        // Changing pages tears down the sheet presenter and its unsaved draft.
        if settingsWindow?.attachedSheet == nil, request == .addAccount || firstConnection {
            settingsNavigation?.addAccount(from: settings.providers)
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        settingsWindow = nil
    }
}
