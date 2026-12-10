import AVFoundation
import Foundation
import Observation
import Speech

@Observable
@MainActor
final class VoiceAskService {
    var isListening: Bool = false
    var isThinking: Bool = false
    var isSpeaking: Bool = false
    var liveTranscript: String = ""
    var lastQuestion: String = ""
    var lastAnswer: String = ""
    var lastCitations: [AskCitation] = []
    var errorMessage: String?
    var speakAnswersAloud: Bool = true

    @ObservationIgnored nonisolated(unsafe) private var audioEngine: AVAudioEngine?
    @ObservationIgnored nonisolated(unsafe) private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored nonisolated(unsafe) private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored nonisolated(unsafe) private var speechSynthesizer: AVSpeechSynthesizer?
    @ObservationIgnored private var speechDelegate: SpeechDelegateProxy?

    init() {
        let synth = AVSpeechSynthesizer()
        let proxy = SpeechDelegateProxy { [weak self] in
            Task { @MainActor [weak self] in
                self?.isSpeaking = false
            }
        }
        synth.delegate = proxy
        self.speechSynthesizer = synth
        self.speechDelegate = proxy
    }

    deinit {
        recognitionTask?.cancel()
        recognitionRequest?.endAudio()
        if let engine = audioEngine, engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        speechSynthesizer?.stopSpeaking(at: .immediate)
    }

    // MARK: - Listening Lifecycle

    func startListening() async {
        errorMessage = nil
        stopSpeaking()
        teardownCapture()

        let permissionsOK = await requestPermissions()
        guard permissionsOK else { return }

        guard let recognizer = preferredRecognizer(), recognizer.isAvailable else {
            errorMessage = "Speech recognition is temporarily unavailable on this device. You can type your question below."
            return
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.duckOthers, .defaultToSpeaker, .allowBluetoothA2DP]
            )
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "Could not activate microphone (\(error.localizedDescription))."
            return
        }

        guard session.isInputAvailable else {
            errorMessage = "No microphone input is available on this device. Type your question below instead."
            restorePlaybackSession()
            return
        }

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if #available(iOS 17.0, *), recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = false
        }

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            errorMessage = "Microphone audio format is unavailable. Type your question below instead."
            restorePlaybackSession()
            return
        }

        liveTranscript = ""
        audioEngine = engine
        recognitionRequest = request

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            teardownCapture()
            restorePlaybackSession()
            errorMessage = "Could not start audio capture (\(error.localizedDescription))."
            return
        }

        isListening = true

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errMessage = error?.localizedDescription

            Task { @MainActor [weak self] in
                guard let self else { return }
                if let text, !text.isEmpty {
                    self.liveTranscript = text
                }
                if isFinal {
                    self.stopListeningOnly()
                } else if let errMessage, self.isListening {
                    // Ignore routine cancellation errors when user stops manually
                    if !errMessage.lowercased().contains("cancel") {
                        self.errorMessage = errMessage
                    }
                    self.stopListeningOnly()
                }
            }
        }
    }

    func stopListeningAndSubmit(scope: AskAIService.Scope) async {
        stopListeningOnly()
        let query = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            errorMessage = "Didn't catch a question. Tap the mic and speak, or type below."
            return
        }
        await submitQuestion(query, scope: scope)
    }

    func submitQuestion(_ rawQuestion: String, scope: AskAIService.Scope) async {
        let cleaned = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        stopListeningOnly()
        stopSpeaking()
        errorMessage = nil
        lastQuestion = cleaned
        liveTranscript = cleaned
        isThinking = true

        let response = await AskAIService.ask(question: cleaned, scope: scope)

        isThinking = false
        lastAnswer = response.answer
        lastCitations = response.citations

        if speakAnswersAloud && !response.answer.isEmpty {
            speak(response.answer)
        }
    }

    func stopListeningOnly() {
        isListening = false
        teardownCapture()
        restorePlaybackSession()
    }

    // MARK: - Spoken TTS Reply

    func speak(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let synth = speechSynthesizer else { return }

        restorePlaybackSession()
        if synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
        }

        // Clean light markdown markers for natural spoken delivery
        let spokenText = trimmed
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "## ", with: "")
            .replacingOccurrences(of: "# ", with: "")
            .replacingOccurrences(of: "`", with: "")

        let utterance = AVSpeechUtterance(string: spokenText)
        let langCode = containsCJK(spokenText) ? "zh-CN" : "en-US"
        utterance.voice = AVSpeechSynthesisVoice(language: langCode)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        isSpeaking = true
        synth.speak(utterance)
    }

    func stopSpeaking() {
        if speechSynthesizer?.isSpeaking == true {
            speechSynthesizer?.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    func reset() {
        stopListeningOnly()
        stopSpeaking()
        isThinking = false
        liveTranscript = ""
        errorMessage = nil
    }

    // MARK: - Private Helpers

    private func teardownCapture() {
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil

        if let engine = audioEngine {
            if engine.isRunning {
                engine.stop()
            }
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
    }

    private func restorePlaybackSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.allowAirPlay, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            // Non-fatal fallback
        }
    }

    private func requestPermissions() async -> Bool {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            errorMessage = "Speech recognition permission is required for Voice Ask. Enable it in iOS Settings → PodLocal, or type your question below."
            return false
        }

        let micGranted = await AVAudioApplication.requestRecordPermission()
        guard micGranted else {
            errorMessage = "Microphone permission is required for Voice Ask. Enable it in iOS Settings → PodLocal, or type your question below."
            return false
        }
        return true
    }

    private func preferredRecognizer() -> SFSpeechRecognizer? {
        if let current = SFSpeechRecognizer(locale: Locale.current), current.isAvailable {
            return current
        }
        return SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    private func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
        }
    }
}

// MARK: - AVSpeechSynthesizerDelegate Proxy

private final class SpeechDelegateProxy: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let onFinish: @Sendable () -> Void

    init(onFinish: @escaping @Sendable () -> Void) {
        self.onFinish = onFinish
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onFinish()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onFinish()
    }
}
