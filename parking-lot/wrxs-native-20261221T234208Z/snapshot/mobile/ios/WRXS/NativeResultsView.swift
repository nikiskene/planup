import SwiftUI
import Charts
import UniformTypeIdentifiers

struct NativeResultsView: View {
    @ObservedObject var workspace: NativeWorkspaceStore
    @ObservedObject var results: NativeResultsStore
    var openContact: (String) -> Void
    @State private var section = "overview"
    @State private var exporting = false
    @State private var exportDocument = CampaignCSVDocument(text: "")
    @State private var exportError: String?
    @State private var outcome: CampaignOutcome?
    @State private var replyReview: CampaignFeedback?
    @Environment(\.scenePhase) private var scenePhase
    private var allowed: Bool { workspace.membership?.writable == true }
    private var scope: String { "\(workspace.activeID ?? ""):\(results.campaignID):\(results.period):\(allowed)" }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text((workspace.activeWorkspace?.name ?? "Workspace").uppercased()).font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(.indigo)
                        Text("See what moves things forward.").font(.title2.weight(.semibold))
                        Text("Campaign results for your account in this workspace.").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 8)
                }
                if workspace.discovering { Section { ProgressView("Loading workspace…") } }
                if let error = workspace.error, workspace.activeID == nil { Section { Text(error).foregroundStyle(.red); Button("Retry workspaces") { Task { await workspace.start() } } } }
                if workspace.activeID == nil {
                    ContentUnavailableView("Choose a workspace", systemImage: "square.grid.2x2")
                } else if !allowed {
                    ContentUnavailableView("Campaign access required", systemImage: "lock", description: Text("Analytics is available to owners, admins and contributors with CRM access. Results include only campaigns created by your account."))
                } else {
                    Section {
                        Picker("Campaign", selection: $results.campaignID) {
                            Text("All my campaigns").tag("")
                            ForEach(results.options) { Text($0.name + ($0.archived_at == nil ? "" : " · Archived")).tag($0.id) }
                        }.disabled(results.writing)
                        Picker("Created", selection: $results.period) {
                            Text("Any time").tag("all"); Text("Last 30 days").tag("30"); Text("Last 90 days").tag("90"); Text("Last year").tag("365")
                        }.disabled(!results.campaignID.isEmpty || results.writing)
                        Text(results.campaignID.isEmpty ? "Creation-date filters select campaigns; metrics remain lifetime totals." : "Showing lifetime results for the selected campaign.").font(.caption).foregroundStyle(.secondary)
                        Picker("View", selection: $section) {
                            Text("Overview").tag("overview"); Text("Comparisons").tag("comparisons"); Text("Replies & outcomes").tag("feedback"); Text("Learning").tag("learning")
                        }
                    }
                    if results.loading { Section { ProgressView("Loading analytics…") } }
                    if let error = results.error { Section { Text(error).foregroundStyle(.red); Button("Retry") { Task { await results.load(workspace: workspace.activeID) } } } }
                    if let data = results.snapshot {
                        if data.campaigns.isEmpty { ContentUnavailableView("No campaigns in this selection", systemImage: "chart.bar.xaxis", description: Text("Choose a different creation period or create a campaign on the web.")) }
                        else {
                            switch section {
                            case "comparisons": NativeCampaignComparisons(data: data)
                            case "feedback": NativeCampaignFeedback(data: data, selected: !results.campaignID.isEmpty, openContact: openContact, editOutcome: { outcome = $0 }, reviewIntent: { replyReview = $0 })
                            case "learning": NativeCampaignLearning(data: data)
                            default: NativeCampaignOverview(data: data, totals: results.totals) { results.campaignID = $0 }
                            }
                        }
                    }
                    if let exportError { Section { Text(exportError).foregroundStyle(.red) } }
                }
            }.navigationTitle("Results")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { exportDocument = CampaignCSVDocument(text: results.csv); exporting = true } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }.disabled(!allowed || results.snapshot == nil || results.loading)
                    }
                }
                .refreshable { if allowed && !results.writing { await results.load(workspace: workspace.activeID) } }
                .task(id: scope) {
                    results.selectWorkspace(workspace.activeID)
                    if allowed { await results.load(workspace: workspace.activeID) }
                    else { results.discardSnapshot() }
                }
                .onChange(of: scenePhase) { _, phase in if phase == .active, allowed, !results.writing { Task { await results.load(workspace: workspace.activeID) } } }
                .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .commaSeparatedText, defaultFilename: "wrxs-campaign-analytics") { result in
                    if case .failure(let error) = result { exportError = error.localizedDescription }
                }
                .sheet(item: $outcome, onDismiss: { Task { if allowed && !results.writing { await results.load(workspace: workspace.activeID) } } }) { recipient in
                    if let id = workspace.activeID {
                        NativeOutcomeEditor(results: results, workspace: id, campaign: results.campaignID, recipient: recipient)
                    }
                }
                .sheet(item: $replyReview, onDismiss: { Task { if allowed && !results.writing { await results.load(workspace: workspace.activeID) } } }) { feedback in
                    if let id = workspace.activeID {
                        NativeReplyIntentReview(feedback: feedback, campaignName: results.snapshot?.campaigns.first { $0.id == feedback.campaign_id }?.name ?? "Campaign") { intent in
                            guard allowed, workspace.activeID == id else { throw WorkspaceFailure(message: "Workspace access changed. Reopen this reply from the current workspace.") }
                            try await results.reviewIntent(workspace: id, feedback: feedback, intent: intent)
                        }
                    }
                }
                .onChange(of: workspace.activeID) { _, _ in outcome = nil; replyReview = nil }
        }
    }
}

private struct NativeCampaignOverview: View {
    let data: CampaignSnapshot
    let totals: [String: Int]
    var select: (String) -> Void
    private let metrics = [("Sent recipients", "sent", "recipients"), ("Recorded opens", "opened", "opens_covered"), ("Recorded clicks", "clicked", "clicks_covered"), ("Attributed replies", "replied", "sent"), ("Bounced recipients", "bounced", "sent"), ("Unsubscribed", "unsubscribed", "sent"), ("Meetings recorded", "meetings", "sent"), ("Conversions recorded", "converted", "sent")]
    var body: some View {
        Section("Performance") {
            ForEach(metrics, id: \.1) { metric in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(metric.0)
                        Text("\(CampaignNumbers.rate(totals[metric.1] ?? 0, totals[metric.2] ?? 0)) · \(totals[metric.2] ?? 0) \(metric.2.hasSuffix("covered") ? "tracked" : metric.2 == "recipients" ? "assigned" : "sent") recipients").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(); Text(String(totals[metric.1] ?? 0)).font(.title2.weight(.semibold)).monospacedDigit()
                }.padding(.vertical, 3)
            }
            Text("Sent means Microsoft accepted a message, not confirmed inbox delivery. Opens and clicks are tracking signals affected by privacy tools and scanners. Meetings and conversions are manually recorded outcomes.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Activity over time") { NativeCampaignTrend(days: data.daily) }
        Section("Campaigns") {
            ForEach(data.campaigns) { campaign in
                Button { select(campaign.id) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(campaign.name).font(.headline).foregroundStyle(.primary)
                        Text("\(CampaignNumbers.human(campaign.kind)) · \(CampaignNumbers.human(campaign.status))\(campaign.archived_at == nil ? "" : " · Archived")").font(.caption).foregroundStyle(.secondary)
                        Text("\(campaign.metrics["sent"] ?? 0) sent recipients · \(campaign.metrics["replied"] ?? 0) attributed replies").font(.subheadline).foregroundStyle(.secondary)
                        Text("\(campaign.accepted_messages) accepted messages · \(campaign.failed_messages) failed attempts · \(campaign.unknown_messages) uncertain").font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }.buttonStyle(.plain)
            }
        }
        Section("Coverage and attribution") {
            LabeledContent("Thread-matched replies", value: String(data.quality.thread_replies))
            LabeledContent("Address-only replies", value: String(data.quality.address_replies))
            LabeledContent("Unattributed reply signals", value: String(totals["unattributed_reply_signals"] ?? 0))
            LabeledContent("Ambiguous mailbox replies", value: String(data.ambiguous_replies))
            LabeledContent("Automatic replies", value: String(totals["auto_replies"] ?? 0))
            LabeledContent("Needs review", value: String(totals["needs_review"] ?? 0))
            LabeledContent("Known automated requests", value: String(data.quality.automated_requests))
            LabeledContent("Raw open / click requests", value: "\(data.quality.raw_open_requests) / \(data.quality.raw_click_requests)")
            LabeledContent("Median reply time", value: data.quality.median_reply_hours.map { String(format: "%.1f hours", $0) } ?? "Not available yet")
            LabeledContent("Tracking began", value: CampaignNumbers.stamp(data.quality.tracking_started_at))
            LabeledContent("Mailbox last synced", value: CampaignNumbers.stamp(data.quality.last_mailbox_sync))
            Text("Known automated requests are excluded from engagement metrics. Historic tracking cannot be reconstructed; ambiguous replies receive no campaign performance credit.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct CampaignDailyPoint: Identifiable {
    let day: String; let kind: String; let count: Int
    var id: String { day + kind }
}
private struct NativeCampaignTrend: View {
    let days: [CampaignDay]
    private var filled: [CampaignDay] {
        let sorted = days.sorted { $0.day < $1.day }
        guard let first = sorted.first, let last = sorted.last,
              var date = WorkspaceDates.instant(first.day + "T00:00:00Z"),
              let end = WorkspaceDates.instant(last.day + "T00:00:00Z") else { return [] }
        let byDay = Dictionary(sorted.map { ($0.day, $0) }, uniquingKeysWith: { _, latest in latest })
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withFullDate]; formatter.timeZone = TimeZone(secondsFromGMT: 0)
        var result: [CampaignDay] = []
        while date <= end {
            let day = formatter.string(from: date)
            result.append(byDay[day] ?? CampaignDay(day: day, sent: 0, opens: 0, clicks: 0, replies: 0))
            date = date.addingTimeInterval(86400)
        }
        return result
    }
    private var points: [CampaignDailyPoint] {
        filled.flatMap { day in
            [("Sent", day.sent ?? 0), ("Open requests", day.opens ?? 0), ("Click requests", day.clicks ?? 0), ("Replies", day.replies ?? 0)].map { CampaignDailyPoint(day: day.day, kind: $0.0, count: $0.1) }
        }
    }
    var body: some View {
        Text("Event counts by UTC day · last 90 days. Opens and clicks may repeat; these are not the distinct-recipient counts above.").font(.caption).foregroundStyle(.secondary)
        if points.isEmpty { Text("No send or engagement events yet.").foregroundStyle(.secondary) }
        else {
            Chart(points) { point in
                LineMark(x: .value("UTC day", point.day), y: .value("Events", point.count)).foregroundStyle(by: .value("Activity", point.kind))
                PointMark(x: .value("UTC day", point.day), y: .value("Events", point.count)).foregroundStyle(by: .value("Activity", point.kind)).symbolSize(filled.count == 1 ? 30 : 0)
            }.chartForegroundStyleScale(["Sent": Color.indigo, "Open requests": Color.purple, "Click requests": Color.teal, "Replies": Color.green])
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }.frame(height: 220).padding(.vertical, 8)
            DisclosureGroup("Daily numbers") {
                ForEach(filled, id: \.day) { day in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(day.day).font(.caption.weight(.semibold))
                        Text("\(day.sent ?? 0) sent · \(day.opens ?? 0) opens · \(day.clicks ?? 0) clicks · \(day.replies ?? 0) replies").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct CampaignCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
