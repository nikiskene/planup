import Foundation
import WRXSSpeech

struct TranscriptLine: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var start: Double
    var end: Double
    var speaker: String
    var text: String
}

enum OutcomeKind: String, Codable, CaseIterable, Sendable {
    case action = "Action", decision = "Decision", question = "Question", moment = "Moment"
    var symbol: String {
        switch self {
        case .action: "checkmark.circle"
        case .decision: "diamond"
        case .question: "questionmark.bubble"
        case .moment: "bookmark"
        }
    }
}

struct MeetingOutcome: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var kind: OutcomeKind = .action
    var text = ""
    var owner = ""
    var dueDate: Date?
    var completed = false
    var sourceLineID: UUID?
    var sourceStart: Double?
    var quote: String?
}

struct Meeting: Codable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var createdAt = Date()
    var duration: Double = 0
    var language = "auto"
    var expectedSpeakers: Int? = nil
    var audioFilename: String
    var lines: [TranscriptLine] = []
    var speakerNames: [String: String] = [:]
    var notes = ""
    var summary = ""
    // Optional for backwards-compatible decoding of recordings from builds 1 and 2.
    var outcomes: [MeetingOutcome]? = nil
    var status = "recorded"
    var warning: String?

    func speakerName(_ id: String) -> String { speakerNames[id] ?? "Unassigned" }
    var transcript: String {
        lines.map { "[\(timestamp($0.start))] \(speakerName($0.speaker)): \($0.text)" }.joined(separator: "\n\n")
    }
    var exportText: String {
        "\(title)\n\(createdAt.formatted())\n\n\(summary.isEmpty ? "" : "Summary (AI draft)\n\(summary)\n\n")\(transcript)\n\nOutcomes\n\(outcomesText)\n\nNotes\n\(notes)"
    }
    var outcomesText: String {
        (outcomes ?? []).map { card in
            "\(card.completed ? "✓" : "○") \(card.kind.rawValue): \(card.text)" +
            (card.owner.isEmpty ? "" : " · \(card.owner)") +
            (card.dueDate.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "") +
            (card.sourceStart.map { " [\(timestamp($0))]" } ?? "") +
            (card.quote.map { "\n  Source: “\($0)”" } ?? "")
        }.joined(separator: "\n")
    }
}

func timestamp(_ seconds: Double) -> String {
    let value = Int(max(0, seconds.isFinite ? seconds : 0))
    return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
        : String(format: "%02d:%02d", value / 60, value % 60)
}

enum TranscriptAlignment {
    static func lines(words: [SpeechWord], turns: [SpeakerTurn], fallback: String, duration: Double) -> [TranscriptLine] {
        guard !words.isEmpty else {
            return fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] :
                [TranscriptLine(start: 0, end: duration, speaker: "unknown", text: fallback)]
        }
        var lines: [TranscriptLine] = []
        for word in words {
            // Pick greatest overlap; don't fabricate an identity in unlabelled gaps.
            let ranked = turns.map { ($0, max(0, min(word.end, $0.end) - max(word.start, $0.start))) }
                .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
            let best = ranked.first
            let ambiguous = ranked.count > 1 && ranked[1].0.speaker != best?.0.speaker && ranked[1].1 >= (best?.1 ?? 0) * 0.8
            let speaker = ambiguous ? "overlap" : best?.0.speaker ?? "unknown"
            if let last = lines.last, last.speaker == speaker, word.start - last.end < 1.5,
               word.end - last.start < 24 {
                lines[lines.count - 1].text += " " + word.text
                lines[lines.count - 1].end = word.end
            } else {
                lines.append(TranscriptLine(start: word.start, end: word.end, speaker: speaker, text: word.text))
            }
        }
        return lines
    }
}
