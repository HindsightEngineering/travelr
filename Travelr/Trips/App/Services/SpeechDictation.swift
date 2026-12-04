import AVFoundation
import Foundation
import Speech

/// Live speech-to-text for the "Describe your trip" mic button.
/// Uses on-device recognition when the device supports it; audio is never stored.
@MainActor
@Observable
final class SpeechDictation {
    enum State: Equatable {
        case idle, listening
        case unavailable(String)
    }

    private(set) var state: State = .idle
    /// Live transcript while listening (partial results update it).
    private(set) var transcript = ""

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    var isListening: Bool { state == .listening }

    func toggle() async {
        if isListening { stop() } else { await start() }
    }

    func start() async {
        guard !isListening else { return }
        guard await Self.requestSpeechAuthorization() else {
            state = .unavailable(String(localized: "Turn on Speech Recognition for We Should Go in Settings to use the mic."))
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .unavailable(String(localized: "Turn on Microphone access for We Should Go in Settings to use the mic."))
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            state = .unavailable(String(localized: "Speech recognition isn't available right now."))
            return
        }

        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            #endif

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            request.addsPunctuation = true
            self.request = request

            let input = engine.inputNode
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0), block: Self.tap(appendingTo: request))
            engine.prepare()
            try engine.start()

            transcript = ""
            state = .listening
            task = recognizer.recognitionTask(with: request, resultHandler: Self.resultHandler { [weak self] text, isFinal, failed in
                guard let self else { return }
                if let text { self.transcript = text }
                if isFinal || failed { self.stop() }
            })
        } catch {
            stop()
            state = .unavailable(String(localized: "Couldn't start the microphone."))
        }
    }

    func stop() {
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
        if state == .listening { state = .idle }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    // Audio and recognition callbacks arrive on background threads, so they're built nonisolated
    // and only hop to the main actor with plain values.

    nonisolated private static func tap(appendingTo request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }

    nonisolated private static func resultHandler(
        _ update: @escaping @MainActor (String?, Bool, Bool) -> Void
    ) -> (SFSpeechRecognitionResult?, (any Error)?) -> Void {
        { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in update(text, isFinal, failed) }
        }
    }

    nonisolated private static func requestSpeechAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }
}
