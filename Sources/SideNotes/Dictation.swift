import AVFoundation
import Speech

final class Dictation {
    private let recognizer = SFSpeechRecognizer()
    private let engine = AVAudioEngine()
    private var session: UUID?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var latest = ""
    private var completion: ((String, String?) -> Void)?

    func start(update: @escaping (String) -> Void, completion: @escaping (String, String?) -> Void) {
        guard session == nil else { return }
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil,
              Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            completion("", "Open the installed SideNotes app to dictate.")
            return
        }
        let id = UUID()
        session = id
        self.completion = completion
        update("Waiting for permissions…")
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.session == id else { return }
                guard status == .authorized else {
                    self.finish("Allow SideNotes in Privacy & Security → Speech Recognition.")
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
                    DispatchQueue.main.async {
                        guard let self, self.session == id else { return }
                        guard allowed else {
                            self.finish("Allow SideNotes in Privacy & Security → Microphone.")
                            return
                        }
                        self.record(id, update: update)
                    }
                }
            }
        }
    }

    private func record(_ id: UUID, update: @escaping (String) -> Void) {
        guard let recognizer, recognizer.isAvailable else {
            finish("Speech recognition is unavailable.")
            return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            finish("No microphone input is available.")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        do {
            try engine.start()
        } catch {
            finish("Couldn’t start the microphone.")
            return
        }
        update("Listening…")
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.session == id else { return }
                if let text = result?.bestTranscription.formattedString, !text.isEmpty {
                    self.latest = text
                    if self.request != nil { update(text) }
                }
                if result?.isFinal == true || error != nil {
                    self.finish(error == nil || self.request == nil ? "No speech was recognized." : "Speech recognition stopped. Try again.")
                }
            }
        }
    }

    func stop(update: (String) -> Void) {
        guard let id = session else { return }
        guard request != nil else {
            if task == nil { finish() }
            return
        }
        stopAudio()
        update("Finishing dictation…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.session == id else { return }
            self.finish("No speech was recognized.")
        }
    }

    private func stopAudio() {
        guard let request else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request.endAudio()
        self.request = nil
    }

    func finish(_ message: String? = nil) {
        guard session != nil else { return }
        session = nil
        stopAudio()
        task?.cancel()
        task = nil
        let text = latest
        latest = ""
        let done = completion
        completion = nil
        done?(text, text.isEmpty ? message : nil)
    }
}
