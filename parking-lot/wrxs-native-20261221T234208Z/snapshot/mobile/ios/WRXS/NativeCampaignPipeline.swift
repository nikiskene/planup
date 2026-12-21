import SwiftUI

struct NativePipelineSettings: View {
    @Binding var draft: [String: Any]
    let originalStatus: String
    private var stages: [[String: Any]] { draft["pipeline_stages"] as? [[String: Any]] ?? [] }
    private var steps: [[String: Any]] { draft["steps"] as? [[String: Any]] ?? [] }
    var body: some View {
        Section("Pipeline routing") {
            if stages.isEmpty {
                Button("Set up pipeline") { setup() }
                Text("Creates sending and waiting stages from the current messages. Saving preserves sent history.").font(.caption).foregroundStyle(.secondary)
            } else {
                Picker("New leads enter", selection: Binding(get: { draft["initial_stage_id"] as? String ?? "" }, set: { draft["initial_stage_id"] = $0 })) {
                    ForEach(stages.indices, id: \.self) { i in Text(name(i)).tag(id(i)) }
                }
                ForEach(stages.indices, id: \.self) { i in
                    DisclosureGroup(name(i)) {
                        TextField("Stage name", text: string(i, "name"))
                        Toggle("Automatically queue email", isOn: Binding(get: { stages[i]["automatic"] as? Bool ?? false }, set: { value in update(i, "automatic", value); if value { update(i, "terminal", false) } }))
                        Toggle("Final stage", isOn: Binding(get: { stages[i]["terminal"] as? Bool ?? false }, set: { value in update(i, "terminal", value); if value { update(i, "automatic", false) } }))
                        if stages[i]["automatic"] as? Bool != true && stages[i]["terminal"] as? Bool != true {
                            destination("On human reply", i, "reply_stage_id")
                            if !(stages[i]["reply_stage_id"] as? String ?? "").isEmpty {
                                Picker("Reply policy", selection: Binding(get: { stages[i]["reply_policy"] as? String ?? "reviewed" }, set: { update(i, "reply_policy", $0) })) {
                                    Text("After interested reply is confirmed").tag("reviewed")
                                    Text("Any human reply except opt-outs/rejections").tag("any")
                                }
                            }
                            destination("With no human reply", i, "no_reply_stage_id")
                            if !(stages[i]["no_reply_stage_id"] as? String ?? "").isEmpty {
                                Stepper("Wait \(stages[i]["no_reply_days"] as? Int ?? 5) days", value: Binding(get: { stages[i]["no_reply_days"] as? Int ?? 5 }, set: { update(i, "no_reply_days", $0) }), in: 1...90)
                            }
                        }
                        HStack {
                            Button("Move up") { reorder(i, -1) }.disabled(i == 0)
                            Button("Move down") { reorder(i, 1) }.disabled(i == stages.count - 1)
                        }.buttonStyle(.borderless)
                        Button("Remove stage", role: .destructive) { var values = stages; values.remove(at: i); draft["pipeline_stages"] = values }.disabled(stages.count <= 1 || referenced(id(i)))
                        if referenced(id(i)) { Text("Move its leads and remove initial, transition and email references before deleting this stage.").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Button("Add stage") {
                    var values = stages; values.append(["id": UUID().uuidString.lowercased(), "name": "Stage \(values.count + 1)", "automatic": false]); draft["pipeline_stages"] = values
                }.disabled(stages.count >= 20)
                Text("Automatic stages queue their email. Parking stages wait for a manual action or transition. Final stages stop progression. Microsoft acceptance does not confirm inbox delivery.").font(.caption).foregroundStyle(.secondary)
            }
        }
        if !stages.isEmpty {
            ForEach(steps.indices, id: \.self) { index in
                Section("Email \(index + 1) routing") {
                    TextField("Email name", text: Binding(get: { steps[index]["name"] as? String ?? "Email \(index + 1)" }, set: { updateStep(index, "name", $0) }))
                    ForEach(stages.indices.filter { stages[$0]["terminal"] as? Bool != true }, id: \.self) { i in
                        Toggle("Starts in \(name(i))", isOn: Binding(get: { (steps[index]["start_stage_ids"] as? [String] ?? []).contains(id(i)) }, set: { enabled in
                            var starts = steps[index]["start_stage_ids"] as? [String] ?? []; starts.removeAll { $0 == id(i) }; if enabled { starts.append(id(i)) }; updateStep(index, "start_stage_ids", starts)
                        }))
                    }
                    Picker("After accepted send", selection: Binding(get: { steps[index]["sent_stage_id"] as? String ?? "" }, set: { updateStep(index, "sent_stage_id", $0) })) {
                        Text("Choose stage").tag("")
                        ForEach(stages.indices, id: \.self) { i in Text(name(i)).tag(id(i)) }
                    }
                    Stepper("Entry delay: \(steps[index]["delay_days"] as? Int ?? 0) days", value: Binding(get: { steps[index]["delay_days"] as? Int ?? 0 }, set: { updateStep(index, "delay_days", $0) }), in: 0...90)
                    if originalStatus == "draft" && steps.count > 1 { Button("Remove email", role: .destructive) { var values = steps; values.remove(at: index); draft["steps"] = values } }
                }
            }
            if draft["kind"] as? String == "sequence" {
                Section {
                    Button("Append email rule") {
                        var values = steps
                        values.append(["id": UUID().uuidString.lowercased(), "name": "Email \(values.count + 1)", "delay_days": 0, "start_stage_ids": [String](), "sent_stage_id": "", "variants": [["subject": "", "body": ""]]])
                        draft["steps"] = values
                    }.disabled(steps.count >= 10)
                    Text("Each start stage may trigger one email rule. Each email sends at most once to a recipient. After launch, existing email IDs and order are retained; new emails append at the end.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func id(_ i: Int) -> String { stages[i]["id"] as? String ?? "" }
    private func name(_ i: Int) -> String { stages[i]["name"] as? String ?? "Stage" }
    private func string(_ i: Int, _ key: String) -> Binding<String> { Binding(get: { stages[i][key] as? String ?? "" }, set: { update(i, key, $0) }) }
    private func update(_ i: Int, _ key: String, _ value: Any) { var values = stages; values[i][key] = value; draft["pipeline_stages"] = values }
    private func updateStep(_ i: Int, _ key: String, _ value: Any) { var values = steps; values[i][key] = value; draft["steps"] = values }
    private func reorder(_ i: Int, _ delta: Int) { var values = stages; values.swapAt(i, i + delta); draft["pipeline_stages"] = values }
    private func destination(_ label: String, _ index: Int, _ key: String) -> some View {
        Picker(label, selection: Binding(get: { stages[index][key] as? String ?? "" }, set: { update(index, key, $0.isEmpty ? NSNull() : $0 as Any); if key == "no_reply_stage_id" && stages[index]["no_reply_days"] == nil { update(index, "no_reply_days", 5) } })) {
            Text("Stay here").tag("")
            ForEach(stages.indices.filter { $0 != index }, id: \.self) { i in Text(name(i)).tag(id(i)) }
        }
    }
    private func referenced(_ stage: String) -> Bool {
        draft["initial_stage_id"] as? String == stage || stages.contains { $0["reply_stage_id"] as? String == stage || $0["no_reply_stage_id"] as? String == stage } || steps.contains { ($0["start_stage_ids"] as? [String] ?? []).contains(stage) || $0["sent_stage_id"] as? String == stage }
    }
    private func setup() {
        guard !steps.isEmpty, steps.count <= 10 else { return }
        let ids = steps.map { _ in (UUID().uuidString.lowercased(), UUID().uuidString.lowercased()) }
        var columns: [[String: Any]] = []; var messages = steps
        for i in steps.indices {
            columns.append(["id": ids[i].0, "name": i == 0 ? "Ready to send" : "Send email \(i + 1)", "automatic": true])
            var sent: [String: Any] = ["id": ids[i].1, "name": "Email \(i + 1) sent", "automatic": false, "reply_policy": "reviewed"]
            if i + 1 < steps.count { sent["no_reply_stage_id"] = ids[i + 1].0; sent["no_reply_days"] = max(1, steps[i + 1]["delay_days"] as? Int ?? 1) }
            columns.append(sent)
            messages[i]["id"] = UUID().uuidString.lowercased(); messages[i]["name"] = "Email \(i + 1)"; messages[i]["delay_days"] = 0
            messages[i]["start_stage_ids"] = [ids[i].0]; messages[i]["sent_stage_id"] = ids[i].1
        }
        draft["pipeline_stages"] = columns; draft["initial_stage_id"] = ids[0].0; draft["steps"] = messages
    }
}

struct NativePipelineBoard: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: NativeCampaignStore
    let campaignID: String
    @State private var campaign: [String: Any] = [:]
    @State private var recipients: [[String: Any]] = []
    @State private var events: [[String: Any]] = []
    @State private var search = ""
    @State private var loading = false
    @State private var error: String?
    @State private var pending: [String: Any]?
    @State private var summary = ""
    private var stages: [[String: Any]] { campaign["pipeline_stages"] as? [[String: Any]] ?? [] }
    private var canMove: Bool { !loading && !store.busy && campaign["archived_at"] as? String == nil && ["draft", "running", "paused", "completed"].contains(campaign["status"] as? String ?? "") }
    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView("Loading pipeline…") }
                if let error { Text(error).foregroundStyle(.red); Button("Refresh") { Task { await load() } } }
                ForEach(stages.indices, id: \.self) { index in
                    let stage = stages[index]; let id = stage["id"] as? String ?? ""
                    Section(stage["name"] as? String ?? "Stage") {
                        Text(stage["terminal"] as? Bool == true ? "Final stage" : stage["automatic"] as? Bool == true ? "Automatic email" : "Parking stage").font(.caption).foregroundStyle(.secondary)
                        ForEach(recipients.indices.filter { recipients[$0]["pipeline_stage_id"] as? String == id && (search.isEmpty || (recipients[$0]["email"] as? String ?? "").localizedCaseInsensitiveContains(search)) }, id: \.self) { i in
                            recipientRow(recipients[i])
                        }
                    }
                }
                Section("Unassigned") {
                    ForEach(recipients.indices.filter { (recipients[$0]["pipeline_stage_id"] as? String) == nil && (search.isEmpty || (recipients[$0]["email"] as? String ?? "").localizedCaseInsensitiveContains(search)) }, id: \.self) { i in recipientRow(recipients[i]) }
                }
                Section("Recent stage activity") {
                    ForEach(events.indices, id: \.self) { i in
                        Text("\(events[i]["reason"] as? String ?? "Move") → \(stageName(events[i]["to_stage"] as? String)) · \(events[i]["created_at"] as? String ?? "")").font(.caption)
                    }
                }
                Section { Text("Shows up to 500 recipients and 100 recent stage events. Refresh for current state. Stage moves can schedule email; submitted messages cannot be recalled.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Pipeline").searchable(text: $search, prompt: "Search loaded recipients")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(store.busy) } }
            .task { await load() }.refreshable { await load() }
            .confirmationDialog("Confirm pipeline action", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
                Button("Confirm") {
                    guard let payload = pending, let action = payload["action"] as? String else { return }; pending = nil
                    Task { do { _ = try await store.mutate(action, payload); await load() } catch { self.error = error.localizedDescription } }
                }
            } message: { Text(summary) }
        }.interactiveDismissDisabled(store.busy)
    }
    private func stageName(_ id: String?) -> String { stages.first { $0["id"] as? String == id }?["name"] as? String ?? "Earlier stage" }
    private func recipientRow(_ row: [String: Any]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row["email"] as? String ?? "Recipient")
            Text(row["status"] as? String ?? "").font(.caption).foregroundStyle(.secondary)
            Menu("Move or queue email") {
                ForEach(stages.indices, id: \.self) { i in
                    Button("Move to \(stages[i]["name"] as? String ?? "stage")") { prepare(row, stages[i], send: false) }
                }
                if let stage = stages.first(where: { $0["id"] as? String == row["pipeline_stage_id"] as? String }), stage["terminal"] as? Bool != true {
                    Button("Queue this stage’s email") { prepare(row, stage, send: true) }
                }
            }.disabled(!canMove || ["unsubscribed", "bounced", "needs_review", "stopped", "auto_reply"].contains(row["status"] as? String ?? ""))
        }
    }
    private func prepare(_ row: [String: Any], _ stage: [String: Any], send: Bool) {
        guard let recipient = row["id"] as? String, let target = stage["id"] as? String else { return }
        let expected: Any = (row["pipeline_stage_id"] as? String).map { $0 as Any } ?? NSNull()
        pending = ["action": send ? "queue_stage_email" : "move_stage", "id": campaignID, "recipient_id": recipient, "stage_id": target, "expected_stage": expected]
        summary = "\(row["email"] as? String ?? "Recipient") → \(stage["name"] as? String ?? "stage"). \(send || stage["automatic"] as? Bool == true ? "This can queue an email using the campaign’s saved messages, schedule and pacing." : "This moves the lead to the selected stage; configured transitions still apply.") Already accepted emails are not resent."
    }
    private func load() async {
        guard !loading, !store.busy else { return }; loading = true; defer { loading = false }
        do { let response = try await store.request("get", ["id": campaignID]); guard let value = response["campaign"] as? [String: Any] else { throw WorkspaceFailure(message: "Campaign unavailable.") }; campaign = value; recipients = response["recipients"] as? [[String: Any]] ?? []; events = response["pipeline_events"] as? [[String: Any]] ?? []; error = nil }
        catch { self.error = error.localizedDescription; campaign = [:] }
    }
}

enum NativePipelineRules {
    static func validate(_ campaign: [String: Any]) throws {
        guard let stages = campaign["pipeline_stages"] as? [[String: Any]] else { return }
        func invalid(_ message: String) -> WorkspaceFailure { WorkspaceFailure(message: message) }
        let ids = stages.compactMap { $0["id"] as? String }
        guard (1...20).contains(stages.count), ids.count == stages.count, Set(ids).count == ids.count,
              let initial = campaign["initial_stage_id"] as? String, ids.contains(initial) else { throw invalid("Choose a valid initial stage and keep between 1 and 20 stages.") }
        for stage in stages {
            let name = (stage["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 80 else { throw invalid("Give every stage a name of up to 80 characters.") }
            if stage["terminal"] as? Bool == true && stage["automatic"] as? Bool == true { throw invalid("A final stage cannot send automatically.") }
            for field in ["reply_stage_id", "no_reply_stage_id"] {
                if let target = stage[field] as? String, !target.isEmpty {
                    guard ids.contains(target), target != stage["id"] as? String else { throw invalid("Transitions must point to a different existing stage.") }
                }
            }
        }
        let steps = campaign["steps"] as? [[String: Any]] ?? []
        var starts = Set<String>(); var rules = Set<String>()
        for step in steps {
            guard let rule = step["id"] as? String, rules.insert(rule).inserted,
                  let sources = step["start_stage_ids"] as? [String], !sources.isEmpty,
                  let target = step["sent_stage_id"] as? String, ids.contains(target), !sources.contains(target) else {
                throw invalid("Each email needs start stages and a different after-send destination.")
            }
            for source in sources {
                guard ids.contains(source), starts.insert(source).inserted,
                      stages.first(where: { $0["id"] as? String == source })?["terminal"] as? Bool != true else {
                    throw invalid("Each non-final start stage may trigger only one email rule.")
                }
            }
        }
    }
}
