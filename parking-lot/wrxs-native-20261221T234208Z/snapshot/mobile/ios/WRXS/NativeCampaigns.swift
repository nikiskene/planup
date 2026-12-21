import SwiftUI
import Combine
import WebKit

struct NativeCampaignRecord: Identifiable {
    var values: [String: Any]
    var id: String { values["id"] as? String ?? "" }
    var name: String { values["name"] as? String ?? "Campaign" }
    var status: String { values["status"] as? String ?? "draft" }
    var archived: Bool { values["archived_at"] as? String != nil }
    var kind: String { values["kind"] as? String ?? "regular" }
}

@MainActor
final class NativeCampaignStore: ObservableObject {
    @Published var campaigns: [NativeCampaignRecord] = []
    @Published var mailboxes: [NativeCategory] = []
    @Published var tags: [NativeCategory] = []
    @Published var busy = false
    @Published var loading = false
    @Published var error: String?
    @Published var enabled = false
    @Published var hasMore = false
    let workspaceID: String
    let account: AccountSession
    private var generation = UUID()
    private var archived = false
    init(account: AccountSession, workspaceID: String) { self.account = account; self.workspaceID = workspaceID }
    func request(_ action: String, _ extra: [String: Any] = [:]) async throws -> [String: Any] {
        var payload = extra; payload["action"] = action; payload["workspace_id"] = workspaceID
        let data = try await account.workspaceRequest("wrxs-campaigns", method: "POST", body: JSONSerialization.data(withJSONObject: payload), servicePath: "functions/v1/")
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw WorkspaceFailure(message: "Unable to read the campaign response.") }
        return object
    }
    func load(archived: Bool, more: Bool = false) async {
        guard !busy, !loading else { return }
        loading = true; error = nil; self.archived = archived
        let version = UUID(); generation = version
        defer { if generation == version { loading = false } }
        do {
            let response = try await request("list", ["archived": archived, "offset": more ? campaigns.count : 0])
            let config = try await request("config")
            guard generation == version else { return }
            let values = (response["campaigns"] as? [[String: Any]] ?? []).map { NativeCampaignRecord(values: $0) }
            if more { campaigns += values.filter { value in !campaigns.contains { $0.id == value.id } } } else { campaigns = values }
            hasMore = response["has_more"] as? Bool ?? false; enabled = config["enabled"] as? Bool ?? false
            mailboxes = (config["mailboxes"] as? [[String: Any]] ?? []).compactMap { row in
                guard let id = row["id"] as? String, let name = row["email"] as? String else { return nil }; return NativeCategory(id: id, name: name)
            }
            tags = (config["tags"] as? [[String: Any]] ?? []).compactMap { row in
                guard let id = row["id"] as? String, let name = row["name"] as? String else { return nil }; return NativeCategory(id: id, name: name)
            }
        } catch { self.error = error.localizedDescription }
    }
    func mutate(_ action: String, _ extra: [String: Any]) async throws -> [String: Any] {
        guard !busy, !loading else { throw WorkspaceFailure(message: "Wait for the current campaign request to finish.") }
        busy = true; defer { busy = false }
        return try await request(action, extra)
    }
}

struct NativeCampaignsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store: NativeCampaignStore
    @State private var archived = false
    @State private var search = ""
    @State private var selected: NativeCampaignRecord?
    @State private var web: WorkspaceShortcut?
    @State private var pendingAdvanced = false
    let websiteStore: WKWebsiteDataStore
    init(account: AccountSession, workspaceID: String, websiteStore: WKWebsiteDataStore) {
        _store = StateObject(wrappedValue: NativeCampaignStore(account: account, workspaceID: workspaceID)); self.websiteStore = websiteStore
    }
    var body: some View {
        NavigationStack {
            List {
                Picker("Campaigns", selection: $archived) { Text("Active").tag(false); Text("Archived").tag(true) }.pickerStyle(.segmented).disabled(store.busy || store.loading)
                if store.loading { ProgressView("Loading campaigns…") }
                if let error = store.error { Text(error).foregroundStyle(.red); Button("Refresh") { Task { await store.load(archived: archived) } } }
                if !store.enabled { Text("Scheduled sending is currently unavailable. Drafts remain available.").font(.footnote).foregroundStyle(.secondary) }
                ForEach(store.campaigns.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { campaign in
                    Button { selected = campaign } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(campaign.name).foregroundStyle(.primary)
                            Text("\(campaign.kind == "ab" ? "A/B test" : campaign.kind == "sequence" ? "Multistage" : "Regular") · \(campaign.status.capitalized)").font(.caption).foregroundStyle(.secondary)
                        }
                    }.disabled(store.busy)
                }
                if store.hasMore { Button("Load more campaigns") { Task { await store.load(archived: archived, more: true) } }.disabled(store.loading || store.busy) }
                if store.campaigns.isEmpty && !store.loading && store.error == nil { Text("No campaigns here yet.").foregroundStyle(.secondary) }
            }
            .navigationTitle("Campaigns").searchable(text: $search, prompt: "Search loaded campaigns")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(store.busy) }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Regular") { create("regular") }; Button("A/B test") { create("ab") }; Button("Multistage") { create("sequence") }
                    } label: { Image(systemName: "plus") }.accessibilityLabel("New campaign").disabled(store.busy || store.loading)
                }
            }
            .task(id: archived) { await store.load(archived: archived) }
            .refreshable { await store.load(archived: archived) }
            .sheet(item: $selected, onDismiss: {
                if pendingAdvanced { pendingAdvanced = false; web = WorkspaceShortcut(title: "Campaign editor", path: "/crm/campaigns") }
                Task { await store.load(archived: archived) }
            }) { campaign in
                NativeCampaignDetail(store: store, initial: campaign) { pendingAdvanced = true }
            }
            .sheet(item: $web) { route in NativeWorkspaceShortcut(account: store.account, store: websiteStore, workspaceID: store.workspaceID, route: route) }
        }.interactiveDismissDisabled(store.busy || selected != nil)
    }
    private func create(_ kind: String) {
        Task {
            do { let response = try await store.mutate("create", ["kind": kind]); if let value = response["campaign"] as? [String: Any] { selected = NativeCampaignRecord(values: value) } }
            catch { store.error = "\(error.localizedDescription) Refresh before creating again; the draft may already exist." }
        }
    }
}

private struct NativeCampaignDetail: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: NativeCampaignStore
    let initial: NativeCampaignRecord
    let openAdvanced: () -> Void
    @State private var campaign: NativeCampaignRecord
    @State private var recipients: [[String: Any]] = []
    @State private var loading = false
    @State private var error: String?
    @State private var editor = false
    @State private var audience = false
    @State private var pipeline = false
    @State private var deliveryReview = false
    @State private var action: String?
    @State private var recipientAction: (action: String, id: String, email: String)?
    init(store: NativeCampaignStore, initial: NativeCampaignRecord, openAdvanced: @escaping () -> Void) {
        self.store = store; self.initial = initial; self.openAdvanced = openAdvanced; _campaign = State(initialValue: initial)
    }
    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView("Loading campaign…") }
                if let error { Text(error).foregroundStyle(.red); Button("Refresh campaign") { Task { await reload() } } }
                Section("Campaign") {
                    LabeledContent("Status", value: campaign.status.capitalized)
                    LabeledContent("From", value: store.mailboxes.first { $0.id == campaign.values["mailbox_id"] as? String }?.name ?? "Mailbox unavailable")
                    LabeledContent("Time zone", value: campaign.values["time_zone"] as? String ?? "")
                    Text("Starts \(campaign.values["start_at"] as? String ?? "")").font(.caption)
                    Text("\(campaign.values["window_start"] as? Int ?? 0):00–\(campaign.values["window_end"] as? Int ?? 0):00 · up to \(campaign.values["daily_limit"] as? Int ?? 0)/day · \(campaign.values["interval_minutes"] as? Int ?? 0) minutes apart").font(.caption)
                    if let code = campaign.values["error_code"] as? String { Text(code.replacingOccurrences(of: "_", with: " ")).foregroundStyle(.orange) }
                }
                Section("Saved tag automation") {
                    ForEach(NativeCampaignTagRule.allCases) { rule in
                        let ids = campaign.values[rule.rawValue] as? [String] ?? []
                        LabeledContent(rule.title, value: ids.isEmpty ? "None" : ids.map { id in store.tags.first { $0.id == id }?.name ?? "Unavailable tag" }.joined(separator: ", "))
                    }
                }
                Section("Saved messages") {
                    let steps = campaign.values["steps"] as? [[String: Any]] ?? []
                    ForEach(steps.indices, id: \.self) { step in
                        let variants = steps[step]["variants"] as? [[String: Any]] ?? []
                        ForEach(variants.indices, id: \.self) { variant in
                            Text("Message \(step + 1) · variant \(variant + 1)").font(.caption).foregroundStyle(.secondary)
                            Text(variants[variant]["subject"] as? String ?? "").font(.headline)
                            Text(variants[variant]["body"] as? String ?? "").textSelection(.enabled)
                        }
                    }
                }
                if campaign.values["pipeline_stages"] is [[String: Any]] {
                    Section { Button("Open pipeline board", systemImage: "rectangle.split.3x1") { pipeline = true }.disabled(loading || store.busy) }
                }
                Section {
                    Button("Delivery history and review", systemImage: "envelope.badge") { deliveryReview = true }.disabled(loading || store.busy)
                }
                Section("Manage") {
                    if !campaign.archived {
                        if ["draft", "paused"].contains(campaign.status) { Button("Edit campaign", systemImage: "pencil") { editor = true } }
                        if ["draft", "paused", "running"].contains(campaign.status) { Button("Add recipients", systemImage: "person.badge.plus") { audience = true } }
                        if campaign.status == "draft" { Button("Review and launch", systemImage: "paperplane") { action = "launch" }.disabled(!store.enabled) }
                        if campaign.status == "running" { Button("Pause sending") { action = "pause" } }
                        if campaign.status == "paused" { Button("Review and resume") { action = "resume" }.disabled(!store.enabled) }
                        if ["draft", "running", "paused"].contains(campaign.status) { Button("Cancel campaign", role: .destructive) { action = "cancel" } }
                    }
                    Button(campaign.archived ? "Restore campaign" : "Archive campaign") { action = campaign.archived ? "restore" : "archive" }
                    Button("Open full web campaign editor") { openAdvanced(); dismiss() }
                }.disabled(store.busy || loading)
                Section {
                    ForEach(recipients.indices, id: \.self) { i in
                        let row = recipients[i]
                        VStack(alignment: .leading, spacing: 6) {
                            Text(row["email"] as? String ?? "Recipient").textSelection(.enabled)
                            Text(row["status"] as? String ?? "").font(.caption).foregroundStyle(.secondary)
                            if let code = row["error_code"] as? String { Text(code.replacingOccurrences(of: "_", with: " ")).font(.caption).foregroundStyle(.orange) }
                            if !campaign.archived, let id = row["id"] as? String {
                                Button(campaign.status == "draft" ? "Remove recipient" : "Stop follow-ups", role: .destructive) {
                                    recipientAction = (campaign.status == "draft" ? "remove" : "stop", id, row["email"] as? String ?? "this recipient")
                                }.font(.caption).disabled(store.busy || loading)
                            }
                        }
                    }
                } header: { Text("Recipients") } footer: { Text("The API shows up to 500 recipients. Use Delivery history and review to inspect sends or resolve recipients. The web editor remains available for additional audience tools. Stopping follow-ups cannot recall an email already submitted.") }
            }
            .navigationTitle(campaign.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(store.busy || loading) } }
            .task { await reload() }.refreshable { await reload() }
            .sheet(isPresented: $editor, onDismiss: { Task { await reload() } }) { NativeCampaignEditor(store: store, campaign: campaign) }
            .sheet(isPresented: $deliveryReview, onDismiss: { Task { await reload() } }) { NativeDeliveryReview(store: store, campaignID: campaign.id) }
            .sheet(isPresented: $pipeline, onDismiss: { Task { await reload() } }) { NativePipelineBoard(store: store, campaignID: campaign.id) }
            .sheet(isPresented: $audience, onDismiss: { Task { await reload() } }) { NativeCampaignAudience(store: store, campaign: campaign) }
            .confirmationDialog("\((action ?? "").capitalized) \(campaign.name)?", isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }), titleVisibility: .visible) {
                Button("Confirm \(action ?? "change")") { let value = action!; action = nil; perform(value) }
            } message: { Text(action == "launch" || action == "resume" ? "Authorise sending the saved messages through the mailbox shown above to this campaign’s audience, within its saved schedule and pacing. Review messages and recipients first. Replies, bounces and unsubscribes stop follow-ups." : "Apply this change to the saved campaign. Server sending and pending-delivery rules still apply.") }
            .confirmationDialog("\(recipientAction?.action == "remove" ? "Remove" : "Stop follow-ups for") \(recipientAction?.email ?? "recipient")?", isPresented: Binding(get: { recipientAction != nil }, set: { if !$0 { recipientAction = nil } }), titleVisibility: .visible) {
                Button("Confirm", role: .destructive) { guard let value = recipientAction else { return }; recipientAction = nil; perform(value.action, ["recipient_id": value.id]) }
            }
        }.interactiveDismissDisabled(store.busy || loading || editor || audience || pipeline || deliveryReview)
    }
    private func reload() async {
        guard !loading, !store.busy else { return }; loading = true; defer { loading = false }
        do { let response = try await store.request("get", ["id": initial.id]); guard let value = response["campaign"] as? [String: Any] else { throw WorkspaceFailure(message: "Campaign unavailable.") }; campaign = NativeCampaignRecord(values: value); recipients = response["recipients"] as? [[String: Any]] ?? []; error = nil }
        catch { self.error = error.localizedDescription }
    }
    private func perform(_ action: String, _ extra: [String: Any] = [:]) {
        Task { do { var body = extra; body["id"] = campaign.id; _ = try await store.mutate(action, body); await reload() } catch { self.error = error.localizedDescription } }
    }
}
