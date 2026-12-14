import AppKit
import EccoCore
import SwiftUI
import UniformTypeIdentifiers

struct ChatView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.eccoTheme) private var theme
    @State private var isDropTargeted: Bool = false
    @FocusState private var isComposerFocused: Bool

    private var messages: [ChatMessage] {
        viewModel.activeConversation?.messages ?? []
    }

    private var headerTitle: String {
        if messages.isEmpty {
            return "Ecco Companion"
        }
        let title = viewModel.activeConversation?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? "Ecco Companion" : title
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                headerBar
                AzulejoTileBorder()

                if let err = viewModel.bannerError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(theme.error)
                        Text(err)
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onErrorContainer)
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") {
                            viewModel.bannerError = nil
                        }
                        .buttonStyle(.borderless)
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onErrorContainer)
                    }
                    .padding(.horizontal, EccoSpacing.pageMargin)
                    .padding(.vertical, 9)
                    .background(theme.errorContainer)
                }

                if let notice = viewModel.bannerNotice {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(theme.tertiary)
                        Text(notice)
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onTertiaryContainer)
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") {
                            viewModel.bannerNotice = nil
                        }
                        .buttonStyle(.borderless)
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onTertiaryContainer)
                    }
                    .padding(.horizontal, EccoSpacing.pageMargin)
                    .padding(.vertical, 9)
                    .background(theme.tertiaryContainer)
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
                            .padding(.horizontal, EccoSpacing.pageMargin)
                            .padding(.vertical, 18)
                            .frame(maxWidth: 820)
                            .frame(maxWidth: .infinity)
                        }
                        .background(theme.surface)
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

                Rectangle()
                    .fill(theme.outlineVariant)
                    .frame(height: 1)

                composerBar
                    .background(theme.surface)
            }
            .background(theme.surface)

            if isDropTargeted {
                RoundedRectangle(cornerRadius: EccoRadius.lg)
                    .strokeBorder(style: StrokeStyle(lineWidth: 2.5, dash: [8]))
                    .foregroundColor(theme.primary)
                    .background(theme.surfaceContainerLowest.opacity(0.94).cornerRadius(EccoRadius.lg))
                    .overlay(
                        VStack(spacing: 12) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 42))
                                .foregroundColor(theme.primary)
                            Text("Drop a PDF or document for Ecco to read")
                                .font(EccoTypography.headlineMd)
                                .foregroundColor(theme.onSurface)
                        }
                    )
                    .padding(14)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Text(headerTitle)
                .font(EccoTypography.titleMd)
                .foregroundColor(theme.onSurface)
                .lineLimit(1)

            Spacer(minLength: 12)

            AzulejoPrivacyPill(text: "Private · On This Mac")

            Text(viewModel.activeModelDisplayName)
                .font(EccoTypography.labelMd)
                .foregroundColor(theme.onSurfaceVariant)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(theme.surfaceContainer)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(theme.outlineVariant, lineWidth: 1)
                )
        }
        .padding(.horizontal, EccoSpacing.pageMargin)
        .padding(.vertical, 12)
        .background(theme.surface)
    }

    private var composerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !viewModel.runtimeStatusText.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.65)
                        .frame(width: 14, height: 14)
                    Text(viewModel.runtimeStatusText)
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }
            }

            if !viewModel.pendingDocuments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.pendingDocuments) { doc in
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text.fill")
                                    .foregroundColor(theme.primary)
                                Text(doc.fileName)
                                    .font(EccoTypography.bodySm.weight(.medium))
                                    .foregroundColor(theme.onSurface)
                                if let pages = doc.pageCount {
                                    Text("(\(pages)p)")
                                        .font(EccoTypography.labelMd)
                                        .foregroundColor(theme.onSurfaceVariant)
                                }
                                Button {
                                    viewModel.removePendingDocument(id: doc.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(theme.outline)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(theme.surfaceContainer)
                            .cornerRadius(EccoRadius.regular)
                            .overlay(
                                RoundedRectangle(cornerRadius: EccoRadius.regular)
                                    .stroke(theme.outlineVariant, lineWidth: 1)
                            )
                        }
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                Button {
                    viewModel.pickDocuments()
                } label: {
                    Label("Attach File", systemImage: "paperclip")
                }
                .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                .help("Attach a PDF or document")

                TextField("Ask Ecco anything, or drop a file...", text: $viewModel.draftText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(EccoTypography.bodyMd)
                    .foregroundColor(theme.onSurface)
                    .lineLimit(1...6)
                    .focused($isComposerFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(theme.surfaceContainerLowest)
                    .cornerRadius(EccoRadius.md)
                    .overlay(
                        RoundedRectangle(cornerRadius: EccoRadius.md)
                            .stroke(isComposerFocused ? theme.primary : theme.outlineVariant, lineWidth: isComposerFocused ? 1.5 : 1)
                    )
                    .animation(EccoMotion.stateChange, value: isComposerFocused)
                    .onSubmit {
                        viewModel.sendCurrentMessage()
                    }

                if viewModel.isGenerating {
                    Button {
                        viewModel.stopGenerating()
                    } label: {
                        Label("Stop", systemImage: "stop.circle.fill")
                    }
                    .buttonStyle(AzulejoDestructiveButtonStyle(compact: true))
                } else {
                    Button {
                        viewModel.sendCurrentMessage()
                    } label: {
                        Label("Send", systemImage: "arrow.up.circle.fill")
                    }
                    .buttonStyle(AzulejoPrimaryButtonStyle(compact: true))
                    .disabled(
                        viewModel.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && viewModel.pendingDocuments.isEmpty
                    )
                    .help("Send message")
                }
            }
        }
        .padding(.horizontal, EccoSpacing.pageMargin)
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
    @Environment(\.eccoTheme) private var theme
    @State private var copied: Bool = false

    var body: some View {
        HStack {
            if message.role == .user {
                Spacer(minLength: 60)
                VStack(alignment: .trailing, spacing: 6) {
                    if !message.documentNames.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(message.documentNames, id: \.self) { name in
                                HStack(spacing: 5) {
                                    Image(systemName: "doc.text.fill")
                                        .foregroundColor(theme.primary)
                                    Text(name)
                                        .foregroundColor(theme.onSurface)
                                }
                                .font(EccoTypography.bodySm)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(theme.surfaceVariant)
                                .cornerRadius(EccoRadius.sm)
                            }
                        }
                    }
                    Text(message.content)
                        .font(EccoTypography.bodyMd)
                        .foregroundColor(theme.userBubbleForeground)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(theme.userBubbleBackground)
                        .cornerRadius(EccoRadius.md)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let weather = message.weather {
                        WeatherCardView(weather: weather)
                    }

                    if let trip = message.trip {
                        TripCardView(trip: trip)
                    }

                    if let helpRefs = message.macHelpReferences, !helpRefs.isEmpty {
                        MacHelpReferencesView(references: helpRefs)
                    }

                    if message.content.isEmpty && isStreamingThis {
                        HStack(spacing: 8) {
                            ProgressView()
                                .scaleEffect(0.75)
                            Text("Ecco is writing...")
                                .font(EccoTypography.bodySm)
                                .foregroundColor(theme.onSurfaceVariant)
                        }
                        .padding(14)
                        .azulejoCard(cornerRadius: EccoRadius.md)
                    } else if !message.content.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            MarkdownResponseView(
                                markdown: message.content,
                                isStreaming: isStreamingThis
                            )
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
                                            .font(EccoTypography.labelMd)
                                            .foregroundColor(copied ? theme.secondary : theme.onSurfaceVariant)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14)
                        .azulejoCard(cornerRadius: EccoRadius.md)
                        .shadow(
                            color: theme.shadow.opacity(theme.isDark ? 0.25 : 0.04),
                            radius: 6,
                            x: 0,
                            y: 2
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
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: weather.sfSymbol)
                    .font(.system(size: 36))
                    .symbolRenderingMode(.multicolor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(weather.locationName)
                        .font(EccoTypography.titleLg)
                        .foregroundColor(theme.onSurface)
                    Text(weather.conditionText)
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(weather.temperatureF)°F")
                        .font(EccoTypography.displayMdMobile)
                        .foregroundColor(theme.primary)
                    Text("H \(weather.highF)° · L \(weather.lowF)°")
                        .font(EccoTypography.labelMd)
                        .foregroundColor(theme.onSurfaceVariant)
                }
            }
            .padding(14)
            .background(theme.surfaceVariant.opacity(0.45))

            if !weather.dailyForecast.isEmpty {
                Rectangle()
                    .fill(theme.outlineVariant)
                    .frame(height: 1)

                HStack(spacing: 12) {
                    ForEach(weather.dailyForecast.prefix(5)) { day in
                        VStack(spacing: 4) {
                            Text(day.dayLabel)
                                .font(EccoTypography.bodySm.weight(.medium))
                                .foregroundColor(theme.onSurfaceVariant)
                            Image(systemName: day.sfSymbol)
                                .font(.callout)
                                .symbolRenderingMode(.multicolor)
                            Text("\(day.highF)° / \(day.lowF)°")
                                .font(EccoTypography.labelMd)
                                .foregroundColor(theme.onSurface)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
        .azulejoCard(cornerRadius: EccoRadius.md)
        .clipped()
    }
}

private struct MacHelpReferencesView: View {
    let references: [MacHelpReference]
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "book.closed.fill")
                    .font(.caption)
                    .foregroundColor(theme.secondary)
                Text("From Your Mac's Built-in Guide")
                    .font(EccoTypography.bodySm.weight(.semibold))
                    .foregroundColor(theme.onSurfaceVariant)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(references) { ref in
                    HStack(alignment: .center, spacing: 8) {
                        Text(ref.title)
                            .font(EccoTypography.bodySm.weight(.medium))
                            .foregroundColor(theme.onSurface)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(ref.bookName)
                            .font(EccoTypography.labelMd)
                            .foregroundColor(theme.onSecondaryContainer)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.secondaryContainer)
                            .cornerRadius(EccoRadius.sm)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .azulejoCard(cornerRadius: EccoRadius.md)
    }
}

private struct TripCardView: View {
    let trip: TripSnapshot
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "map.fill")
                    .font(.callout)
                    .foregroundColor(theme.primary)
                Text("\(trip.originName) → \(trip.destinationName)")
                    .font(EccoTypography.titleMd)
                    .foregroundColor(theme.onSurface)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(trip.recommendedMode)
                    .font(EccoTypography.labelMd)
                    .foregroundColor(theme.onTertiaryContainer)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.tertiaryContainer)
                    .cornerRadius(EccoRadius.sm)
            }

            Rectangle()
                .fill(theme.outlineVariant)
                .frame(height: 1)

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Driving", systemImage: "car.fill")
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onSurfaceVariant)
                    if trip.isDrivable,
                       let miles = trip.drivingDistanceMiles,
                       let dur = trip.formattedDriveDuration {
                        Text("\(miles) mi · \(dur)")
                            .font(EccoTypography.titleMd)
                            .foregroundColor(theme.onSurface)
                        if let days = trip.recommendedDrivingDays {
                            Text(days == 1 ? "Single-day drive" : "~\(days) driving days (7–8h/day)")
                                .font(EccoTypography.bodySm)
                                .foregroundColor(theme.onSurfaceVariant)
                        }
                    } else {
                        Text("Flight required")
                            .font(EccoTypography.titleMd)
                            .foregroundColor(theme.onSurface)
                        Text("No continuous driving route")
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onSurfaceVariant)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 3) {
                    Label("Flying", systemImage: "airplane")
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .foregroundColor(theme.onSurfaceVariant)
                    if let flightDur = trip.formattedFlightDuration {
                        Text("~\(flightDur) nonstop")
                            .font(EccoTypography.titleMd)
                            .foregroundColor(theme.onSurface)
                        Text("\(trip.airDistanceMiles) mi air distance")
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onSurfaceVariant)
                    } else {
                        Text("Short regional hop")
                            .font(EccoTypography.titleMd)
                            .foregroundColor(theme.onSurface)
                        Text("\(trip.airDistanceMiles) mi straight-line")
                            .font(EccoTypography.bodySm)
                            .foregroundColor(theme.onSurfaceVariant)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if trip.originIsRegion || trip.destinationIsRegion || trip.isEstimated {
                Text(footnoteText)
                    .font(EccoTypography.labelMd)
                    .foregroundColor(theme.onSurfaceVariant)
            }
        }
        .padding(14)
        .azulejoCard(cornerRadius: EccoRadius.md)
    }

    private var footnoteText: String {
        var notes: [String] = []
        if trip.originIsRegion || trip.destinationIsRegion {
            notes.append("State/region routed via primary hub")
        }
        if trip.isEstimated {
            notes.append("Estimated offline from coordinates")
        }
        return notes.joined(separator: " · ")
    }
}
