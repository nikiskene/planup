import SwiftUI

private struct NativeRichMessageRoute: Identifiable {
    let id = UUID()
    let step: Int
    let variant: Int
    let body: String
    let html: String
}

struct NativeCampaignEditor: View {
    @ObservedObject var store: NativeCampaignStore
    let campaign: NativeCampaignRecord
    @State private var draft: [String: Any]
    @State private var richMessage: NativeRichMessageRoute?
    init(store: NativeCampaignStore, campaign: NativeCampaignRecord) { self.store = store; self.campaign = campaign; _draft = State(initialValue: campaign.values) }
    private var steps: [[String: Any]] { draft["steps"] as? [[String: Any]] ?? [] }
    private var changed: Bool {
        (try? JSONSerialization.data(withJSONObject: draft, options: .sortedKeys)) != (try? JSONSerialization.data(withJSONObject: campaign.values, options: .sortedKeys))
    }
    var body: some View {
        SettingsEditorFrame(title: "Edit campaign", changed: changed, canSave: !store.busy && !store.loading) {
            Form {
                Section("Campaign") {
                    TextField("Name", text: text("name"))
                    Picker("Sending mailbox", selection: text("mailbox_id")) {
                        Text("Choose mailbox").tag("")
                        ForEach(store.mailboxes) { Text($0.name).tag($0.id) }
                    }.disabled(campaign.status != "draft")
                    TextField("Sender details", text: text("sender_details"), axis: .vertical)
                    TextField("Experiment brief", text: text("experiment_brief"), axis: .vertical)
                    Toggle("Track opens", isOn: boolean("track_opens"))
                    Toggle("Track clicks", isOn: boolean("track_clicks"))
                }
                NativeCampaignTagSettings(draft: $draft, tags: store.tags, editable: campaign.status == "draft")
                Section("Schedule") {
                    DatePicker("Start", selection: Binding(get: { WorkspaceDates.instant(draft["start_at"] as? String ?? "") ?? Date() }, set: { draft["start_at"] = ISO8601DateFormatter().string(from: $0) }))
                    TextField("Time zone", text: text("time_zone")).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Stepper("Window starts: \(draft["window_start"] as? Int ?? 0):00", value: number("window_start"), in: 0...23)
                    Stepper("Window ends: \(draft["window_end"] as? Int ?? 0):00", value: number("window_end"), in: 1...24)
                    Stepper("Daily limit: \(draft["daily_limit"] as? Int ?? 1)", value: number("daily_limit"), in: 1...100)
                    Stepper("Spacing: \(draft["interval_minutes"] as? Int ?? 2) minutes", value: number("interval_minutes"), in: 2...1440)
                    ForEach(0..<7, id: \.self) { day in
                        Toggle(["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][day], isOn: Binding(get: { (draft["weekdays"] as? [Int] ?? []).contains(day) }, set: { enabled in
                            var days = draft["weekdays"] as? [Int] ?? []; days.removeAll { $0 == day }; if enabled { days.append(day) }; draft["weekdays"] = days.sorted()
                        }))
                    }
                }
                NativePipelineSettings(draft: $draft, originalStatus: campaign.status)
                ForEach(steps.indices, id: \.self) { step in
                    Section("Message \(step + 1)") {
                        if let name = steps[step]["name"] as? String { Text(name).font(.headline) }
                        let variants = steps[step]["variants"] as? [[String: Any]] ?? []
                        ForEach(variants.indices, id: \.self) { variant in
                            if variants.count > 1 { Text(variant == 0 ? "Variant A" : "Variant B").font(.headline) }
                            TextField("Subject", text: message(step, variant, "subject"))
                            Text(variants[variant]["body"] as? String ?? "No message yet").lineLimit(5).foregroundStyle(.secondary)
                            Button("Edit formatted message", systemImage: "textformat") {
                                richMessage = NativeRichMessageRoute(step: step, variant: variant, body: variants[variant]["body"] as? String ?? "", html: variants[variant]["body_html"] as? String ?? "")
                            }
                        }
                    }
                }
                Section { Text("Personalisation: {{first_name}}, {{last_name}}, {{name}}, {{company}}, {{email}}. A/B allocation is preserved. Tag rules are configured above. Pipeline routing is configured above. Saving never starts sending.").font(.footnote).foregroundStyle(.secondary) }
            }
        } save: {
            guard !store.busy else { throw WorkspaceFailure(message: "Wait for the current request.") }
            try NativeCampaignTagValidation.validate(draft, original: campaign.values, tags: store.tags, editable: campaign.status == "draft")
            try NativePipelineRules.validate(draft)
            let current = try await store.request("get", ["id": campaign.id])
            guard let values = current["campaign"] as? [String: Any] else { throw WorkspaceFailure(message: "Campaign unavailable.") }
            let currentData = try JSONSerialization.data(withJSONObject: values, options: .sortedKeys)
            let originalData = try JSONSerialization.data(withJSONObject: campaign.values, options: .sortedKeys)
            guard currentData == originalData else {
                throw WorkspaceFailure(message: "This campaign changed. Keep a copy of your text and reopen the editor before saving.")
            }
            _ = try await store.mutate("save", ["id": campaign.id, "campaign": draft])
        }
        .sheet(item: $richMessage) { route in
            NativeRichMessageEditor(originalBody: route.body, originalHTML: route.html) { body, html in
                var messages = steps
                guard messages.indices.contains(route.step), var variants = messages[route.step]["variants"] as? [[String: Any]], variants.indices.contains(route.variant) else { return }
                variants[route.variant]["body"] = body; variants[route.variant]["body_html"] = html
                messages[route.step]["variants"] = variants; draft["steps"] = messages
            }
        }
    }
    private func text(_ key: String) -> Binding<String> { Binding(get: { draft[key] as? String ?? "" }, set: { draft[key] = $0.isEmpty && key == "mailbox_id" ? NSNull() : $0 as Any }) }
    private func number(_ key: String) -> Binding<Int> { Binding(get: { draft[key] as? Int ?? 0 }, set: { draft[key] = $0 }) }
    private func boolean(_ key: String) -> Binding<Bool> { Binding(get: { draft[key] as? Bool ?? false }, set: { draft[key] = $0 }) }
    private func message(_ step: Int, _ variant: Int, _ key: String) -> Binding<String> {
        Binding(get: { ((steps[step]["variants"] as? [[String: Any]])?[variant][key] as? String) ?? "" }, set: { value in
            var messages = steps; var variants = messages[step]["variants"] as? [[String: Any]] ?? []; variants[variant][key] = value; messages[step]["variants"] = variants; draft["steps"] = messages
        })
    }
}

struct NativeCampaignAudience: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: NativeCampaignStore
    let campaign: NativeCampaignRecord
    @State private var contacts: [[String: Any]] = []
    @State private var selected = Set<String>()
    @State private var query = ""
    @State private var offset = 0
    @State private var more = false
    @State private var loading = false
    @State private var error: String?
    @State private var tag = ""
    @State private var confirm = false
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Add by tag instead", selection: $tag) { Text("Select contacts below").tag(""); ForEach(store.tags) { Text($0.name).tag($0.id) } }
                    Text("Only eligible active contacts are added. Duplicate, suppressed and previously sent/tagged addresses are excluded. Adding to a running campaign can schedule messages immediately.").font(.footnote).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red); Button("Retry") { Task { await load(reset: true) } } }
                if loading { ProgressView() }
                if tag.isEmpty {
                    ForEach(contacts.indices, id: \.self) { i in
                        if let id = contacts[i]["id"] as? String {
                            Button { if !selected.insert(id).inserted { selected.remove(id) } } label: {
                                HStack { Text(contacts[i]["email"] as? String ?? "Contact"); Spacer(); if selected.contains(id) { Image(systemName: "checkmark") } }
                            }.disabled(store.busy || selected.count >= 500 && !selected.contains(id))
                        }
                    }
                    if more { Button("Load more contacts") { Task { await load(reset: false) } }.disabled(loading) }
                }
            }
            .navigationTitle("Add recipients").searchable(text: $query)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(store.busy) }
                ToolbarItem(placement: .confirmationAction) { Button("Add") { confirm = true }.disabled(store.busy || loading || (tag.isEmpty && selected.isEmpty)) }
            }
            .task(id: query) { do { try await Task.sleep(for: .milliseconds(300)); try Task.checkCancellation(); await load(reset: true) } catch {} }
            .confirmationDialog("Add recipients to \(campaign.name)?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Add recipients") {
                    Task {
                        do {
                            let payload: [String: Any] = tag.isEmpty ? ["id": campaign.id, "contact_ids": Array(selected)] : ["id": campaign.id, "tag_id": tag]
                            _ = try await store.mutate("add", payload); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
            } message: { Text("\(tag.isEmpty ? "\(selected.count) selected contacts" : "All eligible contacts carrying the selected tag"). A running campaign may begin sending to them within its saved schedule.") }
        }.interactiveDismissDisabled(store.busy || !selected.isEmpty)
    }
    private func load(reset: Bool) async {
        let requested = query
        if reset { offset = 0 }
        let page = offset; loading = true
        defer { if query == requested { loading = false } }
        do {
            let response = try await store.request("contacts", ["q": requested, "offset": page])
            try Task.checkCancellation(); guard query == requested else { return }
            let values = response["contacts"] as? [[String: Any]] ?? []
            if reset { contacts = values } else { contacts += values }
            offset = page + values.count; more = values.count == 50; error = nil
        } catch { if query == requested && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
