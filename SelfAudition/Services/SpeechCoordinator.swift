import AVFoundation
import Foundation
import Speech

final class SpeechCoordinator: NSObject, ObservableObject {
    struct SpeechStyle {
        let rate: Float
        let pitchMultiplier: Float
        let variationStrength: Float
        let naturalPauses: Bool
        let volume: Float
    }

    @Published var transcript: String = ""

    var onTranscriptUpdate: ((String) -> Void)?

    private let audioEngine = AVAudioEngine()
    private let speechSynthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer = SFSpeechRecognizer(locale: Locale.current)
    private var completionByUtteranceID: [ObjectIdentifier: () -> Void] = [:]
    private var audioPlayerCompletion: (() -> Void)?

    override init() {
        super.init()
        speechSynthesizer.delegate = self
    }

    func requestPermissions() async -> Bool {
        let speechGranted = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }

        let micGranted = await withCheckedContinuation { continuation in
            if #available(iOS 17.0, *) {
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            } else {
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }

        return speechGranted && micGranted
    }

    func startListening() throws {
        stopListening()

        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(
            .playAndRecord,
            mode: .measurement,
            options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP]
        )
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

        let recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        recognitionRequest.shouldReportPartialResults = true
        recognitionRequest.requiresOnDeviceRecognition = false
        self.recognitionRequest = recognitionRequest

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()

        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self else { return }

            if let result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.transcript = text
                    self.onTranscriptUpdate?(text)
                }
            }

            if error != nil {
                self.stopListening()
            }
        }
    }

    func stopListening() {
        recognitionTask?.cancel()
        recognitionTask = nil

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        if audioEngine.isRunning {
            audioEngine.stop()
        }

        audioEngine.inputNode.removeTap(onBus: 0)
    }

    func speak(
        _ text: String,
        voiceIdentifier: String?,
        style: SpeechStyle,
        completion: (() -> Void)? = nil
    ) {
        let preparedSegments = splitIntoSegments(text, naturalPauses: style.naturalPauses)
        guard !preparedSegments.isEmpty else {
            completion?()
            return
        }

        speakSegment(
            index: 0,
            segments: preparedSegments,
            voiceIdentifier: voiceIdentifier,
            style: style,
            completion: completion
        )
    }

    func speak(
        _ text: String,
        voiceIdentifier: String?,
        rate: Float = AVSpeechUtteranceDefaultSpeechRate,
        completion: (() -> Void)? = nil
    ) {
        let style = SpeechStyle(
            rate: rate,
            pitchMultiplier: 1.0,
            variationStrength: 0,
            naturalPauses: false,
            volume: 1.0
        )
        speak(text, voiceIdentifier: voiceIdentifier, style: style, completion: completion)
    }

    func stopSpeaking() {
        speechSynthesizer.stopSpeaking(at: .immediate)
        audioPlayer?.stop()
        audioPlayer = nil
        audioPlayerCompletion = nil
        completionByUtteranceID.removeAll()
    }

    func playAudioFile(at url: URL, completion: (() -> Void)? = nil) {
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            audioPlayer = player
            audioPlayerCompletion = completion
            player.play()
        } catch {
            completion?()
        }
    }
}

extension SpeechCoordinator: AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        let completion = completionByUtteranceID.removeValue(forKey: key)
        completion?()
    }
}

extension SpeechCoordinator: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        audioPlayerCompletion?()
        audioPlayerCompletion = nil
        audioPlayer = nil
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        audioPlayerCompletion?()
        audioPlayerCompletion = nil
        audioPlayer = nil
    }
}

private extension SpeechCoordinator {
    func speakSegment(
        index: Int,
        segments: [String],
        voiceIdentifier: String?,
        style: SpeechStyle,
        completion: (() -> Void)?
    ) {
        guard index < segments.count else {
            completion?()
            return
        }

        let segmentText = segments[index]
        let utterance = AVSpeechUtterance(string: segmentText)
        utterance.rate = max(0.3, min(0.62, style.rate + segmentRateOffset(for: segmentText, variation: style.variationStrength)))
        utterance.pitchMultiplier = max(0.8, min(1.25, style.pitchMultiplier + segmentPitchOffset(for: segmentText, variation: style.variationStrength)))
        utterance.volume = max(0.5, min(1.0, style.volume))
        utterance.preUtteranceDelay = index == 0 ? 0 : 0.02
        utterance.postUtteranceDelay = segmentPause(for: segmentText, variation: style.variationStrength)

        if let voiceIdentifier, !voiceIdentifier.isEmpty {
            utterance.voice = AVSpeechSynthesisVoice(identifier: voiceIdentifier)
        }

        let key = ObjectIdentifier(utterance)
        completionByUtteranceID[key] = { [weak self] in
            self?.speakSegment(
                index: index + 1,
                segments: segments,
                voiceIdentifier: voiceIdentifier,
                style: style,
                completion: completion
            )
        }

        speechSynthesizer.speak(utterance)
    }

    func splitIntoSegments(_ text: String, naturalPauses: Bool) -> [String] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        guard naturalPauses else { return [cleaned] }

        let pattern = #"[^.!?;:]+[.!?;:]?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return [cleaned]
        }

        let nsText = cleaned as NSString
        let matches = regex.matches(in: cleaned, range: NSRange(location: 0, length: nsText.length))
        let segments = matches.map {
            nsText.substring(with: $0.range).trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }

        return segments.isEmpty ? [cleaned] : segments
    }

    func segmentRateOffset(for text: String, variation: Float) -> Float {
        guard variation > 0 else { return 0 }
        if text.hasSuffix("?") { return -0.015 * variation }
        if text.hasSuffix("!") { return 0.01 * variation }
        if text.count > 60 { return -0.01 * variation }
        return 0
    }

    func segmentPitchOffset(for text: String, variation: Float) -> Float {
        guard variation > 0 else { return 0 }
        if text.hasSuffix("?") { return 0.08 * variation }
        if text.hasSuffix("!") { return 0.05 * variation }
        return 0.015 * variation
    }

    func segmentPause(for text: String, variation: Float) -> TimeInterval {
        let base: TimeInterval
        if text.hasSuffix("?") || text.hasSuffix("!") {
            base = 0.09
        } else if text.hasSuffix(".") {
            base = 0.08
        } else if text.hasSuffix(",") || text.hasSuffix(";") || text.hasSuffix(":") {
            base = 0.06
        } else {
            base = 0.04
        }
        return base + TimeInterval(variation) * 0.02
    }
}
