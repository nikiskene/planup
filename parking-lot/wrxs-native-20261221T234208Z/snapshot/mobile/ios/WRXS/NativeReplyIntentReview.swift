import SwiftUI

enum NativeReplyIntent: String, CaseIterable, Identifiable {
    case interested, question, notInterested = "not_interested", wrongPerson = "wrong_person", timing, unsubscribe, autoReply = "auto_reply", other
    var id: String { rawValue }
    var title: String { CampaignNumbers.human(rawValue) }
}
struct NativeReplyIntentReview: View {
    @Environment(\.dismiss) private var dismiss
    let feedback: CampaignFeedback
    let campaignName: String
    let save: (String) async throws -> Void
    @State private var intent: NativeReplyIntent
    @State private var checkedOriginal = false
    @State private var busy = false
    @State private var confirm = false
    @State private var error: String?
    @State private var requiresRefresh = false
    init(feedback: CampaignFeedback, campaignName: String, save: @escaping (String) async throws -> Void) {
        self.feedback = feedback; self.campaignName = campaignName; self.save = save
        _intent = State(initialValue: NativeReplyIntent(rawValue: feedback.intent) ?? .other)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Reply evidence") {
                    Text(campaignName).font(.headline)
                    LabeledContent("Received", value: CampaignNumbers.stamp(feedback.occurred_at))
                    LabeledContent("Attribution", value: CampaignNumbers.human(feedback.attribution))
                    LabeledContent("Event", value: CampaignNumbers.human(feedback.kind))
                    Text(feedback.excerpt.isEmpty ? "No preview available. Check the original reply in your mailbox." : feedback.excerpt).textSelection(.enabled)
                    Text("This excerpt may be incomplete. Thread matching gives stronger attribution than email-address matching.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Classification") {
                    LabeledContent(feedback.reviewed ? "Previously reviewed" : "Rule-based suggestion", value: CampaignNumbers.human(feedback.intent))
                    Picker("Confirmed intent", selection: $intent) { ForEach(NativeReplyIntent.allCases) { Text($0.title).tag($0) } }
                    Toggle("I checked the original reply and this classification", isOn: $checkedOriginal)
                }
                Section("Effect of confirmation") {
                    Text("Saves the classification as human reviewed. For eligible replies, configured pipeline rules may move the recipient and queue a later email. Confirming Interested can satisfy an interested-reply approval rule. Changing the classification later does not undo a completed stage move.")
                    Text("An intent label does not record a meeting or conversion. Classifying an unsubscribe request does not itself unsubscribe or suppress the address; handle the opt-out through the existing campaign and mailbox controls.").font(.footnote).foregroundStyle(.secondary)
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }.disabled(busy || requiresRefresh)
            .navigationTitle("Review reply intent").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) { Button("Confirm intent") { confirm = true }.disabled(!checkedOriginal || busy || requiresRefresh) }
            }
            .confirmationDialog("Confirm \(intent.title.lowercased())?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Save reviewed intent") {
                    guard !busy else { return }; busy = true
                    Task {
                        defer { busy = false }
                        do { try await save(intent.rawValue); dismiss() }
                        catch { self.error = error.localizedDescription; requiresRefresh = true }
                    }
                }
            } message: { Text("This can trigger configured reply transitions and queue follow-up email. The classification will be marked as human reviewed.") }
        }.interactiveDismissDisabled(busy)
    }
}
