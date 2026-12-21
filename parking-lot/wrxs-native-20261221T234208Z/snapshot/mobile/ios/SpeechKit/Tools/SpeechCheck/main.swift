import Foundation
import WRXSSpeech

@main struct SpeechCheck {
    static func main() async throws {
        var files = Array(CommandLine.arguments.dropFirst())
        var expectedSpeakers: Int?
        if files.first == "--speakers", files.count > 2 {
            expectedSpeakers = Int(files[1]); files.removeFirst(2)
        }
        guard !files.isEmpty else {
            print("Usage: wrxs-speech-check [--speakers 2] recording.wav [another.wav]")
            return
        }
        let engine = MeetingTranscriber()
        for path in files {
            let start = Date()
            let output = try await engine.transcribe(url: URL(fileURLWithPath: path), language: "auto", expectedSpeakers: expectedSpeakers) { print($0) }
            print("FILE: \(URL(fileURLWithPath: path).lastPathComponent)")
            print("TEXT: \(output.text)")
            print("WORDS: \(output.words.count); SPEAKERS: \(Set(output.turns.map(\.speaker)).count); ELAPSED: \(Int(Date().timeIntervalSince(start)))s")
            if let warning = output.speakerWarning { print("WARNING: \(warning)") }
            guard !output.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !output.words.isEmpty, !output.turns.isEmpty else {
                throw NSError(domain: "WRXSSpeechCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "Expected speech words and speaker turns."])
            }
        }
    }
}
