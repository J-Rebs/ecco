import EccoCore
import SwiftUI

struct StockCardView: View {
    let stock: StockSnapshot
    @Environment(\.eccoTheme) private var theme

    private var trendColor: Color {
        if stock.isUp {
            return theme.isDark ? Color(hex: 0x5AD89A) : Color(hex: 0x1B7F4B)
        } else {
            return theme.isDark ? Color(hex: 0xFF7A73) : Color(hex: 0xC62828)
        }
    }

    private var trendPillBackground: Color {
        trendColor.opacity(theme.isDark ? 0.22 : 0.12)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(stock.symbol)
                            .font(EccoTypography.headlineMd)
                            .foregroundColor(theme.onSurface)

                        Text(stock.exchangeName)
                            .font(EccoTypography.labelMd)
                            .foregroundColor(theme.onSurfaceVariant)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(theme.surfaceContainer)
                            .cornerRadius(EccoRadius.sm)
                    }

                    Text(stock.companyName)
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Button {
                    MacAppBridge.openStocksApp(symbol: stock.symbol)
                } label: {
                    Label("Open in Stocks", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                .help("Open this ticker in the Stocks app on your Mac")
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(stock.formattedPrice)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundColor(theme.onSurface)
                    .monospacedDigit()

                HStack(spacing: 4) {
                    Image(systemName: stock.isUp ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption.weight(.bold))
                    Text(stock.formattedChange)
                        .font(EccoTypography.bodySm.weight(.semibold))
                        .monospacedDigit()
                }
                .foregroundColor(trendColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(trendPillBackground)
                .clipShape(Capsule())

                Spacer()

                Text("\(stock.rangeLabel) Trend")
                    .font(EccoTypography.labelMd)
                    .foregroundColor(theme.onSurfaceVariant)
            }

            if stock.recentCloses.count >= 2 {
                StockSparklineView(
                    closes: stock.recentCloses,
                    previousClose: stock.previousClose,
                    lineColor: trendColor,
                    currency: stock.currency
                )
                .frame(height: 82)
            }

            Rectangle()
                .fill(theme.outlineVariant)
                .frame(height: 1)

            HStack(alignment: .top, spacing: 14) {
                if let low = stock.dayLow, let high = stock.dayHigh {
                    StockStatColumn(
                        label: "Day Range",
                        value: "\(StockSnapshot.formatMoney(low, currency: stock.currency)) – \(StockSnapshot.formatMoney(high, currency: stock.currency))"
                    )
                }
                if let low52 = stock.fiftyTwoWeekLow, let high52 = stock.fiftyTwoWeekHigh {
                    StockStatColumn(
                        label: "52W Range",
                        value: "\(StockSnapshot.formatMoney(low52, currency: stock.currency)) – \(StockSnapshot.formatMoney(high52, currency: stock.currency))"
                    )
                }
                if let vol = stock.formattedVolume {
                    StockStatColumn(label: "Volume", value: vol)
                }
                StockStatColumn(label: "Prev Close", value: stock.formattedPreviousClose)
            }
        }
        .padding(14)
        .azulejoCard(cornerRadius: EccoRadius.md)
    }
}

private struct StockStatColumn: View {
    let label: String
    let value: String
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(EccoTypography.labelMd)
                .foregroundColor(theme.onSurfaceVariant)
            Text(value)
                .font(EccoTypography.bodySm.weight(.semibold))
                .foregroundColor(theme.onSurface)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StockSparklineView: View {
    let closes: [Double]
    let previousClose: Double
    let lineColor: Color
    let currency: String
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        let minVal = min(closes.min() ?? previousClose, previousClose)
        let maxVal = max(closes.max() ?? previousClose, previousClose)
        let span = max(0.01, maxVal - minVal)

        HStack(spacing: 8) {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let padY: CGFloat = 6
                let usableH = max(1, h - padY * 2)

                let points: [CGPoint] = closes.enumerated().map { idx, val in
                    let x = closes.count > 1 ? w * (CGFloat(idx) / CGFloat(closes.count - 1)) : w / 2
                    let normY = CGFloat((val - minVal) / span)
                    let y = padY + usableH * (1 - normY)
                    return CGPoint(x: x, y: y)
                }

                let prevNorm = CGFloat((previousClose - minVal) / span)
                let prevY = padY + usableH * (1 - prevNorm)

                ZStack {
                    // Previous close reference line
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: prevY))
                        p.addLine(to: CGPoint(x: w, y: prevY))
                    }
                    .stroke(
                        theme.outlineVariant,
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                    )

                    // Gradient area fill
                    if let first = points.first, let last = points.last {
                        Path { p in
                            p.move(to: CGPoint(x: first.x, y: h))
                            for pt in points {
                                p.addLine(to: pt)
                            }
                            p.addLine(to: CGPoint(x: last.x, y: h))
                            p.closeSubpath()
                        }
                        .fill(
                            LinearGradient(
                                colors: [lineColor.opacity(0.28), lineColor.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }

                    // Price line
                    Path { p in
                        for (idx, pt) in points.enumerated() {
                            if idx == 0 {
                                p.move(to: pt)
                            } else {
                                p.addLine(to: pt)
                            }
                        }
                    }
                    .stroke(lineColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                    // End dot
                    if let last = points.last {
                        Circle()
                            .fill(lineColor)
                            .frame(width: 6, height: 6)
                            .position(last)
                    }
                }
            }

            VStack(alignment: .trailing) {
                Text(StockSnapshot.formatMoney(maxVal, currency: currency))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(theme.onSurfaceVariant)
                    .monospacedDigit()
                Spacer()
                Text(StockSnapshot.formatMoney(minVal, currency: currency))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(theme.onSurfaceVariant)
                    .monospacedDigit()
            }
            .padding(.vertical, 2)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.surfaceContainerLow)
        .cornerRadius(EccoRadius.regular)
    }
}
