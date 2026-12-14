import EccoCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 300)
        } detail: {
            if viewModel.hasInstalledModel {
                ChatView(viewModel: viewModel)
            } else {
                SetupView(viewModel: viewModel)
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            Button {
                viewModel.startNewChat()
            } label: {
                Label("New Chat", systemImage: "square.and.pencil")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .font(.caption)
                TextField("Search chats", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(8)
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

            List(selection: $viewModel.selectedConversationID) {
                ForEach(viewModel.filteredConversations) { conv in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(conv.title)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        Text(conv.updatedAt, style: .relative)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 3)
                    .tag(conv.id)
                    .contextMenu {
                        Button("Delete Chat", role: .destructive) {
                            viewModel.deleteConversation(id: conv.id)
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack(spacing: 8) {
                Label("Private · On This Mac", systemImage: "lock.shield.fill")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    viewModel.openSettingsWindow()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.body)
                }
                .buttonStyle(.plain)
                .help("Settings (⌘,)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}
