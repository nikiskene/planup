import SwiftUI

private struct NativeDelivery: Identifiable, Decodable {
    let id: String
    let recipient_id: String
    let step: Int
    let status: String
    let error_code: String?
    let created_at: String
    let accepted_at: String?
}
private struct DeliveryRecipient: Identifiable, Decodable {
    let id: String
    let email: String
    let status: String
    let step: Int
    let error_code: String?
    let next_at: String?
}
private enum DeliveryResolution: String {
    case sent, retry_rejected, resume_auto_reply, stop
    var title: String {
        switch self {
        case .sent: "Mark as sent"
        case .retry_rejected: "Retry rejected send"
        case .resume_auto_reply: "Resume after automatic reply"
        case .stop: "Stop follow-ups"
        }
    }
}
private struct PendingDeliveryResolution: Identifiable {
    let id = UUID()
    let recipient: DeliveryRecipient
    let resolution: DeliveryResolution
}
private struct DeliveryEvidence {
    let campaign: NativeCampaignRecord
    let recipients: [DeliveryRecipient]
    let deliveries: [NativeDelivery]
    var complete: Bool { deliveries.count < 5000 }
    func deliveries(_ recipient: DeliveryRecipient) -> [NativeDelivery] { deliveries.filter { $0.recipient_id == recipient.id } }
    func allowed(_ action: DeliveryResolution, _ recipient: DeliveryRecipient) -> Bool {
        guard !campaign.archived, campaign.status != "draft", campaign.status != "cancelled" else { return false }
        let history = deliveries(recipient)
        let current = history.filter { $0.step == recipient.step }
        let uncertain = history.contains { ["unknown", "submitting"].contains($0.status) }
        switch action {
        case .sent:
            return complete && recipient.status == "needs_review" && current.filter { $0.status == "unknown" }.count == 1 && history.filter { $0.status == "unknown" }.count == 1 && !history.contains { $0.status == "submitting" } && !current.contains { $0.status == "accepted" }
        case .retry_rejected:
            return complete && recipient.status == "needs_review" && !uncertain && current.filter { $0.status == "failed" }.count == 1 && history.filter { $0.status == "failed" }.count == 1 && !current.contains { $0.status == "accepted" }
        case .resume_auto_reply:
            let steps = campaign.values["steps"] as? [[String: Any]] ?? []
            return complete && recipient.status == "auto_reply" && !uncertain && (campaign.values["pipeline_stages"] is [[String: Any]] || recipient.step < steps.count)
        case .stop: return ["active", "needs_review", "auto_reply", "parked"].contains(recipient.status)
        }
    }
    func fingerprint(_ recipient: DeliveryRecipient) -> String {
        ([recipient.status, String(recipient.step)] + deliveries(recipient).map { "\($0.id):\($0.step):\($0.status)" }.sorted()).joined(separator: "|")
    }
}

struct NativeDeliveryReview: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: NativeCampaignStore
    let campaignID: String
    @State private var evidence: DeliveryEvidence?
    @State private var loading = false
    @State private var working = false
    @State private var valid = false
    @State private var error: String?
    @State private var notice: String?
    @State private var search = ""
    @State private var needsAttention = true
    @State private var pending: PendingDeliveryResolution?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Needs attention only", isOn: $needsAttention)
                    Text("Accepted means accepted by Microsoft, not confirmed inbox delivery. An uncertain send may already have been sent. Check the sending mailbox’s Sent Items before resolving it.").font(.footnote).foregroundStyle(.secondary)
                }
                if loading || working { ProgressView(working ? "Updating recipient…" : "Loading deliveries…") }
                if let notice { Text(notice).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red) }
                Button("Refresh delivery evidence", systemImage: "arrow.clockwise") { Task { await load() } }.disabled(loading || working || store.busy)
                if let evidence {
                    Section {
                        LabeledContent("Sending mailbox", value: store.mailboxes.first { $0.id == evidence.campaign.values["mailbox_id"] as? String }?.name ?? "Unavailable")
                        LabeledContent("Loaded recipients", value: String(evidence.recipients.count))
                        LabeledContent("Loaded delivery records", value: String(evidence.deliveries.count))
                        if !evidence.complete { Text("Delivery history has reached the display limit. Resolution controls are restricted because earlier evidence may be missing.").foregroundStyle(.orange) }
                    }
                    ForEach(evidence.recipients.filter { recipient in
                        (!needsAttention || ["needs_review", "auto_reply"].contains(recipient.status) || evidence.deliveries(recipient).contains { ["unknown", "failed", "submitting"].contains($0.status) }) && (search.isEmpty || recipient.email.localizedCaseInsensitiveContains(search))
                    }) { recipient in
                        Section {
                            Text(recipient.email).font(.headline).textSelection(.enabled)
                            Text("\(human(recipient.status)) · next message \(recipient.step + 1)").font(.caption).foregroundStyle(.secondary)
                            if let code = recipient.error_code { Text(human(code)).font(.caption).foregroundStyle(.orange) }
                            if let next = recipient.next_at, let date = WorkspaceDates.instant(next) { LabeledContent("Scheduled", value: date.formatted()).font(.caption) }
                            DisclosureGroup("Delivery history (\(evidence.deliveries(recipient).count))") {
                                ForEach(evidence.deliveries(recipient)) { delivery in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Message \(delivery.step + 1) · \(human(delivery.status))")
                                        Text(delivery.id).font(.caption2).textSelection(.enabled)
                                        if let date = WorkspaceDates.instant(delivery.created_at) { Text(date.formatted()).font(.caption) }
                                        if let accepted = delivery.accepted_at, let date = WorkspaceDates.instant(accepted) { Text("Accepted \(date.formatted())").font(.caption) }
                                        if let code = delivery.error_code { Text(human(code)).font(.caption).foregroundStyle(.orange) }
                                    }
                                }
                            }
                            ForEach([DeliveryResolution.sent, .retry_rejected, .resume_auto_reply, .stop], id: \.rawValue) { action in
                                if evidence.allowed(action, recipient) {
                                    Button(action.title, role: action == .stop ? .destructive : nil) { pending = PendingDeliveryResolution(recipient: recipient, resolution: action) }.disabled(!valid || loading || working || store.busy)
                                }
                            }
                            if evidence.deliveries(recipient).contains(where: { $0.status == "unknown" }) {
                                Text("Uncertain sends cannot be retried here. Verify Sent Items and mark sent when confirmed, or stop follow-ups.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if evidence.recipients.isEmpty { Text("No recipients yet.").foregroundStyle(.secondary) }
                }
                Section { Text("Shows up to 500 recipients and the newest 5,000 delivery records. Stopping follow-ups cannot recall an email already submitted. Refresh after an uncertain update before taking another action.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Delivery review").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Search loaded recipients")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(working) } }
            .task { await load() }.refreshable { await load() }
            .sheet(item: $pending) { request in
                DeliveryResolutionConfirmation(request: request) {
                    try await resolve(request)
                }
            }
        }.interactiveDismissDisabled(working || pending != nil)
    }
    private func fetch() async throws -> DeliveryEvidence {
        let response = try await store.request("get", ["id": campaignID])
        guard let campaign = response["campaign"] as? [String: Any] else { throw WorkspaceFailure(message: "Campaign unavailable.") }
        let recipients = try JSONDecoder().decode([DeliveryRecipient].self, from: JSONSerialization.data(withJSONObject: response["recipients"] ?? []))
        let deliveries = try JSONDecoder().decode([NativeDelivery].self, from: JSONSerialization.data(withJSONObject: response["deliveries"] ?? []))
        return DeliveryEvidence(campaign: NativeCampaignRecord(values: campaign), recipients: recipients, deliveries: deliveries)
    }
    private func load() async {
        guard !working, !loading, !store.busy else { return }; loading = true; valid = false
        defer { loading = false }
        do { evidence = try await fetch(); valid = true; error = nil }
        catch { self.error = error.localizedDescription }
    }
    private func resolve(_ request: PendingDeliveryResolution) async throws {
        guard !working, !loading, valid, let original = evidence else { throw WorkspaceFailure(message: "Refresh delivery evidence before resolving this recipient.") }
        working = true; defer { working = false }
        let current = try await fetch()
        guard let recipient = current.recipients.first(where: { $0.id == request.recipient.id }), current.allowed(request.resolution, recipient), current.fingerprint(recipient) == original.fingerprint(request.recipient) else {
            evidence = current; valid = false
            throw WorkspaceFailure(message: "Delivery evidence changed. Close this confirmation and refresh before reviewing again.")
        }
        valid = false
        var payload: [String: Any] = ["id": campaignID, "recipient_id": recipient.id]
        if request.resolution != .stop { payload["resolution"] = request.resolution.rawValue }
        do {
            _ = try await store.mutate(request.resolution == .stop ? "stop" : "review", payload)
        } catch {
            self.error = "The update could not be confirmed. Refresh before trying again; it may already have succeeded."
            throw WorkspaceFailure(message: self.error!)
        }
        notice = "\(request.resolution.title): \(recipient.email)."
        do { evidence = try await fetch(); valid = true; error = nil }
        catch { self.error = "Update saved. Refresh to load current delivery evidence." }
    }
    private func human(_ value: String) -> String { value.replacingOccurrences(of: "_", with: " ").capitalized }
}

private struct DeliveryResolutionConfirmation: View {
    @Environment(\.dismiss) private var dismiss
    let request: PendingDeliveryResolution
    let perform: () async throws -> Void
    @State private var checkedSentItems = false
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section { Text(request.recipient.email).font(.headline).textSelection(.enabled); Text(explanation) }
                if request.resolution == .sent { Toggle("I verified this message was sent in the sending mailbox’s Sent Items", isOn: $checkedSentItems) }
                if let error { Text(error).foregroundStyle(.red) }
            }.disabled(busy)
            .navigationTitle(request.resolution.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirm") {
                        guard !busy else { return }; busy = true
                        Task { defer { busy = false }; do { try await perform(); dismiss() } catch { self.error = error.localizedDescription } }
                    }.disabled(busy || request.resolution == .sent && !checkedSentItems)
                }
            }
        }.interactiveDismissDisabled(busy)
    }
    private var explanation: String {
        switch request.resolution {
        case .sent: "Confirm only after finding this exact message to this recipient in the sending mailbox’s Sent Items. This records acceptance and may allow later follow-ups. It does not send the uncertain message again."
        case .retry_rejected: "Requeue the rejected message for this recipient using the saved campaign messages, sending window, spacing and mailbox limits. This authorises another sending attempt."
        case .resume_auto_reply: "Allow this recipient’s follow-ups to continue after an automatic reply. The saved schedule and pipeline rules apply, and a message may be queued."
        case .stop: "Stop future follow-ups for this recipient. An email already submitted may still be sent and cannot be recalled here."
        }
    }
}
