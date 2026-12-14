import Foundation
import FluidAudio

public struct SpeechWord: Sendable {
    public let text: String
    public let start: Double
    public let end: Double
    public init(text: String, start: Double, end: Double) { self.text = text; self.start = start; self.end = end }
}

public struct SpeakerTurn: Sendable {
    public let speaker: String
    public let start: Double
    public let end: Double
    public init(speaker: String, start: Double, end: Double) { self.speaker = speaker; self.start = start; self.end = end }
}

public struct SpeechOutput: Sendable {
    public let text: String
    public let words: [SpeechWord]
    public let turns: [SpeakerTurn]
    public let speakerWarning: String?
}

/// No audio or transcript is sent to a service. Only model downloads use the network.
public actor MeetingTranscriber {
    private let modelDirectory: URL?
    public init(modelDirectory: URL? = nil) { self.modelDirectory = modelDirectory }

    private func prepareSpeechModels() async throws {
        let models = try await AsrModels.downloadAndLoad(to: modelDirectory?.appendingPathComponent("asr"), version: .v3)
        let manager = AsrManager(config: ASRConfig(parallelChunkConcurrency: 1))
        try await manager.loadModels(models)
        await manager.cleanup()
    }

    public func prepare(status: @Sendable (String) async -> Void) async throws {
        await status("Downloading / preparing English and German speech models…")
        try await prepareSpeechModels()
        try Task.checkCancellation()
        await status("Downloading / preparing speaker models…")
        let diarizer = OfflineDiarizerManager()
        try await diarizer.prepareModels(directory: modelDirectory?.appendingPathComponent("speakers"))
    }

    public func transcribe(url: URL, language: String, expectedSpeakers: Int? = nil, status: @Sendable (String) async -> Void) async throws -> SpeechOutput {
        let result = try await recognise(url: url, language: language, status: status)
        try Task.checkCancellation()
        let words = buildWordTimings(from: result.tokenTimings ?? []).map {
            SpeechWord(text: $0.word, start: $0.startTime, end: $0.endTime)
        }
        await status("Separating speakers on this device…")
        do {
            var config = OfflineDiarizerConfig()
            if let count = expectedSpeakers { config.clustering.numSpeakers = min(8, max(1, count)) }
            let diarizer = OfflineDiarizerManager(config: config)
            try await diarizer.prepareModels(directory: modelDirectory?.appendingPathComponent("speakers"))
            try Task.checkCancellation()
            let speakers = try await diarizer.process(url)
            try Task.checkCancellation()
            let detected = Set(speakers.segments.map(\.speakerId)).count
            let warning = expectedSpeakers.map { detected < $0 ? "Only \(detected) of \($0) requested speakers could be labelled. Correct speaker assignments where needed." : nil } ?? nil
            return SpeechOutput(text: result.text, words: words, turns: speakers.segments.map {
                SpeakerTurn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds))
            }, speakerWarning: warning)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A diarization failure must never discard a successful transcript.
            return SpeechOutput(text: result.text, words: words, turns: [],
                                speakerWarning: "Transcript saved. Speaker separation failed: \(error.localizedDescription)")
        }
    }

    // Keep ASR's model lifetime in a separate scope so diarization doesn't overlap its memory footprint.
    private func recognise(url: URL, language: String, status: @Sendable (String) async -> Void) async throws -> ASRResult {
        await status("Loading speech models…")
        let models = try await AsrModels.downloadAndLoad(to: modelDirectory?.appendingPathComponent("asr"), version: .v3)
        let manager = AsrManager(config: ASRConfig(parallelChunkConcurrency: 1))
        try await manager.loadModels(models)
        try Task.checkCancellation()
        await status("Transcribing on this device…")
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let hint: Language? = language == "de" ? .german : language == "en" ? .english : nil
        let result: ASRResult
        do {
            result = try await manager.transcribe(url, decoderState: &state, language: hint)
        } catch {
            await manager.cleanup()
            throw error
        }
        await manager.cleanup()
        return result
    }
}
