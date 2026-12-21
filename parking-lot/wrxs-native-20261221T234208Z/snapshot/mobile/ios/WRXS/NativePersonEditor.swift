import SwiftUI

struct NativePersonEditor: View {
    @ObservedObject var store: NativeWorkspaceStore
    let original: NativePerson?
    let workspace: String
    var onSaved: (NativePerson) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var first: String
    @State private var last: String
    @State private var email: String
    @State private var phone: String
    @State private var linkedin: String
    @State private var status: String
    @State private var company: String
    @State private var deal: String
    @State private var active: Bool
    @State private var error: String?
    @State private var submitting = false
    init(store: NativeWorkspaceStore, original: NativePerson?, workspace: String, onSaved: @escaping (NativePerson) -> Void) {
        self.store = store; self.original = original; self.workspace = workspace; self.onSaved = onSaved
        _first = State(initialValue: original?.first_name ?? "")
        _last = State(initialValue: original?.last_name ?? "")
        _email = State(initialValue: original?.email ?? "")
        _phone = State(initialValue: original?.phone ?? "")
        _linkedin = State(initialValue: original?.linkedin_url ?? "")
        _status = State(initialValue: original?.lead_status ?? "")
        _company = State(initialValue: original?.company_id ?? "")
        _deal = State(initialValue: original?.associated_deal_id ?? "")
        _active = State(initialValue: original?.is_active ?? true)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Person") {
                    TextField("First name", text: $first).textContentType(.givenName)
                    TextField("Last name", text: $last).textContentType(.familyName)
                    TextField("Email", text: $email).keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Phone", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    TextField("LinkedIn URL", text: $linkedin).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Relationship") {
                    Toggle("Active", isOn: $active)
                    Picker("Status", selection: $status) {
                        Text("No status").tag("")
                        ForEach(store.peopleStatuses, id: \.key) { Text($0.name).tag($0.key) }
                        if let current = original?.lead_status, !store.peopleStatuses.contains(where: { $0.key == current }) { Text(current).tag(current) }
                    }
                    Picker("Company", selection: $company) {
                        Text("None").tag("")
                        ForEach(store.companies) { Text($0.name).tag($0.id) }
                        if let current = original?.company_id, !store.companies.contains(where: { $0.id == current }) { Text("Existing company").tag(current) }
                    }
                    Picker("Deal", selection: $deal) {
                        Text("None").tag("")
                        ForEach(store.deals) { Text($0.name ?? "Unnamed deal").tag($0.id) }
                        if let current = original?.associated_deal_id, !store.deals.contains(where: { $0.id == current }) { Text("Existing deal").tag(current) }
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .disabled(submitting || store.writing)
            .navigationTitle(original == nil ? "New person" : "Edit contact")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(submitting || store.writing) }
                ToolbarItem(placement: .confirmationAction) { Button(submitting ? "Saving…" : "Save", action: save).disabled(submitting || !store.canWriteCRM || [first, last, email].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) }
            }
            .interactiveDismissDisabled(submitting || store.writing)
        }
    }
    private func save() {
        guard !submitting else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty {
            let parts = address.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, !address.contains(where: { $0.isWhitespace }) else { error = "Enter a valid email address."; return }
        }
        let url = linkedin.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty && PersonLinks.web(url) == nil { error = "Use a complete https:// URL for LinkedIn."; return }
        func nullable(_ value: String) -> Any {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? NSNull() : clean as Any
        }
        let fields: [String: Any] = ["first_name": nullable(first), "last_name": nullable(last), "email": nullable(email), "phone": nullable(phone), "linkedin_url": nullable(linkedin),
                                     "lead_status": nullable(status), "company_id": nullable(company), "associated_deal_id": nullable(deal), "is_active": active]
        submitting = true; error = nil
        Task {
            do {
                let saved = try await store.savePerson(original, workspace: workspace, fields: fields)
                onSaved(saved); dismiss()
                await store.refreshAttention()
            } catch { self.error = error.localizedDescription }
            submitting = false
        }
    }
}

struct NativeContactAction: View {
    @ObservedObject var store: NativeWorkspaceStore
    let person: NativePerson
    let followUp: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var kind = "contact"
    @State private var channel = "email"
    @State private var note = ""
    @State private var error: String?
    @State private var submitting = false
    var body: some View {
        NavigationStack {
            Form {
                Section(person.name) {
                    if followUp {
                        DatePicker("Follow-up date", selection: $date, displayedComponents: .date)
                        Text("Updates your current follow-up reminder and consolidates older reminders. It does not log contact.").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Picker("Activity", selection: $kind) {
                            Text("Actual contact").tag("contact"); Text("Unanswered attempt").tag("attempt"); Text("Internal note").tag("note")
                        }
                        Picker("Channel", selection: $channel) {
                            Text("Email").tag("email"); Text("Call / meeting").tag("phone"); Text("SMS / WhatsApp").tag("text"); Text("LinkedIn / social").tag("social"); Text("Website / form").tag("website")
                        }
                        DatePicker("When", selection: $date, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                        TextField("Note (optional)", text: $note, axis: .vertical).lineLimit(4...10)
                        Text("Unanswered attempts and internal notes do not reset last contact. Logging activity keeps your follow-up tasks open; complete them separately.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }.disabled(submitting || store.writing)
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }.navigationTitle(followUp ? "Schedule follow-up" : "Log activity")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(submitting || store.writing) }
                    ToolbarItem(placement: .confirmationAction) { Button(submitting ? "Saving…" : "Save", action: save).disabled(submitting || !store.canWriteCRM) }
                }
                .interactiveDismissDisabled(submitting || store.writing)
        }
    }
    private func save() {
        guard !submitting else { return }
        submitting = true; error = nil
        Task {
            do {
                if followUp { try await store.scheduleContactFollowUp(person, date: date) }
                else { try await store.logContactActivity(person, kind: kind, channel: channel, date: date, note: note) }
                dismiss(); await store.refreshAttention()
            } catch { self.error = error.localizedDescription }
            submitting = false
        }
    }
}
