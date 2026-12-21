import SwiftUI

struct NativeTaskScreens: View {
    @ObservedObject var store: NativeWorkspaceStore
    let today: Bool
    var openContact: (String) -> Void
    @State private var selectedTask: WorkspaceTask?
    @State private var creating = false
    @State private var search = ""
    @State private var status = "inbox"
    @State private var category = ""
    @State private var todaySection = "tasks"
    @Environment(\.scenePhase) private var scenePhase

    private var filtered: [WorkspaceTask] {
        store.tasks.filter { task in
            (today ? task.open && (task.dueDay.map { $0 <= WorkspaceDates.day() } ?? false) : task.status == status) &&
            (category.isEmpty || task.category_id == category) &&
            (search.isEmpty || task.title.localizedCaseInsensitiveContains(search) || (task.next_step?.localizedCaseInsensitiveContains(search) ?? false))
        }.sorted { a, b in
            if today {
                let aToday = a.dueDay == WorkspaceDates.day() ? 1 : 0
                let bToday = b.dueDay == WorkspaceDates.day() ? 1 : 0
                return (aToday, a.priority, a.due_at ?? "", a.id) < (bToday, b.priority, b.due_at ?? "", b.id)
            }
            if status == "done" { return (a.updated_at, a.id) > (b.updated_at, b.id) }
            return (a.priority, a.due_at ?? "9999", a.id) < (b.priority, b.due_at ?? "9999", b.id)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let workspace = store.activeWorkspace {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(workspace.name.uppercased()).font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(.indigo)
                            Text(today ? "What needs your attention?" : "One step at a time.").font(.title2.weight(.semibold))
                            Text(today ? "Today’s commitments and relationships worth following up." : "Capture a task. Keep the next step clear.").font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.vertical, 8)
                    }
                }
                if store.discovering || store.loading { Section { ProgressView("Loading workspace…") } }
                if let error = store.error {
                    Section { Text(error).foregroundStyle(.red)
                        Text("Displayed tasks may be out of date until refresh succeeds.").font(.caption).foregroundStyle(.secondary)
                        Button("Try again") { Task { await store.start() } } }
                }
                if !store.discovering && store.workspaces.isEmpty && store.error == nil {
                    ContentUnavailableView("No workspace yet", systemImage: "square.grid.2x2", description: Text("Create or join a workspace at wrxs.cc, then refresh here."))
                } else if store.membership?.shoppingOnly == true {
                    ContentUnavailableView("Shopping-only access", systemImage: "cart", description: Text("This workspace gives your account access to shopping lists. Tasks and CRM are unavailable."))
                } else if store.activeID != nil {
                    Section {
                        if today {
                            Picker("Attention", selection: $todaySection) {
                                Text("Tasks").tag("tasks")
                                Text("Relationships").tag("leads")
                            }.pickerStyle(.segmented)
                        } else {
                            Picker("Status", selection: $status) {
                                ForEach(WorkspaceTask.statuses, id: \.self) { Text(WorkspaceTask.label($0)).tag($0) }
                            }
                            Picker("Category", selection: $category) {
                                Text("All categories").tag("")
                                ForEach(store.categories) { Text($0.name).tag($0.id) }
                            }
                        }
                    }
                    if today && todaySection == "leads" { relationships }
                    else if !store.loading {
                        if today {
                            taskSection("Overdue", tasks: filtered.filter { ($0.dueDay ?? "9999") < WorkspaceDates.day() })
                            taskSection("Due today", tasks: filtered.filter { $0.dueDay == WorkspaceDates.day() })
                        } else { taskSection(status == "done" ? "Completed · newest first" : WorkspaceTask.label(status), tasks: filtered) }
                        if filtered.isEmpty && store.error == nil {
                            ContentUnavailableView(today ? "Nothing due today" : "No matching tasks", systemImage: "checkmark.circle", description: Text(today ? "Undated and upcoming tasks are in Tasks." : "Change your filters or add a task."))
                        }
                    }
                }
                if store.activeID != nil { Section { Text("Task changes need an internet connection.").font(.caption).foregroundStyle(.secondary) } }
            }
            .navigationTitle(today ? "Today" : "Tasks")
            .searchable(text: $search, prompt: "Search tasks")
            .refreshable { if !store.writing { await store.start() } }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { creating = true } label: { Label("Add task", systemImage: "plus") }.disabled(!store.canCreate)
                }
            }
            .sheet(item: $selectedTask) { task in NativeTaskEditor(store: store, original: task) }
            .sheet(isPresented: $creating) { NativeTaskEditor(store: store, original: nil) }
            .onChange(of: store.activeID) { _, _ in selectedTask = nil; creating = false; category = "" }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, !store.writing, !store.loading, !store.discovering { Task { await store.start() } }
            }
        }
    }

    @ViewBuilder private func taskSection(_ title: String, tasks: [WorkspaceTask]) -> some View {
        if !tasks.isEmpty {
            Section(title) {
                ForEach(tasks) { task in
                    HStack(alignment: .top, spacing: 12) {
                        Button {
                            Task {
                                do { try await store.save(task, fields: ["status": task.open ? "done" : "inbox"]) }
                                catch { store.error = error.localizedDescription }
                            }
                        } label: { Image(systemName: task.open ? "circle" : "checkmark.circle.fill").font(.title3).padding(.vertical, 3) }
                        .buttonStyle(.borderless).disabled(!store.canEdit(task) || store.writing || store.loading)
                        .accessibilityLabel(task.open ? "Complete \(task.title)" : "Reopen \(task.title)")
                        Button { selectedTask = task } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(task.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                                HStack {
                                    Text(task.priority).foregroundStyle(task.priority == "P0" ? Color.red : Color.secondary)
                                    if let due = task.dueDay { Text(due) }
                                    if task.status == "waiting" { Text(task.waiting_for.map { "Waiting for \($0)" } ?? "Waiting") }
                                }.font(.caption).foregroundStyle(.secondary)
                                if let step = task.next_step, !step.isEmpty { Text(step).font(.subheadline).foregroundStyle(.secondary) }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }.padding(.vertical, 4)
                }
            }
        }
    }

    @ViewBuilder private var relationships: some View {
        if store.loadingLeads { Section { ProgressView("Checking relationships…") } }
        else if let error = store.leadError {
            Section { Text(error).foregroundStyle(.red); Button("Retry") { Task { await store.refresh() } } }
        } else {
            ForEach(["follow_up", "reconnect", "never", "missing_date", "classify"], id: \.self) { reason in
                let leads = store.attention.filter { $0.reason == reason }
                if !leads.isEmpty {
                    Section(leadTitle(reason)) {
                        ForEach(leads) { lead in
                            Button { openContact(lead.id) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(lead.name).font(.headline).foregroundStyle(.primary)
                                    if let company = lead.company { Text(company).font(.subheadline).foregroundStyle(.secondary) }
                                    Text(lead.explanation).font(.subheadline).foregroundStyle(reason == "follow_up" ? Color.orange : Color.secondary)
                                    Text(lead.status).font(.caption).foregroundStyle(.secondary)
                                    Text(lead.lastContact.map { "Last contact: \($0)" } ?? "No confirmed contact history").font(.caption).foregroundStyle(.secondary)
                                    Text("Open contact →").font(.caption).foregroundStyle(.indigo)
                                }.padding(.vertical, 4)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if store.attention.isEmpty { ContentUnavailableView("No relationship reminders", systemImage: "person.2") }
        }
    }
    private func leadTitle(_ reason: String) -> String {
        switch reason {
        case "follow_up": "Follow-ups due"
        case "reconnect": "Time to reconnect"
        case "never": "Never contacted"
        case "missing_date": "Needs a follow-up date"
        default: "Needs a status rule"
        }
    }
}

struct NativeTaskEditor: View {
    @ObservedObject var store: NativeWorkspaceStore
    let original: WorkspaceTask?
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var description: String
    @State private var status: String
    @State private var priority: String
    @State private var nextStep: String
    @State private var waitingFor: String
    @State private var energy: String
    @State private var estimate: String
    @State private var category: String
    @State private var hasDue: Bool
    @State private var due: Date
    @State private var error: String?
    @State private var confirmDelete = false
    private var editable: Bool { original.map { store.canEdit($0) } ?? (store.membership?.canCreate == true) }
    init(store: NativeWorkspaceStore, original: WorkspaceTask?) {
        self.store = store; self.original = original
        _title = State(initialValue: original?.title ?? "")
        _description = State(initialValue: original?.description ?? "")
        _status = State(initialValue: original?.status ?? "inbox")
        _priority = State(initialValue: original?.priority ?? "P2")
        _nextStep = State(initialValue: original?.next_step ?? "")
        _waitingFor = State(initialValue: original?.waiting_for ?? "")
        _energy = State(initialValue: original?.energy_level ?? "")
        _estimate = State(initialValue: original?.time_estimate_min.map { String($0) } ?? "")
        _category = State(initialValue: original?.category_id ?? "")
        _hasDue = State(initialValue: original?.due_at != nil)
        _due = State(initialValue: original?.dueDay.flatMap { WorkspaceDates.date($0) } ?? Date())
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Task") {
                    TextField("Title", text: $title, axis: .vertical)
                    TextField("Description", text: $description, axis: .vertical).lineLimit(3...8)
                    Picker("Status", selection: $status) { ForEach(WorkspaceTask.statuses, id: \.self) { Text(WorkspaceTask.label($0)).tag($0) } }
                    Picker("Priority", selection: $priority) {
                        if store.canSetP0 || original?.priority == "P0" { Text("P0 · Urgent").tag("P0") }
                        Text("P1 · High").tag("P1"); Text("P2 · Normal").tag("P2")
                    }
                    Picker("Category", selection: $category) {
                        Text("None").tag("")
                        ForEach(store.categories) { Text($0.name).tag($0.id) }
                    }
                }.disabled(!editable || store.writing)
                Section("Next step") {
                    TextField("What happens next?", text: $nextStep, axis: .vertical)
                    Toggle("Due date", isOn: $hasDue)
                    if hasDue { DatePicker("Due", selection: $due, displayedComponents: .date) }
                    if status == "waiting" { TextField("Waiting for", text: $waitingFor) }
                    TextField("Time estimate in minutes", text: $estimate).keyboardType(.numberPad)
                    Picker("Energy", selection: $energy) {
                        Text("Not set").tag(""); Text("Low").tag("low"); Text("Medium").tag("medium"); Text("High").tag("high")
                    }
                }.disabled(!editable || store.writing)
                if let error { Section { Text(error).foregroundStyle(.red) } }
                if !editable { Section { Text("Your workspace permissions allow viewing this task.").font(.subheadline).foregroundStyle(.secondary) } }
                if original != nil && editable {
                    Section { Button("Delete task", role: .destructive) { confirmDelete = true }.disabled(store.writing) }
                }
            }.navigationTitle(original == nil ? "New task" : "Task")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(store.writing) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(store.writing ? "Saving…" : "Save") { save() }.disabled(!editable || store.writing || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .interactiveDismissDisabled(store.writing)
                .confirmationDialog("Delete this task?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete task", role: .destructive) {
                        guard let original else { return }
                        Task { do { try await store.delete(original); dismiss() } catch { self.error = error.localizedDescription } }
                    }
                }
        }
    }
    private func save() {
        let minutes = estimate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !minutes.isEmpty && (Int(minutes) == nil || Int(minutes)! <= 0) { error = "Enter a positive number of minutes."; return }
        func nullable(_ text: String) -> Any {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? NSNull() : clean as Any
        }
        let storedDue: Any
        if !hasDue { storedDue = NSNull() }
        else if original?.dueDay == WorkspaceDates.day(due), let unchanged = original?.due_at { storedDue = unchanged }
        else { storedDue = WorkspaceDates.day(due) + "T00:00:00.000Z" }
        let fields: [String: Any] = ["title": title.trimmingCharacters(in: .whitespacesAndNewlines), "description": nullable(description), "status": status, "priority": priority,
                                     "next_step": nullable(nextStep), "waiting_for": nullable(waitingFor), "energy_level": nullable(energy),
                                     "time_estimate_min": Int(minutes).map { $0 as Any } ?? NSNull(), "category_id": nullable(category), "due_at": storedDue]
        error = nil
        Task { do { try await store.save(original, fields: fields); dismiss() } catch { self.error = error.localizedDescription } }
    }
}
