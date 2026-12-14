import AppKit
import EccoCore
import SwiftUI

struct MarkdownResponseView: View {
    let markdown: String
    let isStreaming: Bool
    @Environment(\.eccoTheme) private var theme

    private var blocks: [MarkdownBlock] {
        MarkdownParser.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                blockView(block, isFirst: index == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock, isFirst: Bool) -> some View {
        switch block {
        case .heading(let level, let text):
            headingView(level: level, text: text, isFirst: isFirst)

        case .paragraph(let text):
            inlineText(text)
                .font(EccoTypography.bodyMd)
                .foregroundColor(theme.onSurface)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let checked = item.checked {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(EccoTypography.bodySm)
                                .foregroundColor(checked ? theme.primary : theme.outline)
                                .frame(width: 14, alignment: .center)
                        } else {
                            Text(item.indent > 0 ? "◦" : "•")
                                .font(EccoTypography.bodyMd.weight(.semibold))
                                .foregroundColor(theme.primary)
                                .frame(width: 14, alignment: .center)
                        }
                        inlineText(item.text)
                            .font(EccoTypography.bodyMd)
                            .foregroundColor(theme.onSurface)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.indent) * 16)
                }
            }

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(item.number).")
                            .font(EccoTypography.bodyMd.weight(.semibold).monospacedDigit())
                            .foregroundColor(theme.primary)
                            .frame(minWidth: 20, alignment: .trailing)
                        inlineText(item.text)
                            .font(EccoTypography.bodyMd)
                            .foregroundColor(theme.onSurface)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.indent) * 16)
                }
            }

        case .codeBlock(let language, let code):
            CodeBlockCardView(language: language, code: code)

        case .table(let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows) { cellText in
                inlineText(cellText)
            }

        case .blockquote(let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(theme.primary)
                    .frame(width: 3)
                inlineText(text)
                    .font(EccoTypography.bodySm)
                    .foregroundColor(theme.onSurfaceVariant)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 2)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surfaceContainerLow)
            .cornerRadius(EccoRadius.regular)

        case .thematicBreak:
            Rectangle()
                .fill(theme.outlineVariant)
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    private func headingView(level: Int, text: String, isFirst: Bool) -> some View {
        let font: Font
        let topPad: CGFloat = isFirst ? 0 : (level <= 2 ? 6 : 3)
        switch level {
        case 1:
            font = EccoTypography.chatH1
        case 2:
            font = EccoTypography.titleLg
        default:
            font = EccoTypography.titleMd
        }
        return inlineText(text)
            .font(font)
            .foregroundColor(theme.onSurface)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, topPad)
    }

    private func inlineText(_ raw: String) -> Text {
        let prepared = MarkdownParser.prepareInlineForStreaming(raw, isStreaming: isStreaming)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var attributed = try? AttributedString(markdown: prepared, options: options) else {
            return Text(raw)
        }

        for run in attributed.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                attributed[run.range].font = EccoTypography.monoCode
                attributed[run.range].backgroundColor = theme.surfaceContainer
            }
        }
        return Text(attributed)
    }
}

private struct CodeBlockCardView: View {
    let language: String?
    let code: String
    @Environment(\.eccoTheme) private var theme
    @State private var copied: Bool = false

    private var languageLabel: String {
        guard let language, !language.isEmpty else { return "Code" }
        switch language.lowercased() {
        case "sh", "zsh", "bash", "shell":
            return "Terminal"
        default:
            return language.uppercased() == language ? language : language.capitalized
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(languageLabel)
                    .font(EccoTypography.labelMd)
                    .foregroundColor(theme.onSurfaceVariant)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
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
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(theme.surfaceContainerLow)

            Rectangle()
                .fill(theme.outlineVariant)
                .frame(height: 1)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(EccoTypography.monoCode)
                    .foregroundColor(theme.onSurface)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(theme.surfaceContainer)
        }
        .cornerRadius(EccoRadius.regular)
        .overlay(
            RoundedRectangle(cornerRadius: EccoRadius.regular)
                .stroke(theme.outlineVariant, lineWidth: 1)
        )
    }
}

private struct MarkdownTableView<CellContent: View>: View {
    let headers: [String]
    let rows: [[String]]
    let renderCell: (String) -> CellContent
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { colIdx, header in
                        renderCell(header)
                            .font(EccoTypography.bodySm.weight(.semibold))
                            .foregroundColor(theme.onSurface)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .trailing) {
                                if colIdx < headers.count - 1 {
                                    Rectangle()
                                        .fill(theme.outlineVariant)
                                        .frame(width: 1)
                                }
                            }
                    }
                }
                .background(theme.surfaceContainerLow)

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                    Rectangle()
                        .fill(theme.outlineVariant)
                        .frame(height: 1)
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { colIdx, cell in
                            renderCell(cell)
                                .font(EccoTypography.bodySm)
                                .foregroundColor(theme.onSurface)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .trailing) {
                                    if colIdx < row.count - 1 {
                                        Rectangle()
                                            .fill(theme.outlineVariant.opacity(0.65))
                                            .frame(width: 1)
                                    }
                                }
                        }
                    }
                    .background(rowIdx % 2 == 1 ? theme.surface : theme.surfaceContainerLowest)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .background(theme.surfaceContainerLowest)
        .cornerRadius(EccoRadius.regular)
        .overlay(
            RoundedRectangle(cornerRadius: EccoRadius.regular)
                .stroke(theme.outlineVariant, lineWidth: 1)
        )
    }
}
