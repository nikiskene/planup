import SwiftUI

struct NativeCampaignComparisons: View {
    let data: CampaignSnapshot
    @State private var goal = "replied"
    private var denominator: String { goal == "clicked" ? "clicks_covered" : "sent" }
    var body: some View {
        Section("A/B comparison") {
            Picker("Compare", selection: $goal) {
                Text("Attributed replies").tag("replied"); Text("Recorded clicks").tag("clicked"); Text("Confirmed conversions").tag("converted")
            }
            Text("95% Wilson intervals show uncertainty. Results are observational; no winner is declared automatically.").font(.caption).foregroundStyle(.secondary)
            if !data.campaigns.contains(where: { $0.kind == "ab" || $0.variants.count > 1 }) { Text("No A/B comparison data in this selection.").foregroundStyle(.secondary) }
        }
        ForEach(data.campaigns.filter { $0.kind == "ab" || $0.variants.count > 1 }) { campaign in
            Section(campaign.name) {
                ForEach(0..<2, id: \.self) { variant in
                    let metrics = campaign.variants.first { $0["variant"] == variant } ?? [:]
                    let count = metrics[goal] ?? 0
                    let total = metrics[denominator] ?? 0
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(variant == 0 ? "Variant A" : "Variant B").font(.headline); Spacer(); Text(CampaignNumbers.rate(count, total)).font(.title2.weight(.semibold)) }
                        Text("\(count) / \(total) \(goal == "clicked" ? "click-tracked" : "sent") recipients").font(.subheadline).foregroundStyle(.secondary)
                        Text(CampaignNumbers.wilson(count, total)).font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }
            }
        }
        Section("Sent stages and revisions") {
            Text("Newest \(data.cohorts.count) of \(data.cohorts_total) sent cohorts. Stage counts describe messages, not unique recipients across the whole campaign.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(data.cohorts.enumerated()), id: \.offset) { _, cohort in
                DisclosureGroup {
                    LabeledContent("Sent", value: String(cohort.sent))
                    LabeledContent("Recorded opens", value: String(cohort.opened))
                    LabeledContent("Recorded clicks", value: String(cohort.clicked))
                    LabeledContent("Attributed replies", value: String(cohort.replied))
                    LabeledContent("First sent", value: CampaignNumbers.stamp(cohort.first_sent))
                    LabeledContent("Last sent", value: CampaignNumbers.stamp(cohort.last_sent))
                    Text(cohort.subject_template ?? "Subject not captured").font(.subheadline.weight(.medium))
                    Text(cohort.body_template ?? "Body not captured").font(.subheadline).textSelection(.enabled)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(data.campaigns.first { $0.id == cohort.campaign_id }?.name ?? "Campaign").font(.subheadline.weight(.medium))
                        Text("Stage \(cohort.step + 1) · Variant \(cohort.variant == 0 ? "A" : "B") · \(cohort.version ?? "Revision not captured")").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if data.cohorts.isEmpty { Text("No accepted sends yet.").foregroundStyle(.secondary) }
        }
        Section("Link destinations") {
            Text("Recipient coverage and recorded click requests are different measures. Automated requests are shown separately.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(data.links.enumerated()), id: \.offset) { _, link in
                VStack(alignment: .leading, spacing: 5) {
                    if let url = URL(string: link.target), ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil { Link(link.target, destination: url).font(.subheadline) }
                    else { Text(link.target).font(.subheadline) }
                    Text("\(link.recipients) recipients · \(link.clicks) clicks · \(link.automated) automated requests").font(.caption).foregroundStyle(.secondary)
                }
            }
            if data.links.isEmpty { Text("No link tracking data yet.").foregroundStyle(.secondary) }
        }
        Section("Sending time") {
            Text("Buckets use the campaign sending time zone captured with each message. Differences may reflect audience, timing or campaign maturity.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(data.timing.sorted { ($0.weekday, $0.hour) < ($1.weekday, $1.hour) }.enumerated()), id: \.offset) { _, timing in
                LabeledContent {
                    Text("\(timing.sent) sent · \(timing.replied) replies").font(.caption)
                } label: { Text("\(weekday(timing.weekday)) · \(String(format: "%02d:00", timing.hour))").font(.subheadline) }
            }
            if data.timing.isEmpty { Text("No timing data yet.").foregroundStyle(.secondary) }
        }
    }
    private func weekday(_ value: Int) -> String {
        let days = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
        return (1...7).contains(value) ? days[value - 1] : "Day \(value)"
    }
}

struct NativeCampaignFeedback: View {
    let data: CampaignSnapshot
    let selected: Bool
    var openContact: (String) -> Void
    var editOutcome: (CampaignOutcome) -> Void
    var reviewIntent: (CampaignFeedback) -> Void
    @State private var search = ""
    @State private var replyQuery = ""
    @State private var unreviewedOnly = false
    var body: some View {
        Section("Reply intent") {
            Text("Rule-based intent suggestions need human review. They do not establish interest or conversion.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(data.intent_totals.enumerated()), id: \.offset) { _, total in
                LabeledContent("\(CampaignNumbers.human(total.intent)) · \(total.reviewed ? "Reviewed" : "Suggested")", value: String(total.n))
            }
            if data.intent_totals.isEmpty { Text("No reply intent data yet.").foregroundStyle(.secondary) }
        }
        Section("Reply evidence") {
            Toggle("Unreviewed only", isOn: $unreviewedOnly)
            TextField("Search loaded reply excerpts", text: $replyQuery)
            Text("Newest \(data.feedback.count) of \(data.feedback_total) attributed records. Previews may be incomplete. Open a record to review its suggested intent against the original reply.").font(.caption).foregroundStyle(.secondary)
            ForEach(data.feedback.filter { (!unreviewedOnly || !$0.reviewed) && (replyQuery.isEmpty || $0.excerpt.localizedCaseInsensitiveContains(replyQuery) || $0.intent.localizedCaseInsensitiveContains(replyQuery)) }) { reply in
                DisclosureGroup {
                    Text(reply.excerpt.isEmpty ? "No preview available." : reply.excerpt).font(.subheadline).textSelection(.enabled)
                    Button(reply.reviewed ? "Review classification again" : "Review reply intent", systemImage: "checkmark.bubble") { reviewIntent(reply) }
                    Text("\(CampaignNumbers.human(reply.attribution)) · \(reply.reviewed ? "Human reviewed" : "Rule-based suggestion")").font(.caption).foregroundStyle(.secondary)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(data.campaigns.first { $0.id == reply.campaign_id }?.name ?? "Campaign").font(.subheadline.weight(.medium))
                        Text("\(CampaignNumbers.human(reply.kind)) · \(CampaignNumbers.human(reply.intent))").font(.subheadline)
                        Text(CampaignNumbers.stamp(reply.occurred_at)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if data.feedback.isEmpty { Text("No attributed feedback yet.").foregroundStyle(.secondary) }
        }
        Section("Recorded outcomes") {
            Text("Meetings, interest and conversions require evidence recorded by a person. Opens and clicks do not count as outcomes.").font(.caption).foregroundStyle(.secondary)
            if !selected { Text("Select a campaign to review and record recipient outcomes.").foregroundStyle(.secondary) }
            else {
                TextField("Find a recipient…", text: $search).textInputAutocapitalization(.never).autocorrectionDisabled()
                ForEach(data.contacts.filter { search.isEmpty || ($0.email ?? "").localizedCaseInsensitiveContains(search) }) { contact in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(contact.email ?? "Recipient").font(.subheadline.weight(.medium))
                        Text("\(CampaignNumbers.human(contact.outcome)) · \(contact.sent == nil ? "No campaign send yet" : "Email submitted")").font(.caption).foregroundStyle(.secondary)
                        if !contact.note.isEmpty { Text(contact.note).font(.subheadline).foregroundStyle(.secondary) }
                        HStack {
                            Button("Record outcome") { editOutcome(contact) }.disabled(contact.sent == nil)
                            if let id = contact.contact_id { Button("Contact") { openContact(id) } }
                        }.font(.subheadline).buttonStyle(.borderless)
                    }.padding(.vertical, 4)
                }
                if data.contacts.isEmpty { Text("No recipients in this campaign.").foregroundStyle(.secondary) }
            }
        }
    }
}

struct NativeCampaignLearning: View {
    let data: CampaignSnapshot
    var body: some View {
        Section("Saved learning") {
            Text("These are existing saved reports and experiments. Suggestions are hypotheses to test. No new AI request is made by this screen. Generate reports, review wording comparisons and edit the experiment notebook in web analytics.").font(.subheadline).foregroundStyle(.secondary)
        }
        ForEach(data.analyses.filter { $0.status == "complete" && $0.result != nil }.prefix(3)) { analysis in
            if let result = analysis.result {
                Section("Report · \(CampaignNumbers.stamp(analysis.created_at))") {
                    Text(result.report.summary).font(.headline)
                    if let model = result.model { Text("Model: \(model)").font(.caption).foregroundStyle(.secondary) }
                    if let basis = result.basis { Text(basis).font(.caption).foregroundStyle(.secondary) }
                    Text(analysis.includes_excerpts ? "Reply excerpts were included in this report." : "Raw reply excerpts were excluded.").font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(result.report.recommendations.enumerated()), id: \.offset) { _, recommendation in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(recommendation.finding).font(.subheadline.weight(.semibold))
                            Text(recommendation.evidence).font(.subheadline)
                            Text("Next test: \(recommendation.next_test)").font(.subheadline)
                            Text("Confidence: \(recommendation.confidence)").font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                    DisclosureGroup("Copy notes and limitations") {
                        ForEach(Array((result.report.copy_notes + result.report.limitations).enumerated()), id: \.offset) { _, note in Text(note).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        if data.analyses.contains(where: { $0.status == "failed" }) { Section { Text("A previous analysis did not complete. Successful saved reports are shown above.").font(.caption).foregroundStyle(.secondary) } }
        Section("Experiment notebook") {
            ForEach(data.lessons) { lesson in
                VStack(alignment: .leading, spacing: 7) {
                    Text(lesson.hypothesis).font(.subheadline.weight(.semibold))
                    Text(lesson.observation).font(.subheadline)
                    Text("Next test: \(lesson.next_test)").font(.subheadline)
                    Text(CampaignNumbers.stamp(lesson.created_at)).font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 4)
            }
            if data.lessons.isEmpty { Text("No saved experiments yet.").foregroundStyle(.secondary) }
        }
    }
}

struct NativeOutcomeEditor: View {
    @ObservedObject var results: NativeResultsStore
    let workspace: String
    let campaign: String
    let recipient: CampaignOutcome
    @Environment(\.dismiss) private var dismiss
    @State private var outcome: String
    @State private var note: String
    @State private var error: String?
    @State private var submitting = false
    @State private var confirmClear = false
    init(results: NativeResultsStore, workspace: String, campaign: String, recipient: CampaignOutcome) {
        self.results = results; self.workspace = workspace; self.campaign = campaign; self.recipient = recipient
        _outcome = State(initialValue: recipient.outcome); _note = State(initialValue: recipient.note)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section(recipient.email ?? "Recipient") {
                    Picker("Outcome", selection: $outcome) {
                        ForEach(["none", "interested", "meeting_booked", "converted", "not_interested", "later"], id: \.self) { Text(CampaignNumbers.human($0)).tag($0) }
                    }
                    TextField("Evidence / outcome note", text: $note, axis: .vertical).lineLimit(4...10)
                    Text("\(note.count) / 2,000 characters").font(.caption).foregroundStyle(note.count > 2000 ? Color.red : Color.secondary)
                    Text("Record only evidenced outcomes. Selecting None clears counted milestones while preserving the audit history.").font(.caption).foregroundStyle(.secondary)
                }.disabled(submitting || results.writing)
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }.navigationTitle("Record outcome")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(submitting) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(submitting ? "Saving…" : "Save") {
                            if outcome == "none", recipient.outcome != "none" { confirmClear = true } else { save() }
                        }.disabled(submitting || results.writing || recipient.sent == nil || note.count > 2000)
                    }
                }
                .interactiveDismissDisabled(submitting)
                .confirmationDialog("Clear this recipient’s counted milestones?", isPresented: $confirmClear, titleVisibility: .visible) { Button("Clear milestones", role: .destructive, action: save) }
        }
    }
    private func save() {
        guard !submitting else { return }
        submitting = true; error = nil
        Task {
            do { try await results.saveOutcome(workspace: workspace, campaign: campaign, recipient: recipient.id, outcome: outcome, note: note); dismiss() }
            catch { self.error = error.localizedDescription }
            submitting = false
        }
    }
}
