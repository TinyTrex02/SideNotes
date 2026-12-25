import AVFoundation
import Speech

enum DictationPhase: Equatable {
    case idle
    case preparing      // waiting for permissions or the microphone
    case listening
    case finishing      // microphone off, waiting for the last words
}

/// Microphone levels for the waveform. Separate from AppState so that only the waveform redraws.
final class DictationMeter: ObservableObject {
    static let barCount = 32
    @Published private(set) var levels = [Float](repeating: 0, count: barCount)
    @Published private(set) var startedAt: Date?

    func start() {
        levels = Array(repeating: 0, count: Self.barCount)
        startedAt = Date()
    }

    func add(_ level: Float) {
        levels.removeFirst()
        levels.append(level)
    }

    func stop() { startedAt = nil }
}

/// Joins recognition results into one transcript.
///
/// Within an utterance each result replaces the last. After a pause the recognizer can start again
/// from an empty string, so finished utterances are kept here or their words would disappear.
struct Transcript {
    private var committed = ""
    private var current = ""
    private var utteranceEnded = false

    var text: String { Self.join(committed, current) }

    mutating func update(_ new: String, utteranceEnded ended: Bool) {
        guard !new.isEmpty else {
            if ended { utteranceEnded = true }
            return
        }
        if startsOver(new) { commit() }
        current = new
        utteranceEnded = ended
    }

    mutating func commit() {
        committed = text
        current = ""
        utteranceEnded = false
    }

    private func startsOver(_ new: String) -> Bool {
        let old = Self.words(current), fresh = Self.words(new)
        guard let first = old.first, let newFirst = fresh.first else { return false }
        if utteranceEnded { return !(first == newFirst && fresh.count >= old.count) }
        // No end marker: a sudden drop to a few different words is a restart, not a correction
        return old.count >= 4 && fresh.count * 2 <= old.count && first != newFirst
    }

    private static func words(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    private static func join(_ a: String, _ b: String) -> String {
        a.isEmpty || b.isEmpty ? a + b : a + " " + b
    }
}

/// Lets the audio thread keep feeding whichever request is current
private final class RequestFeed {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func replace(with new: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        let old = request
        request = new
        lock.unlock()
        old?.endAudio()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        request?.append(buffer)
        lock.unlock()
    }
}

final class Dictation {
    let meter = DictationMeter()
    var onPhase: (DictationPhase) -> Void = { _ in }
    var onText: (String) -> Void = { _ in }
    /// Final text, plus a message when something went wrong
    var onEnd: (String, String?) -> Void = { _, _ in }

    private let recognizer = SFSpeechRecognizer() ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var engine: AVAudioEngine?
    private let feed = RequestFeed()
    private var session: UUID?
    private var taskID: UUID?
    private var task: SFSpeechRecognitionTask?
    private var transcript = Transcript()
    private var stopping = false
    private var failures = 0
    private var configObserver: NSObjectProtocol?

    var isActive: Bool { session != nil }

    func start() {
        guard session == nil else { return }
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil,
              Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            onEnd("", "Open the installed SideNotes app to dictate.")
            return
        }
        let id = UUID()
        session = id
        transcript = Transcript()
        stopping = false
        failures = 0
        onPhase(.preparing)
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.session == id else { return }
                guard status == .authorized else {
                    self.end("Allow SideNotes in Privacy & Security › Speech Recognition.")
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
                    DispatchQueue.main.async {
                        guard let self, self.session == id else { return }
                        guard allowed else {
                            self.end("Allow SideNotes in Privacy & Security › Microphone.")
                            return
                        }
                        self.record(id)
                    }
                }
            }
        }
    }

    /// Turns the microphone off and waits briefly for the last words
    func stop() {
        guard let id = session, !stopping else { return }
        guard engine != nil else { end(); return }
        stopping = true
        stopAudio()
        onPhase(.finishing)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.session == id else { return }
            self.end()
        }
    }

    /// Ends right away and keeps what was recognized so far
    func finish() { end() }

    func cancel() {
        transcript = Transcript()
        end()
    }

    // MARK: Recording

    private func record(_ id: UUID) {
        guard let recognizer, recognizer.isAvailable else {
            end("Speech recognition is unavailable right now.")
            return
        }
        // A new engine each time picks up the current input device
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            end("No microphone was found.")
            return
        }
        self.engine = engine
        listen(id, recognizer)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [feed, weak meter] buffer, _ in
            feed.append(buffer)
            let level = Self.level(buffer)
            DispatchQueue.main.async { meter?.add(level) }
        }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.session == id, !self.stopping else { return }
            self.end("The microphone changed. Start again to continue.")
        }
        do {
            try engine.start()
        } catch {
            end("Couldn’t start the microphone.")
            return
        }
        meter.start()
        onPhase(.listening)
    }

    private func listen(_ id: UUID, _ recognizer: SFSpeechRecognizer) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        feed.replace(with: request)
        let current = UUID()
        taskID = current
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.session == id, self.taskID == current else { return }
                self.handle(result, error, id, recognizer)
            }
        }
    }

    private func handle(_ result: SFSpeechRecognitionResult?, _ error: Error?,
                        _ id: UUID, _ recognizer: SFSpeechRecognizer) {
        if let result {
            let text = result.bestTranscription.formattedString
            transcript.update(text, utteranceEnded: result.speechRecognitionMetadata != nil)
            if !text.isEmpty { failures = 0 }
            onText(transcript.text)
        }
        guard error != nil || result?.isFinal == true else { return }
        if stopping { end(); return }

        // Recognition ends by itself after long silences or time limits. Carry on until told to stop.
        transcript.commit()
        if error != nil { failures += 1 }
        guard failures < 4 else {
            end("Speech recognition stopped. Try again.")
            return
        }
        taskID = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.session == id, !self.stopping else { return }
            self.listen(id, recognizer)
        }
    }

    private func stopAudio() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        feed.replace(with: nil)
        meter.stop()
    }

    private func end(_ message: String? = nil) {
        guard session != nil else { return }
        session = nil
        taskID = nil
        stopAudio()
        task?.cancel()
        task = nil
        let text = transcript.text
        transcript = Transcript()
        onPhase(.idle)
        onEnd(text, message)
    }

    /// Loudness from 0 to 1, on a decibel scale so that quiet speech still shows
    private static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let db = 20 * log10(max(sqrt(sum / Float(buffer.frameLength)), 0.000_01))
        return min(1, max(0, (db + 55) / 45))
    }
}
