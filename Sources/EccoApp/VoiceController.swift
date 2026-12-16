import AppKit
import AVFoundation
import EccoCore
import Foundation

enum EccoVoicePhase: Equatable {
    case idle
    case listening
    case transcribing
    case thinking
    case speaking
}

private final class PCMRecorderBuffer {
    private let lock = NSLock()
    private let converter: AVAudioConverter
    private let targetFormat: AVAudioFormat
    private var samples: [Float] = []
    private let maxSamples = 16_000 * 45 // 45s cap

    private var lastLevelDispatchTime: CFAbsoluteTime = 0
    private var speechActiveFrames: Int = 0
    private var hasDetectedSpeechFlag: Bool = false
    private var silenceStartTime: CFAbsoluteTime?
    private var didTriggerAutoStop: Bool = false
    private let autoSendEnabled: Bool

    init?(inputFormat: AVAudioFormat, autoSendEnabled: Bool) {
        guard let target = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            return nil
        }
        guard let conv = AVAudioConverter(from: inputFormat, to: target) else {
            return nil
        }
        self.converter = conv
        self.targetFormat = target
        self.autoSendEnabled = autoSendEnabled
        self.samples.reserveCapacity(16_000 * 12)
    }

    struct TapUpdate {
        let normalizedLevel: Float?
        let speechJustDetected: Bool
        let shouldAutoStop: Bool
    }

    func append(buffer: AVAudioPCMBuffer) -> TapUpdate {
        let ratio = 16_000.0 / max(buffer.format.sampleRate, 1.0)
        let outCapacity = AVAudioFrameCount(max(1, Int((Double(buffer.frameLength) * ratio).rounded(.up)) + 32))
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            return TapUpdate(normalizedLevel: nil, speechJustDetected: false, shouldAutoStop: false)
        }

        var didProvideInput = false
        var convError: NSError?
        let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
            if didProvideInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            didProvideInput = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard status != .error, convError == nil,
              let channelData = outBuffer.floatChannelData?[0],
              outBuffer.frameLength > 0 else {
            return TapUpdate(normalizedLevel: nil, speechJustDetected: false, shouldAutoStop: false)
        }

        let count = Int(outBuffer.frameLength)
        var sumSquares: Float = 0
        for idx in 0..<count {
            let s = channelData[idx]
            sumSquares += s * s
        }
        let rms = sqrtf(sumSquares / Float(count))
        let normalized = min(max((rms - 0.004) / 0.11, 0), 1)

        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }

        let remaining = max(0, maxSamples - samples.count)
        if remaining > 0 {
            let appendCount = min(count, remaining)
            samples.append(contentsOf: UnsafeBufferPointer(start: channelData, count: appendCount))
        }

        var speechJustDetected = false
        var shouldAutoStop = false

        if rms > 0.015 {
            speechActiveFrames += count
            silenceStartTime = nil
            if !hasDetectedSpeechFlag && speechActiveFrames >= 2_400 { // ~150ms of speech
                hasDetectedSpeechFlag = true
                speechJustDetected = true
            }
        } else if hasDetectedSpeechFlag && autoSendEnabled {
            if rms < 0.010 {
                if let start = silenceStartTime {
                    let silenceCutoff: Double = speechActiveFrames >= 5_600 ? 0.95 : 1.15
                    if now - start >= silenceCutoff && !didTriggerAutoStop {
                        didTriggerAutoStop = true
                        shouldAutoStop = true
                    }
                } else {
                    silenceStartTime = now
                }
            }
        }

        var dispatchedLevel: Float? = nil
        if now - lastLevelDispatchTime >= 0.04 {
            lastLevelDispatchTime = now
            dispatchedLevel = normalized
        }

        return TapUpdate(
            normalizedLevel: dispatchedLevel,
            speechJustDetected: speechJustDetected,
            shouldAutoStop: shouldAutoStop
        )
    }

    func drainSamples() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        let out = samples
        samples.removeAll(keepingCapacity: false)
        return out
    }
}

@MainActor
final class VoiceController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var phase: EccoVoicePhase = .idle
    @Published var inputAudioLevel: Float = 0
    @Published var outputAudioLevel: Float = 0
    @Published var hasDetectedSpeech: Bool = false
    @Published var isPreparingSpeech: Bool = false
    @Published var speakingMessageID: UUID? = nil
    @Published var permissionErrorNeedsSettings: Bool = false

    var isListening: Bool { phase == .listening }
    var isSpeaking: Bool { phase == .speaking || isPreparingSpeech }

    var onRecordedWAV: ((Data, Bool) -> Void)?
    var onVoiceError: ((String, Bool) -> Void)?
    var onVoiceNotice: ((String) -> Void)?

    private var audioEngine: AVAudioEngine?
    private var recorderBuffer: PCMRecorderBuffer?
    private var noSpeechTimer: Task<Void, Never>?
    private var activeAutoSend: Bool = true
    private var hasFinalizedCurrentSession: Bool = false
    private var listeningSessionID: UInt64 = 0
    private var isStartingListening: Bool = false

    private var audioPlayer: AVAudioPlayer?
    private var playbackTask: Task<Void, Never>?
    private var meterTask: Task<Void, Never>?
    private var playbackContinuation: CheckedContinuation<Void, Never>?

    // MARK: - Recording (Liquid ASR Input)

    func startListening(autoSend: Bool) {
        guard phase != .listening && !isStartingListening else { return }
        stopSpeaking()
        permissionErrorNeedsSettings = false
        isStartingListening = true
        activeAutoSend = autoSend

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isStartingListening = false }

            let granted = await self.requestMicrophonePermission()
            guard granted else { return }
            self.beginRecordingSession(autoSend: autoSend)
        }
    }

    func stopListening(commit: Bool) {
        guard phase == .listening || audioEngine != nil else { return }
        guard !hasFinalizedCurrentSession else { return }
        hasFinalizedCurrentSession = true

        let recordedSamples = recorderBuffer?.drainSamples() ?? []
        let shouldAutoSend = activeAutoSend
        teardownRecordingResources()

        if commit && recordedSamples.count >= 3_200 { // >= 0.2s of 16 kHz audio
            let wavData = WAVEncoder.encodeFloatMono(samples: recordedSamples, sampleRate: 16_000)
            onRecordedWAV?(wavData, shouldAutoSend)
        } else {
            phase = .idle
        }
    }

    func cancelListening() {
        stopListening(commit: false)
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            _ = NSWorkspace.shared.open(url)
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        switch micStatus {
        case .authorized:
            return true
        case .notDetermined:
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            if !allowed {
                reportPermissionError("Microphone access is off for Ecco. Enable it in System Settings → Privacy & Security → Microphone to talk to Ecco.")
                return false
            }
            return true
        case .denied, .restricted:
            reportPermissionError("Microphone access is off for Ecco. Enable it in System Settings → Privacy & Security → Microphone to talk to Ecco.")
            return false
        @unknown default:
            reportPermissionError("Microphone access is unavailable on this Mac.")
            return false
        }
    }

    private func reportPermissionError(_ message: String) {
        permissionErrorNeedsSettings = true
        phase = .idle
        onVoiceError?(message, true)
    }

    private func beginRecordingSession(autoSend: Bool) {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            permissionErrorNeedsSettings = false
            phase = .idle
            onVoiceError?("No working microphone was detected on this Mac.", false)
            return
        }

        guard let recBuffer = PCMRecorderBuffer(inputFormat: inputFormat, autoSendEnabled: autoSend) else {
            permissionErrorNeedsSettings = false
            phase = .idle
            onVoiceError?("Could not configure audio recording for this Mac's microphone.", false)
            return
        }

        listeningSessionID &+= 1
        let sessionID = listeningSessionID
        hasFinalizedCurrentSession = false
        activeAutoSend = autoSend
        hasDetectedSpeech = false
        inputAudioLevel = 0
        recorderBuffer = recBuffer
        audioEngine = engine

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self, weak recBuffer] buffer, _ in
            guard let recBuffer else { return }
            let update = recBuffer.append(buffer: buffer)
            if update.normalizedLevel != nil || update.speechJustDetected || update.shouldAutoStop {
                Task { @MainActor [weak self] in
                    guard let self, self.listeningSessionID == sessionID, self.phase == .listening, !self.hasFinalizedCurrentSession else {
                        return
                    }
                    if let level = update.normalizedLevel {
                        self.inputAudioLevel = level
                    }
                    if update.speechJustDetected {
                        self.hasDetectedSpeech = true
                        self.noSpeechTimer?.cancel()
                        self.noSpeechTimer = nil
                    }
                    if update.shouldAutoStop {
                        self.stopListening(commit: true)
                    }
                }
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            audioEngine = nil
            recorderBuffer = nil
            permissionErrorNeedsSettings = false
            phase = .idle
            onVoiceError?("Could not start the microphone: \(error.localizedDescription)", false)
            return
        }

        phase = .listening
        startNoSpeechTimer(for: sessionID)
    }

    private func startNoSpeechTimer(for sessionID: UInt64) {
        noSpeechTimer?.cancel()
        noSpeechTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            guard let self, self.listeningSessionID == sessionID, self.phase == .listening, !self.hasFinalizedCurrentSession else {
                return
            }
            if !self.hasDetectedSpeech {
                self.cancelListening()
                self.onVoiceNotice?("Didn't hear anything — tap Ecco when you're ready to speak.")
            }
        }
    }

    private func teardownRecordingResources() {
        noSpeechTimer?.cancel()
        noSpeechTimer = nil

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            if engine.isRunning {
                engine.stop()
            }
        }
        audioEngine = nil
        recorderBuffer = nil
        inputAudioLevel = 0
        hasDetectedSpeech = false
    }

    // MARK: - Playback (Liquid 24 kHz WAV Output)

    func speakChunks(
        _ chunks: [String],
        messageID: UUID?,
        synthesizer: @escaping (String) async throws -> Data
    ) {
        let nonEmpty = chunks
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else {
            phase = .idle
            speakingMessageID = nil
            return
        }

        stopSpeaking()
        isPreparingSpeech = true
        phase = .thinking
        speakingMessageID = messageID
        outputAudioLevel = 0

        playbackTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.stopActiveAudioPlayer()
                self.outputAudioLevel = 0
                self.speakingMessageID = nil
                self.isPreparingSpeech = false
                if self.phase == .speaking || self.phase == .thinking {
                    self.phase = .idle
                }
                self.playbackTask = nil
            }

            do {
                var nextPrefetch: Task<Data, Error>? = Task {
                    try await synthesizer(nonEmpty[0])
                }

                for idx in nonEmpty.indices {
                    try Task.checkCancellation()
                    guard let currentFetch = nextPrefetch else { break }
                    let wavData = try await currentFetch.value
                    try Task.checkCancellation()

                    if idx + 1 < nonEmpty.count {
                        let nextText = nonEmpty[idx + 1]
                        nextPrefetch = Task {
                            try await synthesizer(nextText)
                        }
                    } else {
                        nextPrefetch = nil
                    }

                    try await self.playWAVData(wavData)
                }
            } catch is CancellationError {
                // Expected on user interruption
            } catch {
                self.onVoiceError?("Could not play voice reply: \(error.localizedDescription)", false)
            }
        }
    }

    func stopSpeaking() {
        let wasPreparing = isPreparingSpeech
        isPreparingSpeech = false
        playbackTask?.cancel()
        playbackTask = nil
        stopActiveAudioPlayer()
        outputAudioLevel = 0
        speakingMessageID = nil
        if phase == .speaking || wasPreparing {
            phase = .idle
        }
    }

    private func playWAVData(_ data: Data) async throws {
        try Task.checkCancellation()
        stopActiveAudioPlayer()

        let player = try AVAudioPlayer(data: data)
        player.delegate = self
        player.isMeteringEnabled = true
        player.prepareToPlay()
        self.audioPlayer = player

        guard player.play() else {
            self.audioPlayer = nil
            return
        }
        isPreparingSpeech = false
        phase = .speaking

        meterTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let active = self.audioPlayer, active.isPlaying else { break }
                active.updateMeters()
                let power = active.averagePower(forChannel: 0) // -160...0 dB
                let normalized = min(max((power + 46.0) / 42.0, 0), 1)
                self.outputAudioLevel = normalized
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
        }

        await withCheckedContinuation { continuation in
            self.playbackContinuation = continuation
        }

        meterTask?.cancel()
        meterTask = nil
        outputAudioLevel = 0
    }

    private func stopActiveAudioPlayer() {
        meterTask?.cancel()
        meterTask = nil
        if let player = audioPlayer {
            player.delegate = nil
            if player.isPlaying {
                player.stop()
            }
        }
        audioPlayer = nil
        resumePlaybackContinuation()
    }

    private func resumePlaybackContinuation() {
        let cont = playbackContinuation
        playbackContinuation = nil
        cont?.resume()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.audioPlayer = nil
            self?.resumePlaybackContinuation()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            self?.audioPlayer = nil
            self?.resumePlaybackContinuation()
        }
    }
}
