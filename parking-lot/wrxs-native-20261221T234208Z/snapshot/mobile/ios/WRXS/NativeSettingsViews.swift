import SwiftUI
import WebKit

private enum NativeSettingsRoute: Identifiable {
    case workspace(NativeSettingsWorkspace), profile(NativeSettingsProfile), member(NativeSettingsMember), addMember
    case entry(NativeSettingsCatalog, NativeSettingsEntry?)
    var id: String {
        switch self {
        case .workspace: "workspace"
        case .profile: "profile"
        case .member(let value): "member-\(value.id)"
        case .addMember: "new-member"
        case .entry(let kind, let value): "\(kind.rawValue)-\(value?.id ?? "new")"
        }
    }
}

struct NativeWorkspaceSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: NativeSettingsStore
    @State private var editor: NativeSettingsRoute?
    @State private var web: WorkspaceShortcut?
    let account: AccountSession
    let websiteStore: WKWebsiteDataStore
    init(account: AccountSession, workspace: NativeWorkspaceStore, workspaceID: String, websiteStore: WKWebsiteDataStore) {
        self.account = account; self.websiteStore = websiteStore
        _store = StateObject(wrappedValue: NativeSettingsStore(account: account, workspace: workspace, workspaceID: workspaceID))
    }
    var body: some View {
        NavigationStack {
            List {
                SettingsMessages(store: store)
                if let details = store.details {
                    Section("Workspace") {
                        LabeledContent("Name", value: details.name)
                        if let url = details.photo_url, !url.isEmpty {
                            LabeledContent("Photo address") { Text(url).font(.caption).lineLimit(2).textSelection(.enabled) }
                        }
                        if store.canEditWorkspace {
                            Button("Edit workspace", systemImage: "pencil") { editor = .workspace(details) }
                        }
                        if let member = store.currentMember {
                            LabeledContent("Your role", value: member.shoppingOnly ? "Shopping only" : member.role.capitalized)
                        }
                    }
                }
                Section("People and organisation") {
                    NavigationLink {
                        NativeSettingsMembersView(store: store)
                    } label: { Label("Members", systemImage: "person.2") }
                    ForEach(NativeSettingsCatalog.allCases) { kind in
                        NavigationLink { NativeSettingsCatalogView(store: store, kind: kind) } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                }.disabled(!store.ready)
                Section("Your profile") {
                    if let profile = store.profile {
                        LabeledContent("Name", value: profile.full_name ?? "Not set")
                        if let email = profile.email { LabeledContent("Email", value: email) }
                        Button("Edit your name", systemImage: "person.crop.circle") { editor = .profile(profile) }.disabled(!store.available)
                    } else { Text("Refresh settings to load your profile.").foregroundStyle(.secondary) }
                }
                Section {
                    Button("Mailboxes and signatures", systemImage: "envelope") { openWeb("Mail settings", "/settings/mail") }
                    Button("Email capture and subject rules", systemImage: "tray.and.arrow.down") { openWeb("Email settings", "/settings") }
                    Button("Subscription", systemImage: "creditcard") { openWeb("Subscription", "/settings") }
                    Button("Lost & Found", systemImage: "archivebox") { openWeb("Lost & Found", "/settings") }
                } header: { Text("Connected services") } footer: { Text("These tools open the existing web settings for this workspace.") }
                Section { Text("Settings need an internet connection to load and save.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Workspace settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(store.writing) } }
            .task { await store.load() }
            .onChange(of: scenePhase) { _, phase in if phase == .active && editor == nil && web == nil { Task { await store.load() } } }
            .refreshable { await store.load() }
            .sheet(item: $editor) { route in SettingsRouteEditor(store: store, route: route) }
            .sheet(item: $web, onDismiss: { Task { await store.load() } }) { route in
                NativeWorkspaceShortcut(account: account, store: websiteStore, workspaceID: store.workspaceID, route: route)
            }
        }.interactiveDismissDisabled(store.writing || editor != nil)
    }
    private func openWeb(_ title: String, _ path: String) { web = WorkspaceShortcut(title: title, path: path) }
}

private struct SettingsMessages: View {
    @ObservedObject var store: NativeSettingsStore
    var body: some View {
        if store.loading { ProgressView("Loading settings…") }
        if let notice = store.notice {
            Section { Text(notice).foregroundStyle(.secondary) }
        }
        ForEach(store.errors.keys.sorted(), id: \.self) { key in
            Section {
                Text(store.errors[key] ?? "Unable to load settings.").foregroundStyle(.red)
                Button("Refresh settings") { Task { await store.load() } }.disabled(store.writing || store.loading)
            } header: { Text(key.capitalized) }
        }
    }
}

private struct NativeSettingsMembersView: View {
    @ObservedObject var store: NativeSettingsStore
    @State private var editor: NativeSettingsRoute?
    var body: some View {
        List {
            SettingsMessages(store: store)
            ForEach(store.members.sorted { store.name($0).localizedCaseInsensitiveCompare(store.name($1)) == .orderedAscending }) { member in
                Button { editor = .member(member) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(store.name(member)).foregroundStyle(.primary)
                        Text(member.shoppingOnly ? "Shopping only" : member.role.capitalized).font(.caption).foregroundStyle(.secondary)
                        if let profile = store.profiles.first(where: { $0.id == member.user_id }), let email = profile.email { Text(email).font(.caption).foregroundStyle(.secondary) }
                    }
                }.disabled(store.writing)
            }
            if store.canManage {
                Section { Button("Add existing account", systemImage: "person.badge.plus") { editor = .addMember } }
            }
        }
        .navigationTitle("Members")
        .sheet(item: $editor) { route in SettingsRouteEditor(store: store, route: route) }
        .refreshable { await store.load() }
    }
}

private struct NativeSettingsCatalogView: View {
    @ObservedObject var store: NativeSettingsStore
    let kind: NativeSettingsCatalog
    @State private var editor: NativeSettingsRoute?
    @State private var deleting: NativeSettingsEntry?
    @State private var fallback = "connected"
    @State private var showDelete = false
    var body: some View {
        List {
            SettingsMessages(store: store)
            if kind == .statuses {
                Section { Text("Normal statuses appear in relationship reminders. Deferred statuses need a follow-up date. Excluded statuses stay out of automatic relationship reminders.").font(.footnote).foregroundStyle(.secondary) }
            }
            if store.entries(kind).isEmpty && store.catalogs[kind] != nil { Text("No \(kind.title.lowercased()) yet.").foregroundStyle(.secondary) }
            ForEach(store.entries(kind)) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.name)
                        if kind == .statuses { Text(entry.attentionLabel).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if entry.is_system == true { Image(systemName: "lock").foregroundStyle(.secondary).accessibilityLabel("Built-in; cannot be changed") }
                    else if store.canManage {
                        Menu {
                            Button("Edit", systemImage: "pencil") { editor = .entry(kind, entry) }
                            Button(role: .destructive) { deleting = entry; showDelete = true } label: { Label("Delete", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Actions for \(entry.name)")
                    }
                }
            }
            if kind == .statuses && store.canManage {
                Section("When deleting a custom status") {
                    Picker("Move people to", selection: $fallback) {
                        ForEach(store.entries(.statuses).filter { $0.is_system == true && $0.key != nil }) { Text($0.name).tag($0.key!) }
                    }
                }
            }
            if store.canManage && store.catalogs[kind] != nil {
                Section { Button("Add", systemImage: "plus") { editor = .entry(kind, nil) } }
            }
        }
        .navigationTitle(kind.title)
        .sheet(item: $editor) { route in SettingsRouteEditor(store: store, route: route) }
        .confirmationDialog("Delete \(deleting?.name ?? "this item")?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let entry = deleting else { return }
                Task {
                    do { try await store.deleteEntry(kind, entry: entry, fallback: fallback) }
                    catch { store.errors[kind.rawValue] = error.localizedDescription }
                    deleting = nil
                }
            }
        } message: { Text(deleteMessage) }
        .refreshable { await store.load() }
    }
    private var deleteMessage: String {
        switch kind {
        case .categories: "Existing links to this category will be affected. Tasks and notes are kept."
        case .tags: "Remove this tag from all leads and campaign rules. Leads are kept. Affected running campaigns pause for review; pending or uncertain sends must be resolved first."
        case .statuses: "People using this custom status will move to the selected built-in fallback."
        }
    }
}

private struct SettingsRouteEditor: View {
    @ObservedObject var store: NativeSettingsStore
    let route: NativeSettingsRoute
    var body: some View {
        switch route {
        case .workspace(let value): NativeWorkspaceDetailsEditor(store: store, original: value)
        case .profile(let value): NativeSettingsProfileEditor(store: store, original: value)
        case .member(let value): NativeSettingsMemberEditor(store: store, original: value)
        case .addMember: NativeSettingsAddMember(store: store)
        case .entry(let kind, let value): NativeSettingsEntryEditor(store: store, kind: kind, original: value)
        }
    }
}

struct SettingsEditorFrame<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let changed: Bool
    let canSave: Bool
    let review: String?
    let content: Content
    let save: () async throws -> Void
    @State private var saving = false
    @State private var error: String?
    @State private var discard = false
    @State private var confirmSave = false
    init(title: String, changed: Bool, canSave: Bool, review: String? = nil, @ViewBuilder content: () -> Content, save: @escaping () async throws -> Void) {
        self.title = title; self.changed = changed; self.canSave = canSave; self.review = review; self.content = content(); self.save = save
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let error { Text(error).font(.callout).foregroundStyle(.red).padding().textSelection(.enabled) }
                content.disabled(saving)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { discard = true } else { dismiss() } }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if review == nil { performSave() } else { confirmSave = true } }.disabled(saving || !canSave || !changed)
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
            }
            .confirmationDialog("Save these access changes?", isPresented: $confirmSave, titleVisibility: .visible) {
                Button("Save changes") { performSave() }
            } message: { Text(review ?? "") }
        }.interactiveDismissDisabled(saving || changed)
    }
    private func performSave() {
        guard !saving, canSave else { return }; saving = true
        Task {
            defer { saving = false }
            do { try await save(); dismiss() } catch { self.error = error.localizedDescription }
        }
    }
}

private struct NativeWorkspaceDetailsEditor: View {
    @ObservedObject var store: NativeSettingsStore
    let original: NativeSettingsWorkspace
    @State private var name: String
    @State private var photo: String
    init(store: NativeSettingsStore, original: NativeSettingsWorkspace) {
        self.store = store; self.original = original
        _name = State(initialValue: original.name); _photo = State(initialValue: original.photo_url ?? "")
    }
    var body: some View {
        SettingsEditorFrame(title: "Edit workspace", changed: name != original.name || photo != (original.photo_url ?? ""), canSave: store.canEditWorkspace && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            Form {
                Section("Workspace name") { TextField("Name", text: $name) }
                Section { TextField("https://…", text: $photo).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() }
                header: { Text("Photo address") } footer: { Text("Use an HTTPS image address. The address is saved without uploading an image.") }
            }
        } save: { try await store.saveWorkspace(original, name: name, photo: photo) }
    }
}

private struct NativeSettingsProfileEditor: View {
    @ObservedObject var store: NativeSettingsStore
    let original: NativeSettingsProfile
    @State private var name: String
    init(store: NativeSettingsStore, original: NativeSettingsProfile) {
        self.store = store; self.original = original; _name = State(initialValue: original.full_name ?? "")
    }
    var body: some View {
        SettingsEditorFrame(title: "Your profile", changed: name != (original.full_name ?? ""), canSave: store.available) {
            Form {
                TextField("Your name", text: $name).textContentType(.name)
                if let email = original.email { LabeledContent("Account email", value: email) }
            }
        } save: { try await store.saveProfile(original, name: name) }
    }
}

private struct NativeSettingsAddMember: View {
    @ObservedObject var store: NativeSettingsStore
    @State private var email = ""
    @State private var p0 = false
    var body: some View {
        SettingsEditorFrame(title: "Add member", changed: !email.isEmpty || p0, canSave: store.canManage && email.contains("@"), review: "Add the existing account \(email) to this workspace as a contributor. If already a member, their P0 permission will be set to \(p0 ? "allowed" : "not allowed"). No invitation email is sent.") {
            Form {
                Section {
                    TextField("Email", text: $email).keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Toggle("Allow priority P0", isOn: $p0)
                } footer: { Text("The person must already have a WRXS account. This grants access to the workspace.") }
            }
        } save: { try await store.addMember(email: email, allowP0: p0) }
    }
}

private struct NativeSettingsMemberEditor: View {
    @ObservedObject var store: NativeSettingsStore
    let original: NativeSettingsMember
    @State private var flags: [String: Bool]
    @State private var shoppingOnly: Bool
    @State private var role: String
    init(store: NativeSettingsStore, original: NativeSettingsMember) {
        self.store = store; self.original = original
        _flags = State(initialValue: original.flags); _shoppingOnly = State(initialValue: original.shoppingOnly); _role = State(initialValue: original.role)
    }
    private var changed: Bool { flags != original.flags || shoppingOnly != original.shoppingOnly || role != original.role }
    private var review: String {
        let shoppingIDs = Set(NativeSettingsPermission.shopping.map(\.id))
        let enabled = (NativeSettingsPermission.tasks + NativeSettingsPermission.management + NativeSettingsPermission.shopping).filter { permission in
            flags[permission.id] == true && (!(shoppingOnly || role == "viewer") || shoppingIDs.contains(permission.id))
        }
        return "Update \(store.name(original)). Access: \(shoppingOnly ? "shopping only" : role). Enabled: \(enabled.map(\.title).joined(separator: ", "))."
    }
    var body: some View {
        SettingsEditorFrame(title: store.name(original), changed: changed, canSave: store.mayEdit(original), review: review) {
            Form {
                if !store.mayEdit(original) {
                    Section { Text("Your own membership and administrator roles are read-only here.").foregroundStyle(.secondary) }
                }
                Section("Workspace access") {
                    Toggle("Shopping only", isOn: $shoppingOnly)
                    if !shoppingOnly && !original.admin {
                        Picker("Role", selection: $role) { Text("Contributor").tag("contributor"); Text("Viewer").tag("viewer") }
                    } else { LabeledContent("Role", value: shoppingOnly ? "Viewer" : original.role.capitalized) }
                }
                permissionSection("Tasks", NativeSettingsPermission.tasks).disabled(shoppingOnly || role == "viewer")
                permissionSection("Administration", NativeSettingsPermission.management).disabled(shoppingOnly || role == "viewer")
                permissionSection("Shopping", NativeSettingsPermission.shopping)
                Section { Text("Viewer and shopping-only access clear task and administration permissions. Returning to Contributor does not automatically restore those permissions.").font(.footnote).foregroundStyle(.secondary) }
            }
            .disabled(!store.mayEdit(original))
            .onChange(of: shoppingOnly) { _, value in if value { clearWorkspacePermissions() } }
            .onChange(of: role) { _, value in if value == "viewer" { clearWorkspacePermissions() } }
        } save: { try await store.saveMember(original, flags: flags, shoppingOnly: shoppingOnly, role: role) }
    }
    private func clearWorkspacePermissions() {
        for permission in NativeSettingsPermission.tasks + NativeSettingsPermission.management { flags[permission.id] = false }
    }
    private func permissionSection(_ title: String, _ permissions: [NativeSettingsPermission]) -> some View {
        Section(title) {
            ForEach(permissions) { permission in
                Toggle(permission.title, isOn: Binding(get: { flags[permission.id] == true }, set: { flags[permission.id] = $0 }))
            }
        }
    }
}

private struct NativeSettingsEntryEditor: View {
    @ObservedObject var store: NativeSettingsStore
    let kind: NativeSettingsCatalog
    let original: NativeSettingsEntry?
    @State private var name: String
    @State private var mode: String
    @State private var draftID = UUID().uuidString.lowercased()
    init(store: NativeSettingsStore, kind: NativeSettingsCatalog, original: NativeSettingsEntry?) {
        self.store = store; self.kind = kind; self.original = original
        _name = State(initialValue: original?.name ?? ""); _mode = State(initialValue: original?.home_attention_mode ?? "normal")
    }
    var body: some View {
        SettingsEditorFrame(title: original == nil ? "Add to \(kind.title.lowercased())" : "Edit \(original!.name)", changed: name != (original?.name ?? "") || (kind == .statuses && mode != (original?.home_attention_mode ?? "normal")), canSave: store.canManage && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            Form {
                TextField("Name", text: $name)
                if kind == .statuses {
                    Picker("Relationship reminders", selection: $mode) {
                        Text("Normal").tag("normal"); Text("Deferred until follow-up").tag("deferred"); Text("Excluded").tag("excluded")
                    }
                }
            }
        } save: { try await store.saveEntry(kind, original: original, name: name, mode: mode, draftID: draftID) }
    }
}
