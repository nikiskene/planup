import Foundation
import Combine

@MainActor
final class NativeResultsStore: ObservableObject {
    @Published var campaignID = ""
    @Published var period = "all"
    @Published private(set) var options: [CampaignResult] = []
    @Published private(set) var snapshot: CampaignSnapshot?
    @Published private(set) var loading = false
    @Published private(set) var writing = false
    @Published private(set) var error: String?
    private var workspaceID: String?
    private var generation = UUID()
    private let account: AccountSession
    init(account: AccountSession) { self.account = account }
    var totals: [String: Int] {
        var values: [String: Int] = [:]
        for campaign in snapshot?.campaigns ?? [] {
            for (key, value) in campaign.metrics where key != "variant" { values[key, default: 0] += value }
        }
        return values
    }
    var csv: String {
        let headers = ["Campaign", "Type", "Status", "Recipients", "Sent recipients", "Recorded opens", "Tracked open coverage", "Recorded clicks", "Tracked click coverage", "Attributed replies", "Bounced recipients", "Unsubscribed", "Meetings", "Conversions"]
        let keys = ["recipients", "sent", "opened", "opens_covered", "clicked", "clicks_covered", "replied", "bounced", "unsubscribed", "meetings", "converted"]
        func cell(_ value: String) -> String {
            let safe = value.drop(while: { $0.isWhitespace }).first.map { "=+@-".contains($0) } == true ? "'" + value : value
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let rows = [headers] + (snapshot?.campaigns ?? []).map { campaign in
            [campaign.name, campaign.kind, campaign.status] + keys.map { String(campaign.metrics[$0] ?? 0) }
        }
        return "\u{FEFF}" + rows.map { $0.map(cell).joined(separator: ",") }.joined(separator: "\r\n")
    }

    func discardSnapshot() {
        generation = UUID(); snapshot = nil; options = []; error = nil; loading = false
    }
    func selectWorkspace(_ id: String?) {
        guard workspaceID != id else { return }
        generation = UUID(); workspaceID = id; campaignID = ""; period = "all"
        snapshot = nil; options = []; error = nil; loading = false
    }
    func load(workspace: String?) async {
        selectWorkspace(workspace)
        guard let workspace else { return }
        let version = UUID(); generation = version
        let selected = campaignID; let selectedPeriod = period
        loading = true; error = nil; snapshot = nil
        var body: [String: Any] = ["action": "analytics", "campaign_id": selected.isEmpty ? NSNull() : selected as Any, "since": NSNull()]
        if selected.isEmpty, let days = Double(selectedPeriod) {
            body["since"] = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-days * 86400))
        }
        do {
            let data = try await request(workspace: workspace, body: body)
            let loaded = try JSONDecoder().decode(CampaignSnapshot.self, from: data)
            guard generation == version, workspaceID == workspace, campaignID == selected, period == selectedPeriod else { return }
            snapshot = loaded
            if selected.isEmpty { options = loaded.campaigns }
            loading = false
        } catch {
            guard generation == version else { return }
            loading = false
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
    }
    func saveOutcome(workspace: String, campaign: String, recipient: String, outcome: String, note: String) async throws {
        guard !writing, workspaceID == workspace, campaignID == campaign, !campaign.isEmpty else { throw WorkspaceFailure(message: "Campaign selection changed. Reopen this outcome and try again.") }
        writing = true; defer { writing = false }
        _ = try await request(workspace: workspace, body: ["action": "save_outcome", "id": campaign, "recipient_id": recipient, "outcome": outcome, "note": note])
        // Clear displayed metrics until the next snapshot arrives; never show pre-save totals as current.
        if workspaceID == workspace { snapshot = nil }
    }
    func reviewIntent(workspace: String, feedback: CampaignFeedback, intent: String) async throws {
        guard !writing, !loading, workspaceID == workspace, NativeReplyIntent(rawValue: intent) != nil,
              snapshot?.feedback.contains(where: { $0 == feedback }) == true else {
            throw WorkspaceFailure(message: "Results changed. Close this review and refresh before trying again.")
        }
        writing = true; defer { writing = false }
        let data = try await request(workspace: workspace, body: ["action": "analytics", "campaign_id": feedback.campaign_id, "since": NSNull()])
        let current = try JSONDecoder().decode(CampaignSnapshot.self, from: data)
        guard workspaceID == workspace, let latest = current.feedback.first(where: { $0.id == feedback.id }), latest == feedback else {
            throw WorkspaceFailure(message: "Reply evidence changed or is outside the preview window. Close this review and refresh the campaign before confirming.")
        }
        do {
            _ = try await request(workspace: workspace, body: ["action": "review_intent", "id": feedback.campaign_id, "feedback_id": feedback.id, "intent": intent])
        } catch {
            snapshot = nil
            throw WorkspaceFailure(message: "The review could not be confirmed. It may already have saved or triggered routing. Close this sheet and refresh before reviewing again.")
        }
        if workspaceID == workspace { snapshot = nil }
    }
    private func request(workspace: String, body: [String: Any]) async throws -> Data {
        var payload = body; payload["workspace_id"] = workspace
        return try await account.workspaceRequest("wrxs-campaigns", method: "POST", body: JSONSerialization.data(withJSONObject: payload), servicePath: "functions/v1/")
    }
}
