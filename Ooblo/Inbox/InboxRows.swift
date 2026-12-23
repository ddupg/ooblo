import OobloCore
import SwiftUI

struct InboxRows: View {
    private enum LinkState: Equatable {
        case opening(NotificationID, ReadTarget?)
        case failed(NotificationID)
    }

    let store: NotificationStore
    let presentation: InboxPresentation
    let showAccounts: Bool
    @Binding var collapsed: Set<NotificationGroup.ID>
    let reading: InboxReadState
    let readEnabled: Bool
    let submitRead: ((Set<ReadTarget>) -> Void)?
    let markReadOnOpen: InboxReadState.Submit?
    let confirmRead: (Set<ReadTarget>) -> Void
    let resolveLink: ((NotificationID) async throws -> URL)?

    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale
    @State private var linkState: LinkState?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                ForEach(presentation.groups) { group in
                    if case .timeline = group.id {
                        rows(group, showAccount: showAccounts)
                    } else {
                        groupHeader(group, showAccount: showAccounts)
                        if !collapsed.contains(group.id) {
                            rows(group, showAccount: presentation.mode == .provider && showAccounts)
                        }
                    }
                }
            }
            .padding(.top, 3)
            .padding(.bottom, 2)
            .background(CompactInboxScroller())
        }
        .scrollBounceBehavior(.basedOnSize)
        .task(id: linkState) {
            guard case .opening(let id, let target) = linkState, let resolveLink else { return }
            do {
                let url = try await resolveLink(id)
                guard !Task.isCancelled, linkState == .opening(id, target) else { return }
                linkState = nil
                openNotification(url, target: target)
            } catch {
                guard !Task.isCancelled, linkState == .opening(id, target) else { return }
                linkState = .failed(id)
            }
        }
    }

    private func groupHeader(_ group: NotificationGroup, showAccount: Bool) -> some View {
        let isCollapsed = collapsed.contains(group.id)
        let account = groupAccount(group.id)
        return HStack(spacing: 8) {
            Button {
                if isCollapsed { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 12)
                    Text(groupTitle(group))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if showAccount, let account {
                        Text(String(account.name.prefix(1)).uppercased())
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 18, height: 18)
                            .background(Color.accentColor.opacity(0.18), in: Circle())
                            .accessibilityHidden(true)
                        Text(store.displayName(for: account.id) ?? account.name).lineLimit(1).foregroundStyle(
                            .secondary)
                    }
                    if group.hasReadStatus {
                        Text(group.unreadCount.formatted()).monospacedDigit().foregroundStyle(.secondary)
                            .accessibilityLabel("\(group.unreadCount) unread")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
            if submitRead != nil, !reading.isSelecting, group.canMarkRead {
                Button {
                    confirmRead(Set(group.notificationIDs.compactMap(store.readTarget)))
                } label: {
                    Image(systemName: "checkmark.circle")
                }
                .buttonStyle(.borderless)
                .disabled(!readEnabled)
                .accessibilityLabel("Mark group as read")
                .help("Mark group as read")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
    }

    private func groupAccount(_ id: NotificationGroup.ID) -> NotificationAccount? {
        switch id {
        case .dimension(let account, _, _), .ungrouped(let account, _): store.account(account)
        default: nil
        }
    }

    private func groupTitle(_ group: NotificationGroup) -> String {
        if let title = group.descriptor?.title { return title }
        switch group.id {
        case .account(let id): return store.displayName(for: id) ?? "Account"
        case .provider(let id): return store.provider(id)?.name ?? "Source"
        default: return "Ungrouped"
        }
    }

    private func isSelected(_ id: NotificationID) -> Bool {
        guard !reading.selected.isEmpty, let target = store.readTarget(for: id) else { return false }
        return reading.selected.contains(target)
    }

    private func rows(_ group: NotificationGroup, showAccount: Bool) -> some View {
        ForEach(group.notificationIDs, id: \.self) { id in
            if let item = store.notification(id) {
                notificationRow(item, showAccount: showAccount)
                    .background(
                        isSelected(id) ? Color.accentColor.opacity(0.12) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
                Divider().padding(.leading, 12)
            }
        }
    }

    private func notificationRow(_ item: InboxNotification, showAccount: Bool) -> some View {
        let markRead = !reading.isSelecting && item.canMarkRead ? submitRead : nil
        let content = row(item, showAccount: showAccount, showsReadAction: markRead != nil)
        return Group {
            if reading.isSelecting {
                Button {
                    if let target = store.readTarget(for: item.id) { reading.toggle(target) }
                } label: {
                    content
                }
                .buttonStyle(.plain)
                .disabled(!item.canMarkRead || !readEnabled)
                .accessibilityAddTraits(isSelected(item.id) ? .isSelected : [])
            } else if let link = item.link {
                Button {
                    open(link, id: item.id)
                } label: {
                    content
                }
                .buttonStyle(.plain)
            } else {
                content
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let markRead {
                Button {
                    if let target = store.readTarget(for: item.id) { markRead([target]) }
                } label: {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!readEnabled)
                .accessibilityLabel("Mark as read")
                .help("Mark as read")
                .padding(.trailing, 10)
                .padding(.bottom, 3)
            }
        }
    }

    private func open(_ link: NotificationLink, id: NotificationID) {
        switch link {
        case .direct(let url):
            linkState = nil
            openNotification(url, target: store.readTarget(for: id))
        case .inbox(let url):
            linkState = nil
            openURL(url)
        case .deferred:
            linkState = .opening(id, store.readTarget(for: id))
        }
    }

    private func openNotification(_ url: URL, target: ReadTarget?) {
        guard let markReadOnOpen, let target else {
            openURL(url)
            return
        }
        // Launch Services can report acceptance off the main actor.
        openURL(url) { @Sendable accepted in
            guard accepted else { return }
            Task { _ = await markReadOnOpen([target]) }
        }
    }

    private func row(_ item: InboxNotification, showAccount: Bool, showsReadAction: Bool) -> some View {
        HStack(spacing: 8) {
            if reading.isSelecting && item.canMarkRead {
                let selected = isSelected(item.id)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            } else if store.provider(item.id.accountID.providerID)?.supportsReadStatus == true {
                Circle().fill(item.isUnread ? Color.orange : .clear).frame(width: 6, height: 6)
                    .accessibilityLabel(item.isUnread ? "Unread" : "Read")
            }
            subjectIcon(item.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 13, weight: item.isUnread ? .semibold : .regular))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(item.title)
                HStack(spacing: 6) {
                    Text(rowDetail(item, showAccount: showAccount))
                    Spacer(minLength: 2)
                    rowTime(item.updatedAt)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.trailing, showsReadAction ? 24 : 0)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .contentShape(Rectangle())
    }
}

extension InboxRows {
    private func subjectIcon(_ icon: NotificationIcon?) -> some View {
        let image: Image =
            switch icon?.source {
            case .asset(let name, let bundle): Image(name, bundle: bundle)
            case .system(let name): Image(systemName: name)
            case nil: Image(systemName: "bell")
            }
        let label = icon?.label ?? "Notification"
        return
            image
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: 16, height: 16)
            .foregroundStyle(.secondary)
            .accessibilityLabel(label)
            .help(label)
    }

    private func rowTime(_ updatedAt: Date) -> some View {
        let fullTime = updatedAt.formatted(.relative(presentation: .numeric, unitsStyle: .wide).locale(locale))
        let elapsed = Duration.seconds(max(0, Date.now.timeIntervalSince(updatedAt)))
        return Text(
            elapsed,
            format: .units(
                allowed: [.days, .hours, .minutes, .seconds], width: .narrow,
                maximumUnitCount: 1
            ).locale(locale)
        )
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(fullTime)
        .help(fullTime)
    }

    private func rowDetail(_ item: InboxNotification, showAccount: Bool) -> String {
        if !reading.isSelecting {
            if case .opening(item.id, _) = linkState { return "Opening…" }
            if linkState == .failed(item.id) { return "Couldn’t open link. Click to retry." }
        }
        let reason: String
        switch item.reason {
        case .mention: reason = "Mentioned you"
        case .reviewRequested: reason = "Review requested"
        case .other(let label): reason = label.replacingOccurrences(of: "_", with: " ").capitalized
        }
        let account = showAccount ? store.displayName(for: item.id.accountID) : nil
        let destination: String? = if case .inbox = item.link, !reading.isSelecting { "Open in inbox" } else { nil }
        return [item.reference, destination, reason, account].compactMap { $0 }.joined(separator: " · ")
    }
}
