import EccoCore
import SwiftUI

struct EccoVoiceStageView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var voiceController: VoiceController
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        if viewModel.isVoiceModeActive || voiceController.phase != .idle {
            HStack(spacing: 16) {
                Button {
                    viewModel.handleEccoOrbTap()
                } label: {
                    EccoBouncingOrbView(
                        phase: voiceController.phase,
                        inputLevel: voiceController.inputAudioLevel,
                        outputLevel: voiceController.outputAudioLevel,
                        hasDetectedSpeech: voiceController.hasDetectedSpeech
                    )
                }
                .buttonStyle(.plain)
                .help(orbTooltip)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(headlineText)
                            .font(EccoTypography.titleMd)
                            .foregroundColor(theme.onSurface)

                        Text("LFM3-Omni")
                            .font(EccoTypography.labelMd)
                            .foregroundColor(theme.onSecondaryContainer)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(theme.secondaryContainer)
                            .cornerRadius(EccoRadius.sm)
                    }

                    Text(subtitleText)
                        .font(EccoTypography.bodySm)
                        .foregroundColor(theme.onSurfaceVariant)
                        .lineLimit(2)

                    if viewModel.hasMultipleVoices {
                        HStack(spacing: 8) {
                            Picker(
                                "Voice",
                                selection: Binding(
                                    get: { viewModel.activeVoiceOption.id },
                                    set: { newID in
                                        if let match = viewModel.availableVoices.first(where: { $0.id == newID }) {
                                            viewModel.selectVoice(match)
                                        }
                                    }
                                )
                            ) {
                                ForEach(viewModel.availableVoices) { voice in
                                    Text(voice.displayName).tag(voice.id)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 165)

                            Button {
                                viewModel.previewSelectedVoice()
                            } label: {
                                Label("Preview", systemImage: "play.fill")
                            }
                            .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                            .disabled(voiceController.phase == .listening || voiceController.phase == .transcribing)
                        }
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 8) {
                    switch voiceController.phase {
                    case .listening:
                        HStack(spacing: 8) {
                            Button("Cancel") {
                                viewModel.cancelVoiceInput()
                            }
                            .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))

                            Button("Done") {
                                viewModel.handleEccoOrbTap()
                            }
                            .buttonStyle(AzulejoPrimaryButtonStyle(compact: true))
                        }
                    case .transcribing, .thinking:
                        Button("Stop") {
                            if voiceController.isPreparingSpeech {
                                viewModel.stopSpeaking()
                            } else {
                                viewModel.stopGenerating()
                            }
                        }
                        .buttonStyle(AzulejoDestructiveButtonStyle(compact: true))
                    case .speaking:
                        HStack(spacing: 8) {
                            Button("Interrupt & Talk") {
                                viewModel.handleEccoOrbTap()
                            }
                            .buttonStyle(AzulejoPrimaryButtonStyle(compact: true))

                            Button("Stop") {
                                viewModel.stopSpeaking()
                            }
                            .buttonStyle(AzulejoSecondaryButtonStyle(compact: true))
                        }
                    case .idle:
                        HStack(spacing: 8) {
                            Button {
                                viewModel.handleEccoOrbTap()
                            } label: {
                                Label("Talk", systemImage: "mic.fill")
                            }
                            .buttonStyle(AzulejoPrimaryButtonStyle(compact: true))

                            Button {
                                viewModel.exitVoiceMode()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(theme.onSurfaceVariant)
                                    .padding(6)
                                    .background(theme.surfaceContainer)
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Close voice companion")
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: EccoRadius.lg)
                    .fill(stageBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: EccoRadius.lg)
                    .stroke(stageBorder, lineWidth: 1)
            )
        }
    }

    private var stageBackground: Color {
        switch voiceController.phase {
        case .listening:
            return theme.tertiaryContainer.opacity(theme.isDark ? 0.28 : 0.42)
        case .speaking:
            return theme.primaryContainer.opacity(theme.isDark ? 0.30 : 0.45)
        case .transcribing, .thinking:
            return theme.secondaryContainer.opacity(theme.isDark ? 0.28 : 0.45)
        case .idle:
            return theme.surfaceContainerLow
        }
    }

    private var stageBorder: Color {
        switch voiceController.phase {
        case .listening:
            return theme.tertiary.opacity(0.45)
        case .speaking:
            return theme.primary.opacity(0.42)
        case .transcribing, .thinking:
            return theme.secondary.opacity(0.38)
        case .idle:
            return theme.outlineVariant
        }
    }

    private var headlineText: String {
        switch voiceController.phase {
        case .idle:
            return "Ecco is ready"
        case .listening:
            return voiceController.hasDetectedSpeech ? "Ecco hears you..." : "Ecco is listening..."
        case .transcribing:
            return "Understanding your voice..."
        case .thinking:
            return voiceController.isPreparingSpeech ? "Preparing Ecco's voice..." : "Ecco is thinking..."
        case .speaking:
            return "Ecco is speaking..."
        }
    }

    private var subtitleText: String {
        switch voiceController.phase {
        case .idle:
            return "Tap Ecco or click Talk anytime — replies stream into chat and speak aloud."
        case .listening:
            return viewModel.preferences.voiceAutoSend
                ? "Speak naturally — pause briefly when done, or click Done."
                : "Speak naturally, then click Done when finished."
        case .transcribing:
            return "Turning your voice into words privately on this Mac."
        case .thinking:
            return voiceController.isPreparingSpeech
                ? "Synthesizing your spoken reply — full text is in chat."
                : "Writing your reply in chat and preparing Ecco's voice."
        case .speaking:
            return "Tap Ecco anytime to interrupt and ask something else."
        }
    }

    private var orbTooltip: String {
        switch voiceController.phase {
        case .idle: return "Tap to talk to Ecco"
        case .listening: return "Tap when done speaking"
        case .transcribing, .thinking: return "Tap to stop"
        case .speaking: return "Tap to interrupt and talk"
        }
    }
}

struct EccoBouncingOrbView: View {
    let phase: EccoVoicePhase
    let inputLevel: Float
    let outputLevel: Float
    let hasDetectedSpeech: Bool
    @Environment(\.eccoTheme) private var theme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let level = phase == .listening ? CGFloat(inputLevel) : (phase == .speaking ? CGFloat(outputLevel) : 0)
            let params = bounceParameters(level: level)

            let rawWave = sin(t * (.pi * 2.0) / params.period)
            let bounceY = -abs(rawWave) * params.amplitude
            let stretch = 1.0 + (abs(rawWave) - 0.5) * (phase == .idle ? 0.03 : 0.08 + level * 0.10)
            let scaleX = 1.0 / sqrt(max(0.85, stretch))
            let scaleY = stretch

            let ringPulse = (t * 0.95).truncatingRemainder(dividingBy: 1.0)
            let ringScale = 0.92 + CGFloat(ringPulse) * (0.42 + level * 0.32)
            let ringOpacity = (1.0 - ringPulse) * (phase == .listening || phase == .speaking ? (0.42 + Double(level) * 0.35) : 0.0)

            let eyeLookX = eyeOffset(time: t)
            let blinkPhase = t.truncatingRemainder(dividingBy: 3.6)
            let isBlinking = blinkPhase > 3.45

            ZStack {
                // Concentric acoustic halo ring
                Circle()
                    .stroke(orbAccentColor.opacity(ringOpacity), lineWidth: 2.5)
                    .frame(width: 66, height: 66)
                    .scaleEffect(ringScale)

                Circle()
                    .fill(orbAccentColor.opacity(phase == .idle ? 0.08 : 0.16 + Double(level) * 0.18))
                    .frame(width: 68 + level * 14, height: 68 + level * 14)
                    .blur(radius: 5)

                // Soft ground shadow that shrinks slightly when Ecco bounces up
                Ellipse()
                    .fill(theme.shadow.opacity(theme.isDark ? 0.38 : 0.16))
                    .frame(width: 38 - abs(bounceY) * 0.7, height: 7)
                    .offset(y: 31)

                // Bouncing Ecco character sphere
                ZStack {
                    Circle()
                        .fill(orbGradient)
                        .frame(width: 58, height: 58)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.28), lineWidth: 1.2)
                        )
                        .shadow(color: orbAccentColor.opacity(0.32), radius: 8, x: 0, y: 4)

                    // Subtle porcelain top highlight
                    Ellipse()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.36), Color.white.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 34, height: 16)
                        .offset(y: -16)

                    // Friendly face (eyes + smile / voice arc)
                    VStack(spacing: 5) {
                        HStack(spacing: 11) {
                            eyeView(isBlinking: isBlinking, phase: phase, level: level)
                            eyeView(isBlinking: isBlinking, phase: phase, level: level)
                        }
                        .offset(x: eyeLookX, y: phase == .listening ? -1 : 0)

                        mouthView(phase: phase, level: level, time: t)
                    }
                    .offset(y: 2)
                }
                .scaleEffect(x: scaleX, y: scaleY)
                .offset(y: bounceY)
            }
            .frame(width: 82, height: 76)
        }
    }

    private func bounceParameters(level: CGFloat) -> (period: Double, amplitude: CGFloat) {
        switch phase {
        case .idle:
            return (2.6, 3.0)
        case .listening:
            return (1.15, 3.5 + level * 7.5)
        case .transcribing, .thinking:
            return (0.85, 5.0)
        case .speaking:
            return (0.95, 4.0 + level * 8.0)
        }
    }

    private func eyeOffset(time t: TimeInterval) -> CGFloat {
        switch phase {
        case .transcribing, .thinking:
            return CGFloat(sin(t * 3.4)) * 3.2
        case .listening:
            return hasDetectedSpeech ? 0 : CGFloat(sin(t * 1.4)) * 1.5
        default:
            return 0
        }
    }

    @ViewBuilder
    private func eyeView(isBlinking: Bool, phase: EccoVoicePhase, level: CGFloat) -> some View {
        if isBlinking {
            Capsule()
                .fill(Color.white.opacity(0.95))
                .frame(width: 8, height: 2.2)
        } else {
            let height: CGFloat = phase == .listening ? 8.5 + level * 2.0 : 8.0
            Capsule()
                .fill(Color.white.opacity(0.96))
                .frame(width: 6.2, height: height)
        }
    }

    @ViewBuilder
    private func mouthView(phase: EccoVoicePhase, level: CGFloat, time: Double) -> some View {
        switch phase {
        case .speaking:
            // Expressive speaking mouth capsule that opens/closes with audio energy
            let openHeight = 4.0 + level * 8.0
            Capsule()
                .fill(Color.white.opacity(0.95))
                .frame(width: 11 + level * 4, height: openHeight)
        case .listening:
            // Alert small "o" / gentle smile while listening
            let size = hasDetectedSpeech ? 5.5 + level * 3.5 : 5.0
            Circle()
                .fill(Color.white.opacity(0.92))
                .frame(width: size, height: size)
        case .transcribing, .thinking:
            // Three gentle thinking dots
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { idx in
                    let wave = sin(time * 6.0 - Double(idx) * 0.9)
                    Circle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 3.2, height: 3.2)
                        .offset(y: CGFloat(wave) * 1.4)
                }
            }
            .frame(height: 6)
        case .idle:
            EccoSmileArc()
                .stroke(Color.white.opacity(0.94), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .frame(width: 14, height: 6)
        }
    }

    private var orbAccentColor: Color {
        switch phase {
        case .idle:
            return theme.primary
        case .listening:
            return theme.tertiary
        case .transcribing, .thinking:
            return theme.secondary
        case .speaking:
            return theme.primary
        }
    }

    private var orbGradient: LinearGradient {
        switch phase {
        case .idle:
            return LinearGradient(
                colors: [theme.primary.opacity(0.90), theme.primary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .listening:
            return LinearGradient(
                colors: [theme.tertiary.opacity(0.88), theme.tertiary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .transcribing, .thinking:
            return LinearGradient(
                colors: [theme.secondary.opacity(0.90), theme.primary.opacity(0.95)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .speaking:
            return LinearGradient(
                colors: [theme.secondary, theme.primary],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

private struct EccoSmileArc: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + 1))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + 1),
            control: CGPoint(x: rect.midX, y: rect.maxY + 2)
        )
        return path
    }
}
