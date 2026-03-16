import AVFoundation
import Foundation
import NaturalLanguage

@MainActor
final class RehearsalViewModel: ObservableObject {
    struct VoiceChoice: Identifiable {
        let id: String
        let label: String
    }

    enum VoiceEngine: String, CaseIterable, Identifiable {
        case onDevice = "On-Device"
        case deepgram = "Deepgram AI"

        var id: String { rawValue }
    }

    @Published private(set) var script: RehearsalScript?
    @Published var selectedActor: String = "" {
        didSet {
            normalizeRoleSelection(actorChanged: oldValue != selectedActor)
        }
    }
    @Published var appCharacters: Set<String> = []
    @Published var selectedVoiceByCharacter: [String: String] = [:]
    @Published var voiceEngine: VoiceEngine = .onDevice
    @Published var deepgramApiKey: String = "" {
        didSet {
            UserDefaults.standard.set(deepgramApiKey, forKey: Self.deepgramAPIKeyDefaultsKey)
        }
    }
    @Published var deepgramVoiceModel: String = "aura-2-thalia-en"
    @Published var deepgramSpeed: Double = 1.0

    @Published private(set) var startLineNumber: Int = 1
    @Published private(set) var endLineNumber: Int = 1

    @Published private(set) var completedLineIDs: Set<UUID> = []
    @Published private(set) var currentIndex: Int = 0
    @Published private(set) var isRunning = false
    @Published private(set) var statusMessage = "Import a script to begin."
    @Published private(set) var transcript = ""
    @Published private(set) var lastMatchScore: Double = 0

    @Published var matchThreshold: Double = 0.78
    @Published var speechRate: Float = 0.43
    @Published var speechPitch: Float = 1.03
    @Published var speechVariation: Float = 0.7
    @Published var naturalPausesEnabled = true

    private let parser = ScriptParser()
    private let speechCoordinator = SpeechCoordinator()
    private let cloudTTS = CloudTTSService()
    private var isAdvancing = false

    private let voicesByID: [String: AVSpeechSynthesisVoice]
    private let devicePreferredLanguage: String

    let availableVoices: [VoiceChoice]
    let availableDeepgramVoiceModels: [String] = [
        "aura-2-thalia-en",
        "aura-2-andromeda-en",
        "aura-2-helena-en",
        "aura-2-apollo-en",
        "aura-2-arcas-en",
        "aura-2-aries-en",
        "aura-2-asteria-en",
        "aura-2-athena-en",
        "aura-2-orion-en",
        "aura-2-orpheus-en",
        "aura-2-selene-en",
        "aura-2-luna-en",
        "aura-2-stella-en",
        "aura-2-zeus-en",
        "aura-2-angus-en",
        "aura-2-hera-en",
        "aura-2-asteria-es",
        "aura-2-celeste-es",
        "aura-2-estrella-es",
        "aura-2-nestor-es",
        "aura-2-sirio-es",
        "aura-2-fujin-ja",
        "aura-2-izanami-ja",
        "aura-2-julius-de",
        "aura-2-viktoria-de",
        "aura-2-rhea-nl",
        "aura-2-sander-nl",
        "aura-2-beatrix-nl"
    ]

    private static let deepgramAPIKeyDefaultsKey = "SelfAudition.DeepgramAPIKey"

    init() {
        let allVoices = AVSpeechSynthesisVoice.speechVoices()
        let voiceMap = Dictionary(uniqueKeysWithValues: allVoices.map { ($0.identifier, $0) })
        voicesByID = voiceMap
        devicePreferredLanguage = Locale.preferredLanguages.first ?? Locale.current.identifier

        var voices = allVoices.map {
            VoiceChoice(
                id: $0.identifier,
                label: "\($0.name) (\($0.language), \(Self.qualityLabel(for: $0)))"
            )
        }
        voices.sort {
            let leftVoice = voiceMap[$0.id]
            let rightVoice = voiceMap[$1.id]
            let leftRank = Self.qualityRank(for: leftVoice)
            let rightRank = Self.qualityRank(for: rightVoice)
            if leftRank != rightRank {
                return leftRank > rightRank
            }
            return $0.label < $1.label
        }
        availableVoices = [VoiceChoice(id: "", label: "Auto Best (Recommended)")]
            + voices
        deepgramApiKey = UserDefaults.standard.string(forKey: Self.deepgramAPIKeyDefaultsKey) ?? ""
        if !deepgramApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            voiceEngine = .deepgram
        }

        speechCoordinator.onTranscriptUpdate = { [weak self] text in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.transcript = text
                self.processTranscript(text)
            }
        }
    }

    var lines: [ScriptLine] {
        script?.lines ?? []
    }

    var totalLines: Int {
        lines.count
    }

    var characters: [String] {
        script?.characters ?? []
    }

    var currentLine: ScriptLine? {
        guard currentIndex < lines.count else { return nil }
        return lines[currentIndex]
    }

    var rangeDescription: String {
        guard totalLines > 0 else { return "No lines loaded" }
        return "Lines \(startLineNumber)-\(endLineNumber) of \(totalLines)"
    }

    var activeRangeLines: [ScriptLine] {
        guard totalLines > 0 else { return [] }
        let start = max(0, startLineNumber - 1)
        let end = max(start, min(totalLines - 1, endLineNumber - 1))
        return Array(lines[start...end])
    }

    func importScript(from url: URL) {
        do {
            let loaded = try parser.parse(url: url)
            script = loaded
            selectedActor = loaded.characters.first ?? ""
            appCharacters = Set(loaded.characters.filter { $0 != selectedActor })
            ensureVoiceDefaults()

            startLineNumber = 1
            endLineNumber = max(1, loaded.lines.count)
            currentIndex = 0
            completedLineIDs = []
            isRunning = false
            transcript = ""
            lastMatchScore = 0
            statusMessage = "Loaded \(loaded.lines.count) lines from \(loaded.title)."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func setStartLine(_ value: Int) {
        guard totalLines > 0 else { return }
        let clamped = min(max(1, value), totalLines)
        startLineNumber = clamped
        if startLineNumber > endLineNumber {
            endLineNumber = startLineNumber
        }
        if !isRunning {
            currentIndex = startLineNumber - 1
        }
    }

    func setEndLine(_ value: Int) {
        guard totalLines > 0 else { return }
        let clamped = min(max(1, value), totalLines)
        endLineNumber = clamped
        if endLineNumber < startLineNumber {
            startLineNumber = endLineNumber
        }
        if !isRunning {
            currentIndex = startLineNumber - 1
        }
    }

    func toggleAppCharacter(_ character: String, isEnabled: Bool) {
        if isEnabled {
            if character != selectedActor {
                appCharacters.insert(character)
            }
        } else {
            appCharacters.remove(character)
        }
    }

    func start() {
        Task {
            await startFlow()
        }
    }

    func stop() {
        isRunning = false
        isAdvancing = false
        speechCoordinator.stopSpeaking()
        speechCoordinator.stopListening()
        statusMessage = "Stopped."
    }

    func reset() {
        stop()
        currentIndex = max(0, startLineNumber - 1)
        completedLineIDs = []
        transcript = ""
        lastMatchScore = 0
        statusMessage = "Reset to line \(startLineNumber)."
    }

    func skipCurrentLine() {
        guard isRunning, currentIndex < lines.count else { return }
        let line = lines[currentIndex]
        completedLineIDs.insert(line.id)
        currentIndex += 1
        Task {
            await advanceScriptIfNeeded()
        }
    }

    private func normalizeRoleSelection(actorChanged: Bool) {
        guard let script else { return }

        if !script.characters.contains(selectedActor) {
            selectedActor = script.characters.first ?? ""
            return
        }

        appCharacters.remove(selectedActor)

        if actorChanged, appCharacters.isEmpty {
            appCharacters = Set(script.characters.filter { $0 != selectedActor })
        }

        ensureVoiceDefaults()
    }

    private func startFlow() async {
        guard !isRunning else { return }
        guard script != nil, totalLines > 0 else {
            statusMessage = "Import a script first."
            return
        }
        guard !selectedActor.isEmpty else {
            statusMessage = "Pick your character first."
            return
        }

        let granted = await speechCoordinator.requestPermissions()
        guard granted else {
            statusMessage = "Microphone and Speech permissions are required."
            return
        }

        do {
            try speechCoordinator.startListening()
            isRunning = true
            currentIndex = max(0, startLineNumber - 1)
            completedLineIDs = []
            statusMessage = "Listening from line \(startLineNumber)..."
            await advanceScriptIfNeeded()
        } catch {
            statusMessage = "Failed to start microphone: \(error.localizedDescription)"
        }
    }

    private func processTranscript(_ text: String) {
        guard isRunning,
              !isAdvancing,
              currentIndex < lines.count,
              currentIndex <= endLineNumber - 1 else { return }

        let expected = lines[currentIndex]
        guard expected.character == selectedActor, expected.cue == .auto else { return }

        let score = LineMatcher.score(expected: expected.text, transcript: text)
        lastMatchScore = score

        guard score >= matchThreshold else { return }

        isAdvancing = true
        completedLineIDs.insert(expected.id)
        statusMessage = "Line matched: \(expected.character)"

        Task {
            if expected.postDelay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(expected.postDelay * 1_000_000_000))
            }

            currentIndex += 1
            isAdvancing = false
            await advanceScriptIfNeeded()
        }
    }

    private func advanceScriptIfNeeded() async {
        guard isRunning else { return }

        let endIndex = max(0, min(totalLines - 1, endLineNumber - 1))

        while isRunning, currentIndex <= endIndex, currentIndex < lines.count {
            let line = lines[currentIndex]

            if line.character == selectedActor {
                if line.cue == .manual {
                    statusMessage = "Manual cue for your line. Tap Skip when delivered."
                } else {
                    statusMessage = "Your cue (line \(currentIndex + 1)): \(line.text)"
                }
                return
            }

            if !appCharacters.contains(line.character) {
                statusMessage = "Skipping \(line.character) (not assigned to app)."
                completedLineIDs.insert(line.id)
                currentIndex += 1
                continue
            }

            isAdvancing = true
            statusMessage = "Partner cue: \(line.character)"

            if line.preDelay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(line.preDelay * 1_000_000_000))
            }

            await speakLine(line)
            completedLineIDs.insert(line.id)
            currentIndex += 1
            isAdvancing = false

            if line.postDelay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(line.postDelay * 1_000_000_000))
            }
        }

        if currentIndex > endIndex {
            isRunning = false
            speechCoordinator.stopListening()
            statusMessage = "Reached end line \(endLineNumber)."
        }
    }

    private func speakLine(_ line: ScriptLine) async {
        if voiceEngine == .deepgram {
            let trimmedKey = deepgramApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedKey.isEmpty {
                statusMessage = "Deepgram voice needs an API key. Using on-device voice."
            } else {
                do {
                    let request = CloudSpeechRequest(
                        text: line.text,
                        model: deepgramVoiceModel,
                        speed: deepgramSpeed,
                        apiKey: trimmedKey
                    )
                    let audioURL = try await cloudTTS.synthesize(request)
                    await withCheckedContinuation { continuation in
                        speechCoordinator.playAudioFile(at: audioURL) {
                            continuation.resume()
                        }
                    }
                    try? FileManager.default.removeItem(at: audioURL)
                    return
                } catch {
                    statusMessage = "Deepgram voice failed (\(error.localizedDescription)). Using on-device fallback."
                }
            }
        }

        await speakLineOnDevice(line)
    }

    private func speakLineOnDevice(_ line: ScriptLine) async {
        let selectedVoiceID = selectedVoiceByCharacter[line.character] ?? ""
        let resolvedVoiceID = selectedVoiceID.isEmpty ? bestVoiceIdentifier(forCharacter: line.character) : selectedVoiceID
        let style = SpeechCoordinator.SpeechStyle(
            rate: speechRate,
            pitchMultiplier: speechPitch,
            variationStrength: speechVariation,
            naturalPauses: naturalPausesEnabled,
            volume: 1.0
        )

        await withCheckedContinuation { continuation in
            speechCoordinator.speak(line.text, voiceIdentifier: resolvedVoiceID, style: style) {
                continuation.resume()
            }
        }
    }

    private func ensureVoiceDefaults() {
        for character in script?.characters ?? [] {
            if selectedVoiceByCharacter[character] == nil {
                selectedVoiceByCharacter[character] = ""
            }
        }
    }

    private func bestVoiceIdentifier(forCharacter character: String) -> String? {
        guard let script else { return nil }
        let languagesByCharacter = inferLanguagesByCharacter(from: script.lines)
        let preferredLanguage = languagesByCharacter[character] ?? devicePreferredLanguage
        let preferredPrefix = String(preferredLanguage.prefix(2)).lowercased()

        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { voice in
            let voicePrefix = String(voice.language.prefix(2)).lowercased()
            return voicePrefix == preferredPrefix
        }

        let pool = candidates.isEmpty ? AVSpeechSynthesisVoice.speechVoices() : candidates
        let best = pool.max { lhs, rhs in
            let lhsRank = Self.qualityRank(for: lhs)
            let rhsRank = Self.qualityRank(for: rhs)
            if lhsRank == rhsRank {
                return lhs.name > rhs.name
            }
            return lhsRank < rhsRank
        }
        return best?.identifier
    }

    private func inferLanguagesByCharacter(from lines: [ScriptLine]) -> [String: String] {
        var counts: [String: [String: Int]] = [:]
        for line in lines {
            guard !line.text.isEmpty else { continue }
            let detected = NLLanguageRecognizer.dominantLanguage(for: line.text)?.rawValue ?? ""
            guard !detected.isEmpty else { continue }
            var languageCount = counts[line.character] ?? [:]
            languageCount[detected, default: 0] += 1
            counts[line.character] = languageCount
        }

        var result: [String: String] = [:]
        for (character, languageCount) in counts {
            if let best = languageCount.max(by: { $0.value < $1.value })?.key {
                result[character] = best
            }
        }
        return result
    }

    private static func qualityLabel(for voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium:
            return "premium"
        case .enhanced:
            return "enhanced"
        default:
            return "default"
        }
    }

    private static func qualityRank(for voice: AVSpeechSynthesisVoice?) -> Int {
        guard let voice else { return 0 }
        switch voice.quality {
        case .premium:
            return 3
        case .enhanced:
            return 2
        default:
            return 1
        }
    }
}
