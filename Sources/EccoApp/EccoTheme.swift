import AppKit
import EccoCore
import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

struct EccoTheme {
    let isDark: Bool

    let primary: Color
    let onPrimary: Color
    let primaryContainer: Color
    let onPrimaryContainer: Color

    let secondary: Color
    let onSecondary: Color
    let secondaryContainer: Color
    let onSecondaryContainer: Color

    let tertiary: Color
    let onTertiary: Color
    let tertiaryContainer: Color
    let onTertiaryContainer: Color

    let error: Color
    let onError: Color
    let errorContainer: Color
    let onErrorContainer: Color

    let background: Color
    let onBackground: Color
    let surface: Color
    let surfaceDim: Color
    let surfaceBright: Color
    let surfaceContainerLowest: Color
    let surfaceContainerLow: Color
    let surfaceContainer: Color
    let surfaceContainerHigh: Color
    let surfaceContainerHighest: Color
    let onSurface: Color
    let surfaceVariant: Color
    let onSurfaceVariant: Color
    let outline: Color
    let outlineVariant: Color
    let inverseSurface: Color
    let inverseOnSurface: Color
    let inversePrimary: Color
    let shadow: Color
    let scrim: Color

    var userBubbleBackground: Color {
        isDark ? primaryContainer : primary
    }

    var userBubbleForeground: Color {
        isDark ? onPrimaryContainer : onPrimary
    }

    static let light = EccoTheme(
        isDark: false,
        primary: Color(hex: 0x123356),
        onPrimary: Color(hex: 0xFFFFFF),
        primaryContainer: Color(hex: 0x2C4A6E),
        onPrimaryContainer: Color(hex: 0xFFFFFF),
        secondary: Color(hex: 0x266A4B),
        onSecondary: Color(hex: 0xFFFFFF),
        secondaryContainer: Color(hex: 0xACF2C9),
        onSecondaryContainer: Color(hex: 0x003823),
        tertiary: Color(hex: 0x442E00),
        onTertiary: Color(hex: 0xFFFFFF),
        tertiaryContainer: Color(hex: 0xFFEED8),
        onTertiaryContainer: Color(hex: 0x422D00),
        error: Color(hex: 0xBA1A1A),
        onError: Color(hex: 0xFFFFFF),
        errorContainer: Color(hex: 0xFFDAD6),
        onErrorContainer: Color(hex: 0x93000A),
        background: Color(hex: 0xFBF9F5),
        onBackground: Color(hex: 0x1B1C1A),
        surface: Color(hex: 0xFBF9F5),
        surfaceDim: Color(hex: 0xDBDAD6),
        surfaceBright: Color(hex: 0xFBF9F5),
        surfaceContainerLowest: Color(hex: 0xFFFFFF),
        surfaceContainerLow: Color(hex: 0xF5F3EF),
        surfaceContainer: Color(hex: 0xEFEEEA),
        surfaceContainerHigh: Color(hex: 0xEAE8E4),
        surfaceContainerHighest: Color(hex: 0xE4E2DE),
        onSurface: Color(hex: 0x1B1C1A),
        surfaceVariant: Color(hex: 0xDFE2EB),
        onSurfaceVariant: Color(hex: 0x43474E),
        outline: Color(hex: 0x73777F),
        outlineVariant: Color(hex: 0xC3C6CF),
        inverseSurface: Color(hex: 0x30312E),
        inverseOnSurface: Color(hex: 0xF2F0ED),
        inversePrimary: Color(hex: 0xABC9F3),
        shadow: Color(hex: 0x000000),
        scrim: Color(hex: 0x000000)
    )

    static let dark = EccoTheme(
        isDark: true,
        primary: Color(hex: 0xABC9F3),
        onPrimary: Color(hex: 0x103254),
        primaryContainer: Color(hex: 0x2C4A6E),
        onPrimaryContainer: Color(hex: 0xFFFFFF),
        secondary: Color(hex: 0x90D5AE),
        onSecondary: Color(hex: 0x003823),
        secondaryContainer: Color(hex: 0x015234),
        onSecondaryContainer: Color(hex: 0xACF2C9),
        tertiary: Color(hex: 0xE8C17C),
        onTertiary: Color(hex: 0x422D00),
        tertiaryContainer: Color(hex: 0x5F440A),
        onTertiaryContainer: Color(hex: 0xFFEED8),
        error: Color(hex: 0xFFB4AB),
        onError: Color(hex: 0x690005),
        errorContainer: Color(hex: 0x93000A),
        onErrorContainer: Color(hex: 0xFFDAD6),
        background: Color(hex: 0x131412),
        onBackground: Color(hex: 0xE4E2DE),
        surface: Color(hex: 0x131412),
        surfaceDim: Color(hex: 0x131412),
        surfaceBright: Color(hex: 0x393937),
        surfaceContainerLowest: Color(hex: 0x0E0E0C),
        surfaceContainerLow: Color(hex: 0x1B1C1A),
        surfaceContainer: Color(hex: 0x1F201E),
        surfaceContainerHigh: Color(hex: 0x2A2A28),
        surfaceContainerHighest: Color(hex: 0x343532),
        onSurface: Color(hex: 0xE4E2DE),
        surfaceVariant: Color(hex: 0x43474E),
        onSurfaceVariant: Color(hex: 0xC3C6CF),
        outline: Color(hex: 0x8D9199),
        outlineVariant: Color(hex: 0x43474E),
        inverseSurface: Color(hex: 0xE4E2DE),
        inverseOnSurface: Color(hex: 0x30312E),
        inversePrimary: Color(hex: 0x436085),
        shadow: Color(hex: 0x000000),
        scrim: Color(hex: 0x000000)
    )

    static func forColorScheme(_ scheme: ColorScheme) -> EccoTheme {
        scheme == .dark ? .dark : .light
    }
}

extension AppAppearance {
    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    var nextAppearance: AppAppearance {
        switch self {
        case .light: return .dark
        case .dark: return .system
        case .system: return .light
        }
    }

    var symbolName: String {
        switch self {
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        case .system: return "circle.lefthalf.filled"
        }
    }
}

private struct EccoThemeKey: EnvironmentKey {
    static let defaultValue: EccoTheme = .light
}

extension EnvironmentValues {
    var eccoTheme: EccoTheme {
        get { self[EccoThemeKey.self] }
        set { self[EccoThemeKey.self] = newValue }
    }
}

struct EccoThemeRoot<Content: View>: View {
    let appearance: AppAppearance
    @ViewBuilder let content: () -> Content

    var body: some View {
        EccoThemeResolvedView(appearance: appearance, content: content)
            .preferredColorScheme(appearance.colorScheme)
    }
}

private struct EccoThemeResolvedView<Content: View>: View {
    let appearance: AppAppearance
    @Environment(\.colorScheme) private var systemColorScheme
    @ViewBuilder let content: () -> Content

    private var activeTheme: EccoTheme {
        let effective = appearance.colorScheme ?? systemColorScheme
        return EccoTheme.forColorScheme(effective)
    }

    var body: some View {
        let theme = activeTheme
        content()
            .environment(\.eccoTheme, theme)
            .tint(theme.primary)
            .foregroundColor(theme.onSurface)
    }
}

enum EccoTypography {
    private static let hasFraunces: Bool = NSFont(name: "Fraunces", size: 16) != nil
    private static let hasInter: Bool = NSFont(name: "Inter", size: 15) != nil
    private static let hasIBMPlexMono: Bool = NSFont(name: "IBM Plex Mono", size: 12) != nil

    private static func serif(size: CGFloat, weight: Font.Weight) -> Font {
        if hasFraunces {
            return .custom("Fraunces", size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: .serif)
    }

    private static func sans(size: CGFloat, weight: Font.Weight) -> Font {
        if hasInter {
            return .custom("Inter", size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: .default)
    }

    private static func mono(size: CGFloat, weight: Font.Weight) -> Font {
        if hasIBMPlexMono {
            return .custom("IBM Plex Mono", size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: .monospaced)
    }

    static let displayMd = serif(size: 38, weight: .semibold)
    static let displayMdMobile = serif(size: 28, weight: .semibold)
    static let headlineMd = serif(size: 24, weight: .semibold)
    static let chatH1 = serif(size: 20, weight: .semibold)

    static let titleLg = sans(size: 17, weight: .semibold)
    static let titleMd = sans(size: 15, weight: .semibold)
    static let bodyLg = sans(size: 16, weight: .regular)
    static let bodyMd = sans(size: 15, weight: .regular)
    static let bodySm = sans(size: 13, weight: .regular)
    static let labelLg = sans(size: 14, weight: .semibold)

    static let labelMd = mono(size: 12, weight: .medium)
    static let monoCode = mono(size: 13, weight: .regular)
    static let tileLetter = mono(size: 13, weight: .bold)
    static let tileLetterCompact = mono(size: 11, weight: .bold)
}

enum EccoSpacing {
    static let gutterXS: CGFloat = 4
    static let gutterSM: CGFloat = 8
    static let gutterMD: CGFloat = 16
    static let gutterLG: CGFloat = 24
    static let gutterXL: CGFloat = 32
    static let section: CGFloat = 40
    static let pageMargin: CGFloat = 24
}

enum EccoRadius {
    static let sm: CGFloat = 6
    static let regular: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let full: CGFloat = 9999
}

enum EccoMotion {
    static let stateChange = Animation.easeOut(duration: 0.15)
    static let surfaceEnter = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.22)
}

struct AzulejoWordmarkView: View {
    var compact: Bool = false
    @Environment(\.eccoTheme) private var theme

    private let letters = ["E", "C", "C", "O"]

    var body: some View {
        let tileSize: CGFloat = compact ? 22 : 26
        HStack(spacing: compact ? 3 : 4) {
            ForEach(Array(letters.enumerated()), id: \.offset) { _, letter in
                Text(letter)
                    .font(compact ? EccoTypography.tileLetterCompact : EccoTypography.tileLetter)
                    .foregroundColor(theme.primary)
                    .frame(width: tileSize, height: tileSize)
                    .background(theme.surfaceContainerLowest)
                    .cornerRadius(EccoRadius.sm)
                    .overlay(
                        RoundedRectangle(cornerRadius: EccoRadius.sm)
                            .stroke(theme.primary.opacity(theme.isDark ? 0.65 : 0.85), lineWidth: 1.25)
                    )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ecco")
    }
}

struct AzulejoTileBorder: View {
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        Canvas { context, size in
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: size.height - 0.5))
            baseline.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
            context.stroke(
                baseline,
                with: .color(theme.outlineVariant.opacity(0.65)),
                lineWidth: 1
            )

            var dashed = Path()
            dashed.move(to: CGPoint(x: 0, y: 1.5))
            dashed.addLine(to: CGPoint(x: size.width, y: 1.5))
            context.stroke(
                dashed,
                with: .color(theme.primary.opacity(theme.isDark ? 0.65 : 0.85)),
                style: StrokeStyle(lineWidth: 2, lineCap: .butt, dash: [10, 6])
            )
        }
        .frame(height: 4)
        .frame(maxWidth: .infinity)
    }
}

struct AzulejoPrivacyPill: View {
    let text: String
    var icon: String = "lock.shield.fill"
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.secondary)
            Text(text)
                .font(EccoTypography.labelMd)
                .foregroundColor(theme.onSecondaryContainer)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(theme.secondaryContainer)
        .clipShape(Capsule())
    }
}

struct AzulejoPrimaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    @Environment(\.eccoTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        AzulejoPrimaryButtonBody(
            configuration: configuration,
            compact: compact,
            theme: theme,
            isEnabled: isEnabled
        )
    }
}

private struct AzulejoPrimaryButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let compact: Bool
    let theme: EccoTheme
    let isEnabled: Bool
    @State private var isHovered = false

    private var fill: Color {
        if !isEnabled {
            return theme.surfaceContainerHighest
        }
        if configuration.isPressed {
            return theme.primaryContainer
        }
        return isHovered ? theme.primaryContainer : theme.primary
    }

    private var foreground: Color {
        if !isEnabled {
            return theme.outline
        }
        return (isHovered || configuration.isPressed) ? theme.onPrimaryContainer : theme.onPrimary
    }

    var body: some View {
        configuration.label
            .font(compact ? EccoTypography.bodySm.weight(.semibold) : EccoTypography.labelLg)
            .foregroundColor(foreground)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 6 : 9)
            .background(fill)
            .cornerRadius(EccoRadius.sm)
            .animation(EccoMotion.stateChange, value: isHovered)
            .animation(EccoMotion.stateChange, value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

struct AzulejoSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    @Environment(\.eccoTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        AzulejoSecondaryButtonBody(
            configuration: configuration,
            compact: compact,
            theme: theme,
            isEnabled: isEnabled
        )
    }
}

private struct AzulejoSecondaryButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let compact: Bool
    let theme: EccoTheme
    let isEnabled: Bool
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(compact ? EccoTypography.bodySm.weight(.medium) : EccoTypography.labelLg)
            .foregroundColor(isEnabled ? theme.onSurface : theme.outline)
            .padding(.horizontal, compact ? 11 : 14)
            .padding(.vertical, compact ? 6 : 8)
            .background(
                configuration.isPressed
                    ? theme.surfaceContainer
                    : (isHovered && isEnabled ? theme.surfaceContainerLow : theme.surfaceContainerLowest)
            )
            .cornerRadius(EccoRadius.sm)
            .overlay(
                RoundedRectangle(cornerRadius: EccoRadius.sm)
                    .stroke(
                        (isHovered && isEnabled) ? theme.primary : theme.outlineVariant,
                        lineWidth: 1
                    )
            )
            .animation(EccoMotion.stateChange, value: isHovered)
            .onHover { isHovered = $0 }
    }
}

struct AzulejoDestructiveButtonStyle: ButtonStyle {
    var compact: Bool = false
    @Environment(\.eccoTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        AzulejoDestructiveButtonBody(
            configuration: configuration,
            compact: compact,
            theme: theme,
            isEnabled: isEnabled
        )
    }
}

private struct AzulejoDestructiveButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let compact: Bool
    let theme: EccoTheme
    let isEnabled: Bool
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(compact ? EccoTypography.bodySm.weight(.semibold) : EccoTypography.labelLg)
            .foregroundColor(isEnabled ? theme.onErrorContainer : theme.outline)
            .padding(.horizontal, compact ? 11 : 14)
            .padding(.vertical, compact ? 6 : 8)
            .background(
                isEnabled
                    ? (isHovered ? theme.error.opacity(0.22) : theme.errorContainer)
                    : theme.surfaceContainerHighest
            )
            .cornerRadius(EccoRadius.sm)
            .overlay(
                RoundedRectangle(cornerRadius: EccoRadius.sm)
                    .stroke(isEnabled ? theme.error.opacity(0.45) : theme.outlineVariant, lineWidth: 1)
            )
            .animation(EccoMotion.stateChange, value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private struct AzulejoCardModifier: ViewModifier {
    let interactive: Bool
    let isSelected: Bool
    let cornerRadius: CGFloat
    @Environment(\.eccoTheme) private var theme
    @State private var isHovered = false

    private var borderColor: Color {
        if isSelected || (interactive && isHovered) {
            return theme.primary
        }
        return theme.outlineVariant
    }

    private var borderWidth: CGFloat {
        isSelected ? 1.5 : 1
    }

    func body(content: Content) -> some View {
        content
            .background(
                isSelected
                    ? (theme.isDark ? theme.surfaceContainerHigh : theme.surfaceContainerLowest)
                    : theme.surfaceContainerLowest
            )
            .cornerRadius(cornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(borderColor, lineWidth: borderWidth)
            )
            .shadow(
                color: theme.shadow.opacity((interactive && isHovered) ? (theme.isDark ? 0.35 : 0.08) : 0.0),
                radius: (interactive && isHovered) ? 8 : 0,
                x: 0,
                y: (interactive && isHovered) ? 3 : 0
            )
            .offset(y: (interactive && isHovered) ? -1.5 : 0)
            .animation(EccoMotion.stateChange, value: isHovered)
            .onHover { hovering in
                if interactive {
                    isHovered = hovering
                }
            }
    }
}

extension View {
    func azulejoCard(
        interactive: Bool = false,
        isSelected: Bool = false,
        cornerRadius: CGFloat = EccoRadius.md
    ) -> some View {
        modifier(
            AzulejoCardModifier(
                interactive: interactive,
                isSelected: isSelected,
                cornerRadius: cornerRadius
            )
        )
    }
}
