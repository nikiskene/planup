import Foundation
import Combine

@MainActor
final class NativeSettingsStore: ObservableObject {
    @Published private(set) var details: NativeSettingsWorkspace?
    @Published private(set) var members: [NativeSettingsMember] = []
    @Published private(set) var profiles: [NativeSettingsProfile] = []
    @Published private(set) var catalogs: [NativeSettingsCatalog: [NativeSettingsEntry]] = [:]
    @Published private(set) var loading = false
    @Published private(set) var writing = false
    @Published private(set) var ready = false
    @Published var errors: [String: String] = [:]
    @Published var notice: String?
    let workspaceID: String
    let accountID: String
    private let account: AccountSession
    private let workspace: NativeWorkspaceStore
    private var generation = UUID()
    init(account: AccountSession, workspace: NativeWorkspaceStore, workspaceID: String) {
        self.account = account; self.workspace = workspace; self.workspaceID = workspaceID; accountID = account.userID
    }
    var currentMember: NativeSettingsMember? { members.first { $0.user_id == accountID } }
    var profile: NativeSettingsProfile? { profiles.first { $0.id == accountID } }
    var available: Bool { ready && !loading && !writing && workspace.activeID == workspaceID && account.userID == accountID && !workspace.discovering }
    var canManage: Bool { available && currentMember?.manager == true }
    var canEditWorkspace: Bool { available && currentMember?.admin == true && currentMember?.shoppingOnly != true }
    func mayEdit(_ member: NativeSettingsMember) -> Bool { canManage && member.workspace_id == workspaceID && member.user_id != accountID && !member.admin }
    func name(_ member: NativeSettingsMember) -> String {
        if member.user_id == accountID { return "You" }
        let profile = profiles.first { $0.id == member.user_id }
        return profile?.full_name.flatMap { $0.isEmpty ? nil : $0 } ?? profile?.email ?? member.user_id
    }
    func entries(_ kind: NativeSettingsCatalog) -> [NativeSettingsEntry] { catalogs[kind] ?? [] }
    private var scope: [URLQueryItem] { [URLQueryItem(name: "workspace_id", value: "eq.\(workspaceID)")] }

    func load() async {
        guard !writing, workspace.activeID == workspaceID, account.userID == accountID else { return }
        let version = UUID(); generation = version
        loading = true; ready = false; errors = [:]
        defer { if generation == version { loading = false } }
        do {
            let spaces: [NativeSettingsWorkspace] = try await workspace.rows("workspaces", query: [URLQueryItem(name: "id", value: "eq.\(workspaceID)")])
            let people: [NativeSettingsMember] = try await workspace.rows("workspace_members", query: scope, cursorField: "user_id")
            guard generation == version else { return }
            guard let detail = spaces.first, let own = people.first(where: { $0.user_id == accountID }), !own.shoppingOnly else {
                throw WorkspaceFailure(message: "Workspace settings are unavailable for this membership.")
            }
            details = detail; members = people; ready = true
        } catch { if generation == version { errors["workspace"] = error.localizedDescription }; return }
        do {
            let ids = members.map(\.user_id).joined(separator: ",")
            let values: [NativeSettingsProfile] = try await workspace.rows("profiles", query: [URLQueryItem(name: "id", value: "in.(\(ids))")])
            guard generation == version else { return }
            profiles = values
            if profile == nil { errors["profile"] = "Your profile is unavailable. Refresh before editing it." }
        } catch { if generation == version { profiles = []; errors["profile"] = error.localizedDescription } }
        for kind in NativeSettingsCatalog.allCases {
            do {
                let values: [NativeSettingsEntry] = try await workspace.rows(kind.table, query: scope)
                guard generation == version else { return }
                catalogs[kind] = sorted(values)
            } catch { if generation == version { catalogs[kind] = nil; errors[kind.rawValue] = error.localizedDescription } }
        }
    }

    func saveWorkspace(_ original: NativeSettingsWorkspace, name: String, photo: String) async throws {
        guard canEditWorkspace, original.id == workspaceID else { throw denied }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let photo = photo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw WorkspaceFailure(message: "Enter a workspace name.") }
        if !photo.isEmpty { guard let url = URL(string: photo), url.scheme?.lowercased() == "https", url.host != nil, url.user == nil, url.password == nil else { throw WorkspaceFailure(message: "Use an HTTPS image address.") } }
        writing = true; defer { writing = false }
        let body: [String: Any] = ["name": name, "photo_url": photo.isEmpty ? NSNull() : photo as Any]
        let data = try await request("workspaces", query: [URLQueryItem(name: "id", value: "eq.\(workspaceID)"), URLQueryItem(name: "updated_at", value: "eq.\(original.updated_at)")], method: "PATCH", payload: body)
        details = try one(data); errors["workspace"] = nil; notice = "Workspace saved."
    }

    func saveProfile(_ original: NativeSettingsProfile, name: String) async throws {
        guard available, original.id == accountID else { throw denied }
        writing = true; defer { writing = false }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = try await request("profiles", query: [URLQueryItem(name: "id", value: "eq.\(accountID)"), URLQueryItem(name: "updated_at", value: "eq.\(original.updated_at)")], method: "PATCH", payload: ["full_name": name.isEmpty ? NSNull() : name as Any])
        let value: NativeSettingsProfile = try one(data)
        profiles.removeAll { $0.id == accountID }; profiles.append(value); errors["profile"] = nil; notice = "Profile saved."
    }

    func addMember(email: String, allowP0: Bool) async throws {
        guard canManage else { throw denied }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard email.contains("@"), !email.contains(where: \.isWhitespace) else { throw WorkspaceFailure(message: "Enter the existing member’s email address.") }
        if let existingProfile = profiles.first(where: { $0.email?.lowercased() == email }), members.contains(where: { $0.user_id == existingProfile.id }) {
            throw WorkspaceFailure(message: "This person is already a member. Open their membership to review permissions.")
        }
        writing = true; defer { writing = false }
        _ = try await request("rpc/add_member_by_email", method: "POST", payload: ["p_workspace_id": workspaceID, "p_email": email, "p_can_set_p0": allowP0])
        // The RPC can also update an existing member’s P0 flag; reload server state.
        do {
            members = try await workspace.rows("workspace_members", query: scope, cursorField: "user_id")
            notice = "Member added."
        } catch {
            notice = "Membership saved. Refresh settings to load the updated member list."
            ready = false; errors["workspace"] = error.localizedDescription
        }
    }

    func saveMember(_ original: NativeSettingsMember, flags: [String: Bool], shoppingOnly: Bool, role: String) async throws {
        guard mayEdit(original), ["contributor", "viewer"].contains(role) else { throw denied }
        writing = true; defer { writing = false }
        let allowed = Set((NativeSettingsPermission.tasks + NativeSettingsPermission.management + NativeSettingsPermission.shopping).map(\.id))
        var payload: [String: Any] = flags.filter { allowed.contains($0.key) }.mapValues { $0 as Any }
        payload["only_shopping"] = shoppingOnly; payload["shopping_only"] = shoppingOnly
        payload["role"] = shoppingOnly ? "viewer" : role
        if shoppingOnly || role == "viewer" {
            for field in NativeSettingsPermission.tasks + NativeSettingsPermission.management { payload[field.id] = false }
        }
        let query = scope + [URLQueryItem(name: "user_id", value: "eq.\(original.user_id)"), URLQueryItem(name: "updated_at", value: "eq.\(original.updated_at)")]
        let data = try await request("workspace_members", query: query, method: "PATCH", payload: payload)
        let saved: NativeSettingsMember = try one(data)
        members.removeAll { $0.user_id == saved.user_id }; members.append(saved); notice = "Member permissions saved."
    }

    func saveEntry(_ kind: NativeSettingsCatalog, original: NativeSettingsEntry?, name: String, mode: String, draftID: String) async throws {
        guard canManage, catalogs[kind] != nil, original?.is_system != true else { throw denied }
        if let original { guard original.workspace_id == workspaceID else { throw denied } }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw WorkspaceFailure(message: "Enter a name.") }
        guard ["normal", "deferred", "excluded"].contains(mode) else { throw denied }
        writing = true; defer { writing = false }
        var payload: [String: Any] = ["name": name]
        if kind == .statuses { payload["home_attention_mode"] = mode }
        if original == nil { payload["id"] = draftID; payload["workspace_id"] = workspaceID; payload["created_by"] = accountID }
        let saved: NativeSettingsEntry
        if let original {
            let data = try await request(kind.table, query: entryFilters(original), method: "PATCH", payload: payload)
            saved = try one(data)
        } else {
            do { let data = try await request(kind.table, method: "POST", payload: payload); saved = try one(data) }
            catch {
                let failure = error
                let data = try? await account.workspaceRequest(kind.table, query: scope + [URLQueryItem(name: "id", value: "eq.\(draftID)")])
                guard let data, let value = try? JSONDecoder().decode([NativeSettingsEntry].self, from: data).first,
                      value.name == name, kind != .statuses || value.home_attention_mode == mode else { throw failure }
                saved = value
            }
        }
        var values = entries(kind); values.removeAll { $0.id == saved.id }; values.append(saved)
        catalogs[kind] = sorted(values); errors[kind.rawValue] = nil; notice = "\(kind.title) saved."
    }

    func deleteEntry(_ kind: NativeSettingsCatalog, entry: NativeSettingsEntry, fallback: String) async throws {
        guard canManage, entry.workspace_id == workspaceID, entry.is_system != true, catalogs[kind] != nil else { throw denied }
        writing = true; defer { writing = false }
        switch kind {
        case .categories:
            let data = try await account.workspaceRequest(kind.table, query: entryFilters(entry), method: "DELETE")
            let _: NativeSettingsEntry = try one(data)
            notice = "Category deleted."
        case .tags:
            let data = try await request("rpc/wrxs_delete_lead_tag", method: "POST", payload: ["p_workspace": workspaceID, "p_tag": entry.id])
            struct Result: Decodable { let leads: Int; let campaigns: Int }
            let result = try JSONDecoder().decode(Result.self, from: data)
            notice = "Tag removed from \(result.leads) leads. Review \(result.campaigns) affected campaigns."
        case .statuses:
            guard let key = entry.key, entries(.statuses).contains(where: { $0.key == fallback && $0.is_system == true }) else { throw WorkspaceFailure(message: "Choose a built-in fallback status.") }
            let data = try await request("rpc/delete_crm_lead_status", method: "POST", payload: ["p_workspace_id": workspaceID, "p_status_key": key, "p_fallback_key": fallback])
            let moved = try JSONDecoder().decode(Int.self, from: data)
            notice = "Status deleted. \(moved) people moved to the fallback status."
        }
        catalogs[kind] = entries(kind).filter { $0.id != entry.id }; errors[kind.rawValue] = nil
    }

    private var denied: WorkspaceFailure { WorkspaceFailure(message: "Settings are unavailable or your permissions do not allow this change. Refresh before trying again.") }
    private func sorted(_ values: [NativeSettingsEntry]) -> [NativeSettingsEntry] {
        values.sorted { a, b in
            if (a.sort_order ?? 0) != (b.sort_order ?? 0) { return (a.sort_order ?? 0) < (b.sort_order ?? 0) }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
    private func entryFilters(_ entry: NativeSettingsEntry) -> [URLQueryItem] {
        var query = scope + [URLQueryItem(name: "id", value: "eq.\(entry.id)"), URLQueryItem(name: "name", value: "eq.\(entry.name)")]
        if let timestamp = entry.updated_at { query.append(URLQueryItem(name: "updated_at", value: "eq.\(timestamp)")) }
        return query
    }
    private func one<T: Decodable>(_ data: Data) throws -> T {
        guard let value = try JSONDecoder().decode([T].self, from: data).first else { throw WorkspaceFailure(message: "This record changed or is no longer available. Your draft is kept; refresh before retrying.") }
        return value
    }
    private func request(_ table: String, query: [URLQueryItem] = [], method: String, payload: [String: Any]) async throws -> Data {
        try await account.workspaceRequest(table, query: query, method: method, body: JSONSerialization.data(withJSONObject: payload))
    }
}
