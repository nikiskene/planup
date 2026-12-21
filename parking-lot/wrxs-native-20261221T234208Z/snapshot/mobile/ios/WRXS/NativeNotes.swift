import SwiftUI
import Combine

struct NativeNote: Decodable, Identifiable {
    let id: String
    let workspace_id: String
    let headline: String?
    let body: String
    let category_id: String?
    let created_at: String
    let updated_at: String
    var title: String { headline?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? headline! : "Untitled note" }
}

@MainActor
final class NativeNotesStore: ObservableObject {
    @Published private(set) var notes: [NativeNote] = []
    @Published private(set) var categories: [NativeCategory] = []
    @Published private(set) var loading = false
    @Published private(set) var writing = false
    @Published var error: String?
    private let account: AccountSession
    private let workspace: NativeWorkspaceStore
    let workspaceID: String
    private var generation = UUID()
    init(account: AccountSession, workspace: NativeWorkspaceStore, workspaceID: String) {
        self.account = account; self.workspace = workspace; self.workspaceID = workspaceID
    }
    var canWrite: Bool { workspace.activeID == workspaceID && workspace.membership?.writable == true && !workspace.discovering && !loading && !writing }
    func load() async {
        guard !writing, workspace.activeID == workspaceID else { return }
        let version = UUID(); generation = version
        loading = true; error = nil
        defer { if generation == version { loading = false } }
        do {
            let query = [URLQueryItem(name: "workspace_id", value: "eq.\(workspaceID)")]
            let loaded: [NativeNote] = try await workspace.rows("notes", query: query)
            let groups: [NativeCategory] = try await workspace.rows("categories", query: query)
            guard generation == version, workspace.activeID == workspaceID else { return }
            notes = loaded.sorted { ($0.created_at, $0.id) > ($1.created_at, $1.id) }
            categories = groups.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch { if generation == version { self.error = error.localizedDescription } }
    }
    func save(_ original: NativeNote?, headline: String, body: String, categoryID: String) async throws {
        guard canWrite, original == nil || original?.workspace_id == workspaceID else { throw WorkspaceFailure(message: "This workspace is unavailable or you don’t have permission to change notes.") }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WorkspaceFailure(message: "Write something in the note before saving.") }
        guard categoryID.isEmpty || categories.contains(where: { $0.id == categoryID }) || original?.category_id == categoryID else { throw WorkspaceFailure(message: "Choose a category in this workspace.") }
        writing = true; defer { writing = false }
        let title = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = ["headline": title.isEmpty ? NSNull() : title as Any, "body": body, "category_id": categoryID.isEmpty ? NSNull() : categoryID as Any]
        if original == nil {
            payload["id"] = UUID().uuidString.lowercased()
            payload["workspace_id"] = workspaceID; payload["created_by"] = account.userID
        } else { payload["updated_at"] = ISO8601DateFormatter().string(from: Date()) }
        let data = try await account.workspaceRequest("notes", query: original.map(filters) ?? [], method: original == nil ? "POST" : "PATCH", body: JSONSerialization.data(withJSONObject: payload))
        let saved = try JSONDecoder().decode([NativeNote].self, from: data)
        guard let note = saved.first else { throw WorkspaceFailure(message: "This note changed or your permissions were updated. Keep your text and refresh before trying again.") }
        notes.removeAll { $0.id == note.id }; notes.append(note)
        notes.sort { ($0.created_at, $0.id) > ($1.created_at, $1.id) }
    }
    func delete(_ note: NativeNote) async throws {
        guard canWrite, note.workspace_id == workspaceID else { throw WorkspaceFailure(message: "You don’t have permission to delete this note.") }
        writing = true; defer { writing = false }
        let data = try await account.workspaceRequest("notes", query: filters(note), method: "DELETE")
        let removed = try JSONDecoder().decode([NativeNote].self, from: data)
        guard !removed.isEmpty else { throw WorkspaceFailure(message: "This note changed or your permissions were updated. Refresh before deleting it.") }
        notes.removeAll { $0.id == note.id }
    }
    private func filters(_ note: NativeNote) -> [URLQueryItem] {
        [URLQueryItem(name: "workspace_id", value: "eq.\(workspaceID)"), URLQueryItem(name: "id", value: "eq.\(note.id)"), URLQueryItem(name: "updated_at", value: "eq.\(note.updated_at)")]
    }
}

private struct NativeNoteEditorRoute: Identifiable {
    let id = UUID()
    let note: NativeNote?
}

struct NativeNotesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: NativeNotesStore
    @State private var search = ""
    @State private var category = ""
    @State private var editor: NativeNoteEditorRoute?
    @State private var deleting: NativeNote?
    init(account: AccountSession, workspace: NativeWorkspaceStore, workspaceID: String) {
        _store = StateObject(wrappedValue: NativeNotesStore(account: account, workspace: workspace, workspaceID: workspaceID))
    }
    private var filtered: [NativeNote] {
        store.notes.filter { note in
            (category.isEmpty || note.category_id == category) && (search.isEmpty || "\(note.headline ?? "") \(note.body)".localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Category", selection: $category) {
                        Text("All categories").tag("")
                        ForEach(store.categories) { Text($0.name).tag($0.id) }
                    }
                }
                if let error = store.error {
                    Section {
                        Text(error).foregroundStyle(.red)
                        Button("Refresh notes") { Task { await store.load() } }.disabled(store.writing)
                    }
                }
                if store.loading { ProgressView("Loading notes…") }
                if filtered.isEmpty && !store.loading && store.error == nil {
                    ContentUnavailableView(search.isEmpty && category.isEmpty ? "No notes yet" : "No matching notes", systemImage: "note.text", description: Text("Capture an idea or keep something for later."))
                }
                ForEach(filtered) { note in
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(note.title).font(.headline)
                            Text(note.body).textSelection(.enabled)
                            if let group = store.categories.first(where: { $0.id == note.category_id }) {
                                Label(group.name, systemImage: "folder").font(.caption).foregroundStyle(.secondary)
                            }
                            if let date = WorkspaceDates.instant(note.created_at) {
                                Text(date, style: .date).font(.caption).foregroundStyle(.secondary)
                            }
                            HStack {
                                Button("Edit") { editor = NativeNoteEditorRoute(note: note) }.disabled(!store.canWrite)
                                Spacer()
                                ShareLink(item: [note.headline, note.body].compactMap { $0 }.joined(separator: "\n\n")) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share note")
                                Button(role: .destructive) { deleting = note } label: { Image(systemName: "trash") }.disabled(!store.canWrite).accessibilityLabel("Delete note")
                            }.buttonStyle(.borderless)
                        }.padding(.vertical, 4)
                    }
                }
                Section { Text("Notes need an internet connection to load and save.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Notes")
            .searchable(text: $search, prompt: "Search notes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(store.writing) }
                ToolbarItem(placement: .primaryAction) {
                    Button { editor = NativeNoteEditorRoute(note: nil) } label: { Image(systemName: "plus") }.accessibilityLabel("New note").disabled(!store.canWrite)
                }
            }
            .refreshable { await store.load() }
            .task { await store.load() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && editor == nil { Task { await store.load() } }
            }
            .sheet(item: $editor) { route in NativeNoteEditor(store: store, original: route.note) }
            .confirmationDialog("Delete this note?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Delete note", role: .destructive) {
                    guard let note = deleting else { return }
                    deleting = nil
                    Task { do { try await store.delete(note) } catch { store.error = error.localizedDescription } }
                }
            } message: { Text("This removes the note from your workspace.") }
        }.interactiveDismissDisabled(store.writing || editor != nil)
    }
}

private struct NativeNoteEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: NativeNotesStore
    let original: NativeNote?
    @State private var headline: String
    @State private var text: String
    @State private var category: String
    @State private var error: String?
    @State private var discard = false
    init(store: NativeNotesStore, original: NativeNote?) {
        self.store = store; self.original = original
        _headline = State(initialValue: original?.headline ?? "")
        _text = State(initialValue: original?.body ?? "")
        _category = State(initialValue: original?.category_id ?? "")
    }
    private var changed: Bool { headline != (original?.headline ?? "") || text != (original?.body ?? "") || category != (original?.category_id ?? "") }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Headline (optional)", text: $headline)
                    TextEditor(text: $text).frame(minHeight: 220).accessibilityLabel("Note body")
                }
                Section {
                    Picker("Category", selection: $category) {
                        Text("None").tag("")
                        ForEach(store.categories) { Text($0.name).tag($0.id) }
                        if !category.isEmpty && !store.categories.contains(where: { $0.id == category }) {
                            Text("Existing category").tag(category)
                        }
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red); ShareLink("Keep a copy", item: text) } }
            }
            .disabled(store.writing)
            .navigationTitle(original == nil ? "New note" : "Edit note")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { discard = true } else { dismiss() } }.disabled(store.writing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            do { try await store.save(original, headline: headline, body: text, categoryID: category); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }.disabled(!store.canWrite || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
            }
            .interactiveDismissDisabled(changed || store.writing)
        }
    }
}
