import AppKit
import EccoCore
import SwiftUI
import UniformTypeIdentifiers

struct ChatView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var isDropTargeted: Bool = false

    private var messages: [ChatMessage] {
        viewModel.activeConversation?.messages ?? []
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if let err = viewModel.bannerError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(err)
                            .font(.callout)
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") {
                            viewModel.bannerError = nil
                        }
                        .buttonStyle(.borderless)
                        .font(.callout)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.orange.opacity(0.12))
                }

                if messages.isEmpty {
                    WelcomeHomeView(viewModel: viewModel)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 16) {
                                ForEach(messages) { msg in
                                    MessageBubbleView(
                                        message: msg,
                                        isStreamingThis: viewModel.isGenerating && msg.id == messages.last?.id && msg.role == .assistant
                                    )
                                    .id(msg.id)
                                }
                            }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 18)
                            .frame(maxWidth: 820)
                            .frame(maxWidth: .infinity)
                        }
                        .onChange(of: messages.count) { _ in
                            if let lastID = messages.last?.id {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(lastID, anchor: .bottom)
                                }
                            }
                        }
                        .onChange(of: messages.last?.content ?? "") { _ in
                            if let lastID = messages.last?.id {
                                proxy.scrollTo(lastID, anchor: .bottom)
                            }
                        }
                    }
                }

                Divider()
                composerBar
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(style: StrokeStyle(lineWidth: 2.5, dash: [8]))
                    .foregroundColor(.accentColor)
                    .background(Color.accentColor.opacity(0.08).cornerRadius(16))
                    .overlay(
                        VStack(spacing: 10) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 42))
                                .foregroundColor(.accentColor)
                            Text("Drop a PDF or document for Ecco to read")
                                .font(.title3.weight(.semibold))
                        }
                    )
                    .padding(14)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private var composerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !viewModel.runtimeStatusText.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.65)
                        .frame(width: 14, height: 14)
                    Text(viewModel.runtimeStatusText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if !viewModel.pendingDocuments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.pendingDocuments) { doc in
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text.fill")
                                    .foregroundColor(.accentColor)
                                Text(doc.fileName)
                                    .font(.callout.weight(.medium))
                                if let pages = doc.pageCount {
                                    Text("(\(pages)p)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Button {
                                    viewModel.removePendingDocument(id: doc.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.1))
                            .cornerRadius(8)
                        }
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                Button {
                    viewModel.pickDocuments()
                } label: {
                    Image(systemName: "paperclip")
                        .font(.title3)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.bordered)
                .help("Attach a PDF or document")

                TextField("Ask Ecco anything, or drop a file...", text: $viewModel.draftText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...6)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .cornerRadius(10)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                    )
                    .onSubmit {
                        viewModel.sendCurrentMessage()
                    }

                if viewModel.isGenerating {
                    Button {
                        viewModel.stopGenerating()
                    } label: {
                        Label("Stop", systemImage: "stop.circle.fill")
                            .font(.callout.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
                } else {
                    Button {
                        viewModel.sendCurrentMessage()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        viewModel.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && viewModel.pendingDocuments.isEmpty
                    )
                    .help("Send message")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = item as? URL
                }
                guard let fileURL = url else { return }
                Task { @MainActor in
                    viewModel.attachFiles([fileURL])
                }
            }
        }
        return accepted
    }
}

private struct MessageBubbleView: View {
    let message: ChatMessage
    let isStreamingThis: Bool
    @State private var copied: Bool = false

    private var renderedMarkdown: AttributedString {
        (try? AttributedString(
            markdown: message.content,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(message.content)
    }

    var body: some View {
        HStack {
            if message.role == .user {
                Spacer(minLength: 60)
                VStack(alignment: .trailing, spacing: 6) {
                    if !message.documentNames.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(message.documentNames, id: \.self) { name in
                                Label(name, systemImage: "doc.text.fill")
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.accentColor.opacity(0.14))
                                    .cornerRadius(6)
                            }
                        }
                    }
                    Text(message.content)
                        .font(.body)
                        .foregroundColor(.white)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.accentColor)
                        .cornerRadius(14)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let weather = message.weather {
                        WeatherCardView(weather: weather)
                    }

                    if message.content.isEmpty && isStreamingThis {
                        HStack(spacing: 8) {
                            ProgressView()
                                .scaleEffect(0.75)
                            Text("Ecco is writing...")
                                .font(.callout)
                                .foregroundColor(.secondary)
                        }
                        .padding(14)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .cornerRadius(14)
                    } else if !message.content.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(renderedMarkdown)
                                .font(.body)
                                .lineSpacing(3)
                                .textSelection(.enabled)

                            if !isStreamingThis {
                                HStack {
                                    Spacer()
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(message.content, forType: .string)
                                        copied = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                            copied = false
                                        }
                                    } label: {
                                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .cornerRadius(14)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(Color.secondary.opacity(0.14), lineWidth: 1)
                        )
                    }
                }
                Spacer(minLength: 40)
            }
        }
    }
}

private struct WeatherCardView: View {
    let weather: WeatherSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: weather.sfSymbol)
                    .font(.system(size: 36))
                    .symbolRenderingMode(.multicolor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(weather.locationName)
                        .font(.headline)
                    Text(weather.conditionText)
                        .font(.callout)
                        .foregroundColor(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(weather.temperatureF)°F")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("H \(weather.highF)° · L \(weather.lowF)°")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if !weather.dailyForecast.isEmpty {
                Divider()
                HStack(spacing: 12) {
                    ForEach(weather.dailyForecast.prefix(5)) { day in
                        VStack(spacing: 4) {
                            Text(day.dayLabel)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                            Image(systemName: day.sfSymbol)
                                .font(.callout)
                                .symbolRenderingMode(.multicolor)
                            Text("\(day.highF)° / \(day.lowF)°")
                                .font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(14)
        .background(
            LinearGradient(
                colors: [Color.blue.opacity(0.12), Color.cyan.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.blue.opacity(0.22), lineWidth: 1)
        )
    }
}
