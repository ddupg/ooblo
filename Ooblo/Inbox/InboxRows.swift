import OobloCore
import SwiftUI

struct InboxRows: View {
    let store: NotificationStore
    let presentation: InboxPresentation
    let showAccounts: Bool
    @Binding var collapsed: Set<NotificationGroup.ID>

    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale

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
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func groupHeader(_ group: NotificationGroup, showAccount: Bool) -> some View {
        let isCollapsed = collapsed.contains(group.id)
        let account = groupAccount(group.id)
        return Button {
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
                    Text(account.name).lineLimit(1).foregroundStyle(.secondary)
                }
                Text(group.unreadCount.formatted()).monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityLabel("\(group.unreadCount) unread")
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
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
        case .account(let id): return store.account(id)?.name ?? "Account"
        case .provider(let id): return store.provider(id)?.name ?? "Source"
        default: return "Ungrouped"
        }
    }

    private func rows(_ group: NotificationGroup, showAccount: Bool) -> some View {
        ForEach(group.notificationIDs, id: \.self) { id in
            if let item = store.notification(id) {
                Group {
                    if let url = item.url {
                        Button {
                            openURL(url)
                        } label: {
                            row(item, showAccount: showAccount)
                        }
                        .buttonStyle(.plain)
                    } else {
                        row(item, showAccount: showAccount)
                    }
                }
                .accessibilityElement(children: .combine)
                Divider().padding(.leading, 12)
            }
        }
    }

    private func row(_ item: InboxNotification, showAccount: Bool) -> some View {
        HStack(spacing: 8) {
            Circle().fill(item.isUnread ? Color.orange : .clear).frame(width: 6, height: 6)
                .accessibilityLabel(item.isUnread ? "Unread" : "Read")
            Image(systemName: item.symbolName ?? "bell")
                .foregroundStyle(item.reason == .reviewRequested ? Color.green : Color.purple)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 13, weight: item.isUnread ? .semibold : .regular))
                    .lineLimit(1)
                Text(rowDetail(item, showAccount: showAccount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(item.updatedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated).locale(locale)))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .contentShape(Rectangle())
    }

    private func rowDetail(_ item: InboxNotification, showAccount: Bool) -> String {
        let reason: String
        switch item.reason {
        case .mention: reason = "Mentioned you"
        case .reviewRequested: reason = "Review requested"
        case .other(let label): reason = label.replacingOccurrences(of: "_", with: " ").capitalized
        }
        let account = showAccount ? store.account(item.id.accountID)?.name : nil
        return [item.reference, reason, account].compactMap { $0 }.joined(separator: " · ")
    }
}
