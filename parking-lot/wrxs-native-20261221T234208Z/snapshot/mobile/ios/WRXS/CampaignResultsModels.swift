import Foundation

struct CampaignResult: Decodable, Identifiable {
    let id: String
    let name: String
    let kind: String
    let status: String
    let archived_at: String?
    let created_at: String
    let experiment_brief: String?
    let metrics: [String: Int]
    let variants: [[String: Int]]
    let accepted_messages: Int
    let failed_messages: Int
    let unknown_messages: Int
}
struct CampaignCohort: Decodable {
    let campaign_id: String
    let step: Int
    let variant: Int
    let version: String?
    let subject_template: String?
    let body_template: String?
    let sent: Int
    let opened: Int
    let clicked: Int
    let replied: Int
    let first_sent: String
    let last_sent: String
}
struct CampaignDay: Decodable {
    let day: String
    let sent: Int?
    let opens: Int?
    let clicks: Int?
    let replies: Int?
}
struct CampaignTiming: Decodable { let weekday: Int; let hour: Int; let sent: Int; let replied: Int }
struct CampaignLink: Decodable { let target: String; let recipients: Int; let clicks: Int; let automated: Int }
struct CampaignFeedback: Decodable, Identifiable, Equatable {
    let id: String
    let campaign_id: String
    let kind: String
    let attribution: String
    let excerpt: String
    let intent: String
    let reviewed: Bool
    let occurred_at: String
}
struct CampaignOutcome: Decodable, Identifiable {
    let id: String
    let email: String?
    let contact_id: String?
    let sent: String?
    let outcome: String
    let note: String
}
struct CampaignIntentTotal: Decodable { let intent: String; let reviewed: Bool; let n: Int }
struct CampaignLesson: Decodable, Identifiable {
    let id: String
    let campaign_id: String
    let hypothesis: String
    let observation: String
    let next_test: String
    let created_at: String
}
struct CampaignAnalysis: Decodable, Identifiable {
    struct Result: Decodable {
        struct Report: Decodable {
            struct Recommendation: Decodable { let finding: String; let evidence: String; let next_test: String; let confidence: String }
            let summary: String
            let recommendations: [Recommendation]
            let copy_notes: [String]
            let limitations: [String]
        }
        let report: Report
        let model: String?
        let basis: String?
    }
    let id: String
    let status: String
    let result: Result?
    let created_at: String
    let includes_excerpts: Bool
}
struct CampaignQuality: Decodable {
    let median_reply_hours: Double?
    let thread_replies: Int
    let address_replies: Int
    let automated_requests: Int
    let raw_open_requests: Int
    let raw_click_requests: Int
    let tracking_started_at: String?
    let last_mailbox_sync: String?
}
struct CampaignSnapshot: Decodable {
    let campaigns: [CampaignResult]
    let cohorts: [CampaignCohort]
    let cohorts_total: Int
    let daily: [CampaignDay]
    let timing: [CampaignTiming]
    let links: [CampaignLink]
    let feedback: [CampaignFeedback]
    let feedback_total: Int
    let ambiguous_replies: Int
    let intent_totals: [CampaignIntentTotal]
    let contacts: [CampaignOutcome]
    let lessons: [CampaignLesson]
    let analyses: [CampaignAnalysis]
    let quality: CampaignQuality
}

enum CampaignNumbers {
    static func rate(_ count: Int, _ total: Int) -> String {
        total > 0 ? String(format: "%.1f%%", 100 * Double(count) / Double(total)) : "—"
    }
    static func wilson(_ count: Int, _ total: Int) -> String {
        guard total > 0, count >= 0, count <= total else { return "Not enough valid data" }
        let n = Double(total), p = Double(count) / Double(total), z = 1.96
        let denominator = 1 + z * z / n
        let center = (p + z * z / (2 * n)) / denominator
        let half = z * sqrt((p * (1 - p) + z * z / (4 * n)) / n) / denominator
        return String(format: "95%% interval: %.1f–%.1f%%", 100 * max(0, center - half), 100 * min(1, center + half))
    }
    static func human(_ value: String) -> String { value.replacingOccurrences(of: "_", with: " ").capitalized }
    static func stamp(_ value: String?) -> String {
        guard let value, let date = WorkspaceDates.instant(value) else { return "Not available yet" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
