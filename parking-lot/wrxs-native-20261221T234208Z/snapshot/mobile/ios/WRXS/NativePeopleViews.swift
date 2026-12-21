import SwiftUI

struct NativePeopleView: View {
    @ObservedObject var store: NativeWorkspaceStore
    var openContact: (String) -> Void
    @State private var search = ""
    @State private var status = "all"
    @State private var activity = "active"
    @State private var company = ""
    @State private var creating = false
    @Environment(\.scenePhase) private var scenePhase
    private var contacts: [NativePerson] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.people.filter { person in
            (activity == "all" || person.is_active == (activity == "active")) &&
            (status == "all" || (status == "unassigned" ? person.lead_status == nil : person.lead_status == status)) &&
            (company.isEmpty || person.company_id == company) &&
            (term.isEmpty || [person.name, person.email, person.phone, store.companies.first { $0.id == person.company_id }?.name].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(term))
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text((store.activeWorkspace?.name ?? "Workspace").uppercased()).font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(.indigo)
                        Text("Remember the relationship.").font(.title2.weight(.semibold))
                        Text("Your people, their history and the next step.").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 8)
                }
                if let error = store.error, store.activeID == nil {
                    Section { Text(error).foregroundStyle(.red); Button("Retry workspaces") { Task { await store.start() } } }
                }
                if store.discovering || store.loadingPeople { Section { ProgressView("Loading people…") } }
                if let error = store.peopleError {
                    Section { Text(error).foregroundStyle(.red); Text("Displayed contacts may be out of date.").font(.caption).foregroundStyle(.secondary); Button("Retry") { Task { await store.loadPeople() } } }
                }
                if store.membership?.shoppingOnly == true {
                    ContentUnavailableView("Shopping-only access", systemImage: "cart", description: Text("People and CRM are unavailable in this workspace."))
                } else if store.activeID == nil {
                    ContentUnavailableView("Choose a workspace", systemImage: "square.grid.2x2")
                } else {
                    Section {
                        Picker("People", selection: $activity) { Text("Active").tag("active"); Text("Passive").tag("passive"); Text("All").tag("all") }.pickerStyle(.segmented)
                        Picker("Relationship status", selection: $status) {
                            Text("All statuses").tag("all"); Text("No status").tag("unassigned")
                            ForEach(store.peopleStatuses, id: \.key) { Text($0.name).tag($0.key) }
                        }
                        Picker("Company", selection: $company) {
                            Text("All companies").tag("")
                            ForEach(store.companies) { Text($0.name).tag($0.id) }
                        }
                    }
                    Section("People · \(contacts.count)") {
                        ForEach(contacts) { person in
                            Button { openContact(person.id) } label: {
                                HStack(spacing: 14) {
                                    Text(String(person.name.prefix(1)).uppercased()).font(.headline).frame(width: 42, height: 42).background(.indigo.opacity(0.08), in: Circle()).foregroundStyle(.indigo)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(person.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                                        if let name = store.companies.first(where: { $0.id == person.company_id })?.name { Text(name).font(.subheadline).foregroundStyle(.secondary) }
                                        if let email = person.email { Text(email).font(.caption).foregroundStyle(.secondary) }
                                        Text(store.peopleStatuses.first { $0.key == person.lead_status }?.name ?? person.lead_status ?? "No status").font(.caption).foregroundStyle(.indigo)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }.padding(.vertical, 5).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if contacts.isEmpty && !store.loadingPeople && store.peopleError == nil {
                            ContentUnavailableView("No matching people", systemImage: "person.2", description: Text("Change the filters or add a contact."))
                        }
                    }
                }
            }.navigationTitle("People").searchable(text: $search, prompt: "Name, email, phone or company")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { creating = true } label: { Label("Add person", systemImage: "plus") }.disabled(!store.canWriteCRM) } }
                .refreshable { await store.loadPeople() }
                .task(id: store.activeID) { status = "all"; company = ""; creating = false; await store.loadPeople() }
                .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await store.loadPeople() } } }
                .sheet(isPresented: $creating) {
                    if let workspace = store.activeID { NativePersonEditor(store: store, original: nil, workspace: workspace) { _ in creating = false } }
                }
        }
    }
}

struct NativeContactDetail: View {
    @ObservedObject var store: NativeWorkspaceStore
    let route: NativeContactRoute
    @Environment(\.dismiss) private var dismiss
    @State private var loading = false
    @State private var contactError: String?
    @State private var activities: [NativeContactActivity] = []
    @State private var activityError: String?
    @State private var tagIDs: Set<String> = []
    @State private var tagError: String?
    @State private var tagsReady = false
    @State private var editing = false
    @State private var logging = false
    @State private var following = false
    @State private var deleting = false
    @State private var selectedTask: WorkspaceTask?
    private var person: NativePerson? { store.people.first { $0.id == route.id && $0.workspace_id == route.workspace } }
    private var followUps: [WorkspaceTask] { store.tasks.filter { $0.crm_contact_id == route.id && $0.open }.sorted { ($0.due_at ?? "9999", $0.id) < ($1.due_at ?? "9999", $1.id) } }

    var body: some View {
        NavigationStack {
            List {
                if loading { Section { ProgressView("Loading contact…") } }
                if let contactError { Section { Text(contactError).foregroundStyle(.red); Button("Retry") { Task { await reload() } } } }
                if let person {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(person.name).font(.largeTitle.weight(.semibold))
                            if let company = store.companies.first(where: { $0.id == person.company_id }) { Text(company.name).foregroundStyle(.secondary) }
                            HStack { Text(store.peopleStatuses.first { $0.key == person.lead_status }?.name ?? person.lead_status ?? "No status"); Text("·"); Text(person.is_active ? "Active" : "Passive") }.font(.subheadline).foregroundStyle(.indigo)
                        }.padding(.vertical, 8)
                        if let url = PersonLinks.email(person.email) { Link(destination: url) { Label(person.email ?? "Email", systemImage: "envelope") } }
                        if let url = PersonLinks.phone(person.phone) { Link(destination: url) { Label(person.phone ?? "Call", systemImage: "phone") } }
                        if let url = PersonLinks.phone(person.phone, sms: true) { Link(destination: url) { Label("Message", systemImage: "message") } }
                        if let url = PersonLinks.web(person.linkedin_url) { Link(destination: url) { Label("LinkedIn", systemImage: "arrow.up.right.square") } }
                        if let deal = store.deals.first(where: { $0.id == person.associated_deal_id }) { LabeledContent("Deal", value: deal.name ?? "Unnamed deal") }
                    }
                    Section("Tags") {
                        if let tagError { Text(tagError).foregroundStyle(.red) }
                        if !tagsReady && tagError == nil { ProgressView("Loading tags…") }
                        ForEach(store.peopleTags.filter { tagIDs.contains($0.id) }) { tag in
                            HStack { Text(tag.name); Spacer(); Button(role: .destructive) { changeTag(person, tag.id, adding: false) } label: { Image(systemName: "minus.circle") }.disabled(!store.canWriteCRM || !tagsReady) }
                        }
                        if tagsReady && tagIDs.isEmpty { Text("No tags").foregroundStyle(.secondary) }
                        if tagsReady && store.canWriteCRM {
                            Menu("Add tag", systemImage: "tag") {
                                ForEach(store.peopleTags.filter { !tagIDs.contains($0.id) }) { tag in Button(tag.name) { changeTag(person, tag.id, adding: true) } }
                            }.disabled(store.peopleTags.allSatisfy { tagIDs.contains($0.id) })
                        }
                    }
                    Section("Next steps") {
                        ForEach(followUps) { task in
                            Button { selectedTask = task } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(task.title).foregroundStyle(.primary)
                                    Text(task.dueDay ?? "No due date").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if followUps.isEmpty { Text("No open linked tasks").foregroundStyle(.secondary) }
                        Button("Schedule follow-up", systemImage: "calendar.badge.plus") { following = true }.disabled(!store.canWriteCRM)
                    }
                    Section("History") {
                        Button("Log activity", systemImage: "plus.bubble") { logging = true }.disabled(!store.canWriteCRM)
                        if let activityError { Text(activityError).foregroundStyle(.red) }
                        ForEach(activities) { activity in
                            DisclosureGroup {
                                if let note = activity.note ?? activity.notes, !note.isEmpty { Text(note).font(.subheadline).textSelection(.enabled) }
                                if let action = activity.next_action, action != "none" { Text("Next action: \(action)").font(.caption).foregroundStyle(.secondary) }
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(activity.title ?? activity.activity_kind.map { $0 == "attempt" ? "Unanswered attempt" : $0 == "note" ? "Internal note" : "Contact" } ?? "Recorded activity").font(.subheadline.weight(.medium))
                                    Text("\(String(activity.date.prefix(10))) · \(activity.channel ?? "Other")").font(.caption).foregroundStyle(.secondary)
                                    if let note = activity.note ?? activity.notes { Text(note).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                                }.padding(.vertical, 4)
                            }
                        }
                        if activities.isEmpty && !loading && activityError == nil { Text("No recorded history").foregroundStyle(.secondary) }
                    }
                    if store.canWriteCRM { Section { Button("Delete contact", role: .destructive) { deleting = true } } }
                } else if !loading && contactError == nil { ContentUnavailableView("Contact unavailable", systemImage: "person.crop.circle.badge.questionmark") }
            }
            .navigationTitle("Contact").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(store.writing) }
                ToolbarItem(placement: .confirmationAction) { Button("Edit") { editing = true }.disabled(person == nil || !store.canWriteCRM) }
            }
            .task { await reload() }
            .refreshable { await reload() }
            .onChange(of: store.activeID) { _, id in if id != route.workspace { dismiss() } }
            .interactiveDismissDisabled(store.writing)
            .sheet(isPresented: $editing, onDismiss: { Task { await reload() } }) {
                if let person { NativePersonEditor(store: store, original: person, workspace: route.workspace) { _ in editing = false } }
            }
            .sheet(isPresented: $logging, onDismiss: { Task { await reload() } }) {
                if let person { NativeContactAction(store: store, person: person, followUp: false) }
            }
            .sheet(isPresented: $following, onDismiss: { Task { await reload() } }) {
                if let person { NativeContactAction(store: store, person: person, followUp: true) }
            }
            .sheet(item: $selectedTask) { NativeTaskEditor(store: store, original: $0) }
            .confirmationDialog("Delete this contact and its linked CRM history?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete contact", role: .destructive) {
                    guard let person else { return }
                    Task { do { try await store.deletePerson(person); dismiss(); await store.refreshAttention() } catch { contactError = error.localizedDescription } }
                }
            }
        }
    }

    private func reload() async {
        guard store.activeID == route.workspace, !store.writing else { return }
        loading = true; contactError = nil
        do {
            try await store.loadPerson(id: route.id, workspace: route.workspace)
            guard let person, store.activeID == route.workspace else { loading = false; return }
            activityError = nil
            do {
                let loaded = try await store.contactActivities(person)
                guard store.activeID == route.workspace else { return }
                activities = loaded
            } catch { activityError = error.localizedDescription }
            tagsReady = false; tagError = nil
            do {
                let loaded = try await store.contactTags(person)
                guard store.activeID == route.workspace else { return }
                tagIDs = loaded; tagsReady = true
            } catch { tagError = error.localizedDescription }
        } catch { contactError = error.localizedDescription }
        loading = false
    }
    private func changeTag(_ person: NativePerson, _ tag: String, adding: Bool) {
        tagError = nil
        Task {
            do { try await store.changeContactTag(person, tag: tag, adding: adding); if adding { tagIDs.insert(tag) } else { tagIDs.remove(tag) } }
            catch { tagError = error.localizedDescription }
        }
    }
}
