import EccoCore
import SwiftUI

struct MainWindowView: View {
    private enum BulkDeleteAction: Identifiable {
        case deleteOldest
        case olderThan30Days
        case keepLatest10
        case deleteAllOthers
        case deleteAll

        var id: Int {
            switch self {
            case .deleteOldest: return 0
            case .olderThan30Days: return 1
            case .keepLatest10: return 2
            case .deleteAllOthers: return 3
            case .deleteAll: return 4
            }
        }

        var title: String {
            switch self {
            case .deleteOldest: return "Delete Oldest Chat?"
            case .olderThan30Days: return "Delete Chats Older Than 30 Days?"
            case .keepLatest10: return "Keep Only Latest 10 Chats?"
            case .deleteAllOthers: return "Delete All Other Chats?"
            case .deleteAll: return "Delete All Chats?"
            }
        }

        var confirmLabel: String {
            switch self {
            case .deleteOldest: return "Delete Oldest Chat"
            case .olderThan30Days: return "Delete Old Chats"
            case .keepLatest10: return "Delete Older Chats"
            case .deleteAllOthers: return "Delete Other Chats"
            case .deleteAll: return "Delete All Chats"
            }
        }

        @MainActor
        func message(using viewModel: AppViewModel) -> String {
            switch self {
            case .deleteOldest:
                let title = viewModel.oldestConversation?.title ?? "your oldest chat"
                return "This will permanently delete \"\(title)\"."
            case .olderThan30Days:
                let count = viewModel.olderThan30DaysCount
                let noun = count == 1 ? "chat" : "chats"
                return "This will permanently delete \(count) \(noun) not updated in the last 30 days."
            case .keepLatest10:
                let deleteCount = max(0, viewModel.conversationCount - 10)
                let noun = deleteCount == 1 ? "chat" : "chats"
                return "This will permanently delete your \(deleteCount) oldest \(noun) and keep the 10 most recent."
            case .deleteAllOthers:
                let deleteCount = max(0, viewModel.conversationCount - 1)
                let noun = deleteCount == 1 ? "chat" : "chats"
                return "This will permanently delete \(deleteCount) other \(noun) and keep only your currently open chat."
            case .deleteAll:
                return "This will permanently delete all saved chats on this Mac and start fresh."
            }
        }

        @MainActor
        func perform(using viewModel: AppViewModel) {
            switch self {
            case .deleteOldest:
                viewModel.deleteOldestConversation()
            case .olderThan30Days:
                viewModel.deleteConversationsOlderThan(days: 30)
            case .keepLatest10:
                viewModel.deleteOldestConversations(keepingLatest: 10)
            case .deleteAllOthers:
                viewModel.deleteAllOtherConversations()
            case .deleteAll:
                viewModel.deleteAllConversations()
            }
        }
    }

    @ObservedObject var viewModel: AppViewModel
    @Environment(\.eccoTheme) private var theme
    @State private var pendingBulkDelete: BulkDeleteAction?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 264)
                .background(theme.surfaceContainerLow)

            Rectangle()
                .fill(theme.outlineVariant)
                .frame(width: 1)

            Group {
                if viewModel.hasInstalledModel {
                    ChatView(viewModel: viewModel)
                } else {
                    SetupView(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.surface)
        }
        .background(theme.surface)
        .alert(
            "Chat Limit Reached (\(viewModel.maxConversations) of \(viewModel.maxConversations))",
            isPresented: $viewModel.showChatLimitAlert
        ) {
            Button("Delete Oldest & Start New Chat", role: .destructive) {
                viewModel.confirmStartNewChatAtLimit()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ecco keeps up to \(viewModel.maxConversations) chats at once. Going above \(viewModel.maxConversations) will permanently delete your oldest chat (\"\(viewModel.pendingOldestChatTitleToDelete)\").")
        }
        .alert(
            pendingBulkDelete?.title ?? "Delete Chats",
            isPresented: Binding(
                get: { pendingBulkDelete != nil },
                set: { if !$0 { pendingBulkDelete = nil } }
            ),
            presenting: pendingBulkDelete
        ) { action in
            Button(action.confirmLabel, role: .destructive) {
                action.perform(using: viewModel)
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.message(using: viewModel))
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                AzulejoWordmarkView(compact: true)
                Spacer()
                Button {
                    viewModel.preferences.appearance = viewModel.preferences.appearance.nextAppearance
                    viewModel.savePreferences()
                } label: {
                    Image(systemName: viewModel.preferences.appearance.symbolName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.onSurfaceVariant)
                        .frame(width: 28, height: 28)
                        .background(theme.surfaceContainerLowest)
                        .cornerRadius(EccoRadius.sm)
                        .overlay(
                            RoundedRectangle(cornerRadius: EccoRadius.sm)
                                .stroke(theme.outlineVariant, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("Theme: \(viewModel.preferences.appearance.displayName) (click to switch)")
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            HStack(spacing: 4) {
                ForEach(AppTab.allCases) { tab in
                    let isSelected = viewModel.activeTab == tab
                    Button {
                        viewModel.selectTab(tab)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab == .chat ? "bubble.left.and.bubble.right.fill" : "laptopcomputer")
                                .font(.caption.weight(.semibold))
                            Text(tab == .chat ? "Chat" : "Mac")
                                .font(EccoTypography.bodySm.weight(isSelected ? .semibold : .medium))
                        }
                        .foregroundColor(isSelected ? theme.onPrimary : theme.onSurfaceVariant)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(isSelected ? theme.primary : Color.clear)
                        .cornerRadius(EccoRadius.sm)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(theme.surfaceContainerLowest)
            .cornerRadius(EccoRadius.regular)
            .overlay(
                RoundedRectangle(cornerRadius: EccoRadius.regular)
                    .stroke(theme.outlineVariant, lineWidth: 1)
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Button {
                viewModel.startNewChat()
            } label: {
                Label(viewModel.activeTab == .mac ? "New Mac Chat" : "New Chat", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AzulejoPrimaryButtonStyle())
            .padding(.horizontal, 14)
            .padding(.bottom, viewModel.wouldDeleteOldestOnNewChat ? 8 : 10)

            if viewModel.wouldDeleteOldestOnNewChat {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundColor(theme.tertiary)
                        .font(.caption)
                    Text("\(viewModel.maxConversations)-chat limit reached. Starting a new chat removes the oldest.")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onTertiaryContainer)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.tertiaryContainer)
                .cornerRadius(EccoRadius.regular)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(theme.outline)
                    .font(.caption)
                TextField(viewModel.activeTab == .mac ? "Search Mac chats" : "Search chats", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(EccoTypography.bodySm)
                    .foregroundColor(theme.onSurface)
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(theme.outline)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(theme.surfaceContainerLowest)
            .cornerRadius(EccoRadius.regular)
            .overlay(
                RoundedRectangle(cornerRadius: EccoRadius.regular)
                    .stroke(theme.outlineVariant, lineWidth: 1)
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(viewModel.filteredConversations) { conv in
                        SidebarConversationRow(
                            conversation: conv,
                            isSelected: viewModel.selectedConversationID == conv.id,
                            onSelect: {
                                viewModel.selectedConversationID = conv.id
                            },
                            onDelete: {
                                viewModel.deleteConversation(id: conv.id)
                            }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }

            HStack(spacing: 8) {
                Text("\(viewModel.conversationCount) / \(viewModel.maxConversations) chats")
                    .font(EccoTypography.labelMd)
                    .foregroundColor(viewModel.isAtConversationLimit ? theme.tertiary : theme.onSurfaceVariant)
                    .help("Ecco keeps up to \(viewModel.maxConversations) chats at once. Going above \(viewModel.maxConversations) deletes the oldest chat.")
                Spacer()
                Menu {
                    if viewModel.conversationCount > 1 {
                        Button("Delete Oldest Chat") {
                            pendingBulkDelete = .deleteOldest
                        }
                    }
                    if viewModel.olderThan30DaysCount > 0 {
                        Button("Delete Older Than 30 Days (\(viewModel.olderThan30DaysCount))") {
                            pendingBulkDelete = .olderThan30Days
                        }
                    }
                    if viewModel.conversationCount > 10 {
                        Button("Keep Latest 10 Chats (Delete \(viewModel.conversationCount - 10))") {
                            pendingBulkDelete = .keepLatest10
                        }
                    }
                    if viewModel.conversationCount > 1 {
                        Button("Delete All Other Chats (\(viewModel.conversationCount - 1))") {
                            pendingBulkDelete = .deleteAllOthers
                        }
                    }
                    if viewModel.conversationCount > 1 {
                        Divider()
                    }
                    Button("Delete All Chats...", role: .destructive) {
                        pendingBulkDelete = .deleteAll
                    }
                } label: {
                    Label("Clean Up", systemImage: "trash")
                        .font(EccoTypography.bodySm)
                        .foregroundColor(viewModel.hasAnyDeletableHistory ? theme.onSurfaceVariant : theme.outline)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!viewModel.hasAnyDeletableHistory)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Rectangle()
                .fill(theme.outlineVariant)
                .frame(height: 1)

            HStack(spacing: 8) {
                AzulejoPrivacyPill(text: "On This Mac")
                Spacer()
                Button {
                    viewModel.openSettingsWindow()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(theme.onSurfaceVariant)
                        .frame(width: 28, height: 28)
                        .background(theme.surfaceContainerLowest)
                        .cornerRadius(EccoRadius.sm)
                        .overlay(
                            RoundedRectangle(cornerRadius: EccoRadius.sm)
                                .stroke(theme.outlineVariant, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("Settings (⌘,)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}

private struct SidebarConversationRow: View {
    let conversation: ChatConversation
    let isSelected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    @Environment(\.eccoTheme) private var theme
    @State private var isHovered = false
    @State private var isTrashHovered = false

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text(conversation.title)
                    .font(EccoTypography.bodySm.weight(isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected ? theme.primary : theme.onSurface)
                    .lineLimit(1)
                Text(EccoRelativeTime.string(for: conversation.updatedAt))
                    .font(EccoTypography.labelMd)
                    .foregroundColor(theme.onSurfaceVariant)
            }
            Spacer(minLength: 4)
            if isHovered {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundColor(isTrashHovered ? theme.error : theme.onSurfaceVariant)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("Delete Chat")
                .onHover { isTrashHovered = $0 }
            }
        }
        .padding(.leading, isSelected ? 11 : 10)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected
                ? theme.surfaceContainerLowest
                : (isHovered ? theme.surfaceContainer : Color.clear)
        )
        .cornerRadius(EccoRadius.regular)
        .overlay(
            RoundedRectangle(cornerRadius: EccoRadius.regular)
                .stroke(isSelected ? theme.primary : Color.clear, lineWidth: 1)
        )
        .overlay(alignment: .leading) {
            if isSelected {
                RoundedRectangle(cornerRadius: 2)
                    .fill(theme.primary)
                    .frame(width: 3)
                    .padding(.vertical, 6)
                    .padding(.leading, 3)
            }
        }
        .contentShape(Rectangle())
        .animation(EccoMotion.stateChange, value: isHovered)
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Delete Chat", role: .destructive, action: onDelete)
        }
    }
}
