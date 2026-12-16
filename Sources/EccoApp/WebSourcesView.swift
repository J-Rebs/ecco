import EccoCore
import SwiftUI

struct WebSourcesView: View {
    let sources: [WebSearchResult]
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "globe")
                    .font(.caption)
                    .foregroundColor(theme.primary)
                Text("Web Search Sources")
                    .font(EccoTypography.bodySm.weight(.semibold))
                    .foregroundColor(theme.onSurfaceVariant)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(sources.prefix(5)) { source in
                    Button {
                        MacAppBridge.openURL(source.urlString)
                    } label: {
                        HStack(alignment: .center, spacing: 8) {
                            Text(source.title)
                                .font(EccoTypography.bodySm.weight(.medium))
                                .foregroundColor(theme.onSurface)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(source.domain)
                                .font(EccoTypography.labelMd)
                                .foregroundColor(theme.onPrimaryContainer)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(theme.primaryContainer.opacity(theme.isDark ? 0.9 : 0.85))
                                .cornerRadius(EccoRadius.sm)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(source.urlString)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .azulejoCard(cornerRadius: EccoRadius.md)
    }
}
