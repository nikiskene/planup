import SwiftUI

private struct ShoppingNameRoute: Identifiable {
    let id = UUID()
    let list: NativeShoppingList?
}

struct NativeShoppingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: NativeShoppingStore
    @State private var archived = false
    @State private var search = ""
    @State private var editor: ShoppingNameRoute?
    @State private var hasItemDraft = false
    @State private var discardDraft = false
    init(account: AccountSession, workspace: NativeWorkspaceStore, workspaceID: String) {
        _store = StateObject(wrappedValue: NativeShoppingStore(account: account, workspace: workspace, workspaceID: workspaceID))
    }
    private var visible: [NativeShoppingList] {
        store.lists.filter { list in
            (list.archived_at != nil) == archived && (search.isEmpty || list.title.localizedCaseInsensitiveContains(search) || store.entries(list.id).contains { $0.name.localizedCaseInsensitiveContains(search) })
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Lists", selection: $archived) {
                        Text("Active").tag(false)
                        Text("Archived").tag(true)
                    }.pickerStyle(.segmented)
                }
                ShoppingStatus(store: store)
                if visible.isEmpty && !store.loading && store.error == nil {
                    ContentUnavailableView(search.isEmpty ? (archived ? "No archived lists" : "No shopping lists yet") : "No matching lists", systemImage: "cart", description: Text(archived ? "Lists you archive remain available here." : "Keep the things you need in one place."))
                }
                ForEach(visible) { list in
                    NavigationLink {
                        NativeShoppingDetail(store: store, listID: list.id, hasDraft: $hasItemDraft)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(list.title).font(.headline)
                            let entries = store.entries(list.id)
                            let remaining = entries.filter { !$0.is_checked }.count
                            Text("\(remaining) to buy · \(entries.count - remaining) bought").font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                    .contextMenu {
                        if store.canManage {
                            Button("Rename", systemImage: "pencil") { editor = ShoppingNameRoute(list: list) }
                            Button(archived ? "Restore list" : "Archive list", systemImage: archived ? "arrow.uturn.backward" : "archivebox") {
                                Task { do { try await store.setArchived(list, archived: !archived) } catch { store.error = error.localizedDescription } }
                            }
                        }
                    }
                }
                Section { Text("Shopping lists need an internet connection to load and save.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Shopping")
            .searchable(text: $search, prompt: "Search lists and items")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { if hasItemDraft { discardDraft = true } else { dismiss() } }.disabled(store.writing) }
                ToolbarItem(placement: .primaryAction) {
                    Button { editor = ShoppingNameRoute(list: nil) } label: { Image(systemName: "plus") }.accessibilityLabel("New shopping list").disabled(!store.canManage)
                }
            }
            .sheet(item: $editor) { route in
                ShoppingNameEditor(title: route.list == nil ? "New shopping list" : "Rename list", initial: route.list?.title ?? "", placeholder: "List name") { value, draftID in
                    try await store.saveList(route.list, title: value, draftID: draftID)
                }
            }
            .confirmationDialog("Discard your unsaved item?", isPresented: $discardDraft, titleVisibility: .visible) {
                Button("Discard item", role: .destructive) { dismiss() }
            }
            .task { await store.load() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await store.load() } } }
            .refreshable { await store.load() }
        }.interactiveDismissDisabled(store.writing || editor != nil || hasItemDraft)
    }
}

private struct ShoppingStatus: View {
    @ObservedObject var store: NativeShoppingStore
    var body: some View {
        if store.loading { ProgressView("Loading shopping lists…") }
        if let error = store.error {
            Section {
                Text(error).foregroundStyle(.red)
                Button("Refresh shopping lists") { Task { await store.load() } }.disabled(store.writing)
            }
        }
    }
}

private struct NativeShoppingDetail: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: NativeShoppingStore
    let listID: String
    @Binding var hasDraft: Bool
    @State private var discardBack = false
    @State private var draft = ""
    @State private var draftID = UUID().uuidString.lowercased()
    @State private var suggestions: [String] = []
    @State private var suggestionError: String?
    @State private var editingItem: NativeShoppingItem?
    @State private var deleting: NativeShoppingItem?
    @State private var renameList = false
    private var list: NativeShoppingList? { store.currentList(listID) }
    private var isArchived: Bool { list?.archived_at != nil }
    private var entries: [NativeShoppingItem] { store.entries(listID) }
    private var shareText: String {
        ([list?.title ?? "Shopping list"] + entries.map { "\($0.is_checked ? "✓" : "☐") \($0.name)" }).joined(separator: "\n")
    }
    var body: some View {
        List {
            ShoppingStatus(store: store)
            if list == nil && !store.loading {
                ContentUnavailableView("List unavailable", systemImage: "cart", description: Text("It may have been removed or your access changed."))
            } else {
                if isArchived {
                    Section {
                        Label("Archived list", systemImage: "archivebox").foregroundStyle(.secondary)
                        if store.canManage {
                            Button("Restore list") { archive(false) }
                        }
                    }
                }
                Section("To buy") {
                    let pending = entries.filter { !$0.is_checked }
                    if pending.isEmpty { Text("Nothing left to buy").foregroundStyle(.secondary) }
                    ForEach(pending) { item in itemRow(item) }
                }
                if !isArchived && (store.mayAdd || !draft.isEmpty) {
                    Section("Add an item") {
                        HStack {
                            TextField("Item name", text: $draft).submitLabel(.done).onSubmit { add() }.disabled(store.writing)
                            Button { add() } label: { Image(systemName: "plus.circle.fill") }.accessibilityLabel("Add item")
                                .disabled(!store.canAdd || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        ForEach(suggestions, id: \.self) { name in
                            Button(name) { draft = name; suggestions = [] }.disabled(store.writing)
                        }
                        if let suggestionError { Text(suggestionError).font(.caption).foregroundStyle(.secondary) }
                    }
                } else if !isArchived && store.loaded && !store.loading && !store.writing && !store.canAdd && !store.canCheck && !store.canManage {
                    Section { Text("You can view this list. Ask your workspace administrator to enable shopping changes.").font(.footnote).foregroundStyle(.secondary) }
                }
                let bought = entries.filter(\.is_checked)
                if !bought.isEmpty {
                    Section("Bought") { ForEach(bought) { item in itemRow(item) } }
                }
            }
        }
        .navigationTitle(list?.title ?? "Shopping list")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { if draft.isEmpty { dismiss() } else { discardBack = true } } label: { Label("Shopping", systemImage: "chevron.left") }.disabled(store.writing)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ShareLink(item: shareText) { Label("Share list", systemImage: "square.and.arrow.up") }
                    if store.canManage, list != nil {
                        Button("Rename list", systemImage: "pencil") { renameList = true }
                        Button(isArchived ? "Restore list" : "Archive list", systemImage: isArchived ? "arrow.uturn.backward" : "archivebox") { archive(!isArchived) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Shopping list actions").disabled(store.writing)
            }
        }
        .refreshable { await store.load() }
        .onAppear { hasDraft = !draft.isEmpty }
        .onChange(of: draft) { _, value in hasDraft = !value.isEmpty }
        .onDisappear { hasDraft = false }
        .confirmationDialog("Discard your unsaved item?", isPresented: $discardBack, titleVisibility: .visible) {
            Button("Discard item", role: .destructive) { dismiss() }
        }
        .task(id: draft) {
            suggestions = []; suggestionError = nil
            let prefix = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard prefix.count >= 3, store.canAdd, !isArchived else { return }
            do {
                try await Task.sleep(for: .milliseconds(300))
                let values = try await store.suggestions(prefix)
                try Task.checkCancellation()
                guard draft.trimmingCharacters(in: .whitespacesAndNewlines) == prefix else { return }
                suggestions = values
            } catch is CancellationError {} catch {
                guard !Task.isCancelled else { return }
                suggestionError = "Suggestions are unavailable. You can still add this item."
            }
        }
        .sheet(item: $editingItem) { item in
            ShoppingNameEditor(title: "Edit item", initial: item.name, placeholder: "Item name") { value, _ in
                try await store.renameItem(item, name: value)
            }
        }
        .sheet(isPresented: $renameList) {
            if let list {
                ShoppingNameEditor(title: "Rename list", initial: list.title, placeholder: "List name") { value, draftID in
                    try await store.saveList(list, title: value, draftID: draftID)
                }
            }
        }
        .confirmationDialog("Delete this item?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete item", role: .destructive) {
                guard let item = deleting else { return }; deleting = nil
                Task { do { try await store.deleteItem(item) } catch { store.error = error.localizedDescription } }
            }
        } message: { Text("To keep it for later, check it off instead.") }
    }
    private func itemRow(_ item: NativeShoppingItem) -> some View {
        HStack(spacing: 12) {
            Button {
                Task { do { try await store.setChecked(item) } catch { store.error = error.localizedDescription } }
            } label: {
                Image(systemName: item.is_checked ? "checkmark.circle.fill" : "circle").font(.title2)
            }.buttonStyle(.borderless).disabled(!store.canCheck || isArchived)
                .accessibilityLabel(item.is_checked ? "Move \(item.name) back to buy" : "Mark \(item.name) bought")
            Text(item.name).strikethrough(item.is_checked).foregroundStyle(item.is_checked ? .secondary : .primary)
            Spacer()
            if store.canManage && !isArchived {
                Menu {
                    Button("Edit item", systemImage: "pencil") { editingItem = item }
                    Button(role: .destructive) { deleting = item } label: { Label("Delete item", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Actions for \(item.name)")
            }
        }
    }
    private func add() {
        guard store.canAdd, !isArchived, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let name = draft; let id = draftID
        Task {
            do {
                try await store.addItem(listID: listID, name: name, id: id)
                if draft == name { draft = ""; draftID = UUID().uuidString.lowercased(); suggestions = [] }
            } catch { store.error = error.localizedDescription }
        }
    }
    private func archive(_ archived: Bool) {
        guard let list else { return }
        Task { do { try await store.setArchived(list, archived: archived) } catch { store.error = error.localizedDescription } }
    }
}

private struct ShoppingNameEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let initial: String
    let placeholder: String
    let save: (String, String) async throws -> Void
    @State private var name: String
    @State private var draftID = UUID().uuidString.lowercased()
    @State private var saving = false
    @State private var error: String?
    @State private var discard = false
    init(title: String, initial: String, placeholder: String, save: @escaping (String, String) async throws -> Void) {
        self.title = title; self.initial = initial; self.placeholder = placeholder; self.save = save
        _name = State(initialValue: initial)
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField(placeholder, text: $name).disabled(saving)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if name != initial { discard = true } else { dismiss() } }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard !saving else { return }
                        saving = true
                        Task {
                            defer { saving = false }
                            do { try await save(name, draftID); dismiss() } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
            }
        }.interactiveDismissDisabled(saving || name != initial)
    }
}
