import Foundation
import Combine

struct NativeShoppingList: Decodable, Identifiable {
    let id: String
    let workspace_id: String
    let title: String
    let created_at: String
    let archived_at: String?
}

struct NativeShoppingItem: Decodable, Identifiable {
    let id: String
    let workspace_id: String
    let list_id: String
    let name: String
    let is_checked: Bool
    let checked_at: String?
    let created_at: String
}

private struct NativeShoppingSuggestion: Decodable {
    let name: String
}

@MainActor
final class NativeShoppingStore: ObservableObject {
    @Published private(set) var lists: [NativeShoppingList] = []
    @Published private(set) var items: [NativeShoppingItem] = []
    @Published private(set) var loading = false
    @Published private(set) var writing = false
    @Published private(set) var loaded = false
    @Published var error: String?
    let workspaceID: String
    private let account: AccountSession
    private let workspace: NativeWorkspaceStore
    private var generation = UUID()
    private var member: NativeMembership?
    init(account: AccountSession, workspace: NativeWorkspaceStore, workspaceID: String) {
        self.account = account; self.workspace = workspace; self.workspaceID = workspaceID
    }
    private var available: Bool { loaded && !loading && !writing && workspace.activeID == workspaceID && !workspace.discovering }
    var canManage: Bool { available && (member?.admin == true || member?.can_write_shopping == true) }
    var mayAdd: Bool { loaded && workspace.activeID == workspaceID && (member?.admin == true || member?.can_add_shopping == true || member?.can_write_shopping == true) }
    var canAdd: Bool { available && mayAdd }
    var canCheck: Bool { available && (member?.admin == true || member?.can_check_shopping == true || member?.can_write_shopping == true) }
    func entries(_ listID: String) -> [NativeShoppingItem] { items.filter { $0.list_id == listID } }
    func currentList(_ id: String) -> NativeShoppingList? { lists.first { $0.id == id } }
    private func editableList(_ id: String) -> Bool { currentList(id).map { $0.archived_at == nil } == true }

    func load() async {
        guard !writing, workspace.activeID == workspaceID else { return }
        let version = UUID(); generation = version
        loading = true; error = nil
        defer { if generation == version { loading = false } }
        do {
            let query = [URLQueryItem(name: "workspace_id", value: "eq.\(workspaceID)")]
            let members: [NativeMembership] = try await workspace.rows("workspace_members", query: query + [URLQueryItem(name: "user_id", value: "eq.\(account.userID)")], cursorField: "workspace_id")
            guard let membership = members.first else { throw WorkspaceFailure(message: "Your shopping membership is unavailable. Refresh your workspaces.") }
            guard membership.admin || membership.shoppingOnly || membership.can_add_shopping == true || membership.can_check_shopping == true || membership.can_write_shopping == true else {
                throw WorkspaceFailure(message: "Your workspace permissions do not include shopping lists.")
            }
            let loadedLists: [NativeShoppingList] = try await workspace.rows("shopping_lists", query: query)
            let loadedItems: [NativeShoppingItem] = try await workspace.rows("shopping_items", query: query)
            guard generation == version, workspace.activeID == workspaceID else { return }
            member = membership; lists = loadedLists.sorted { ($0.created_at, $0.id) > ($1.created_at, $1.id) }
            items = loadedItems.sorted { ($0.created_at, $0.id) < ($1.created_at, $1.id) }
            loaded = true
        } catch {
            guard generation == version else { return }
            member = nil; loaded = false; self.error = error.localizedDescription
        }
    }

    func saveList(_ original: NativeShoppingList?, title: String, draftID: String) async throws {
        guard canManage else { throw permissionFailure }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw WorkspaceFailure(message: "Give this list a name.") }
        if let original { guard original.workspace_id == workspaceID else { throw permissionFailure } }
        writing = true; defer { writing = false }
        var payload: [String: Any] = ["title": name]
        if original == nil {
            payload["id"] = draftID; payload["workspace_id"] = workspaceID; payload["created_by"] = account.userID
        }
        let saved: NativeShoppingList
        if let original {
            let data = try await account.workspaceRequest("shopping_lists", query: listFilters(original), method: "PATCH", body: JSONSerialization.data(withJSONObject: payload))
            saved = try one(data)
        } else {
            saved = try await insert("shopping_lists", id: draftID, payload: payload) { (value: NativeShoppingList) in value.title == name }
        }
        replace(saved)
    }

    func setArchived(_ list: NativeShoppingList, archived: Bool) async throws {
        guard canManage, list.workspace_id == workspaceID else { throw permissionFailure }
        writing = true; defer { writing = false }
        let timestamp: Any = archived ? ISO8601DateFormatter().string(from: Date()) : NSNull()
        let data = try await account.workspaceRequest("shopping_lists", query: listFilters(list), method: "PATCH", body: JSONSerialization.data(withJSONObject: ["archived_at": timestamp]))
        let saved: NativeShoppingList = try one(data)
        replace(saved)
    }

    func addItem(listID: String, name: String, id: String) async throws {
        guard canAdd, editableList(listID) else { throw permissionFailure }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw WorkspaceFailure(message: "Enter an item first.") }
        writing = true; defer { writing = false }
        // A draft keeps its ID after uncertain network failures. Repeating the save cannot insert a duplicate.
        let payload: [String: Any] = ["id": id, "workspace_id": workspaceID, "list_id": listID, "name": name, "created_by": account.userID]
        let saved: NativeShoppingItem = try await insert("shopping_items", id: id, payload: payload) { (value: NativeShoppingItem) in value.list_id == listID && value.name == name }
        replace(saved)
    }

    func setChecked(_ item: NativeShoppingItem) async throws {
        guard canCheck, item.workspace_id == workspaceID, editableList(item.list_id) else { throw permissionFailure }
        writing = true; defer { writing = false }
        let checked = !item.is_checked
        let payload: [String: Any] = ["is_checked": checked, "checked_by": checked ? account.userID as Any : NSNull(), "checked_at": checked ? ISO8601DateFormatter().string(from: Date()) as Any : NSNull()]
        let data = try await account.workspaceRequest("shopping_items", query: itemFilters(item), method: "PATCH", body: JSONSerialization.data(withJSONObject: payload))
        let saved: NativeShoppingItem = try one(data)
        replace(saved)
    }

    func renameItem(_ item: NativeShoppingItem, name: String) async throws {
        guard canManage, item.workspace_id == workspaceID, editableList(item.list_id) else { throw permissionFailure }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw WorkspaceFailure(message: "Enter an item name.") }
        writing = true; defer { writing = false }
        let data = try await account.workspaceRequest("shopping_items", query: itemFilters(item), method: "PATCH", body: JSONSerialization.data(withJSONObject: ["name": name]))
        let saved: NativeShoppingItem = try one(data)
        replace(saved)
    }

    func deleteItem(_ item: NativeShoppingItem) async throws {
        guard canManage, item.workspace_id == workspaceID, editableList(item.list_id) else { throw permissionFailure }
        writing = true; defer { writing = false }
        let data = try await account.workspaceRequest("shopping_items", query: itemFilters(item), method: "DELETE")
        let _: NativeShoppingItem = try one(data)
        items.removeAll { $0.id == item.id }; error = nil
    }

    func suggestions(_ prefix: String) async throws -> [String] {
        guard workspace.activeID == workspaceID, canAdd else { return [] }
        let body = try JSONSerialization.data(withJSONObject: ["p_workspace_id": workspaceID, "p_prefix": prefix, "p_limit": 8])
        let data = try await account.workspaceRequest("rpc/get_shopping_suggestions", method: "POST", body: body)
        let result = try JSONDecoder().decode([NativeShoppingSuggestion].self, from: data)
        var seen = Set<String>()
        return result.map(\.name).filter { seen.insert($0).inserted }
    }

    private func insert<T: Decodable>(_ table: String, id: String, payload: [String: Any], matching: (T) -> Bool) async throws -> T {
        do {
            let data = try await account.workspaceRequest(table, method: "POST", body: JSONSerialization.data(withJSONObject: payload))
            return try one(data)
        } catch {
            let requestError = error
            // Recover only this draft after a response was lost. Never retry by creating another ID.
            do {
                let data = try await account.workspaceRequest(table, query: [URLQueryItem(name: "workspace_id", value: "eq.\(workspaceID)"), URLQueryItem(name: "id", value: "eq.\(id)")])
                let values = try JSONDecoder().decode([T].self, from: data)
                if let saved = values.first, matching(saved) { return saved }
            } catch {}
            throw requestError
        }
    }

    private var permissionFailure: WorkspaceFailure { WorkspaceFailure(message: "This list is unavailable or your permissions do not allow this change. Refresh shopping lists.") }
    private func one<T: Decodable>(_ data: Data) throws -> T {
        guard let value = try JSONDecoder().decode([T].self, from: data).first else {
            throw WorkspaceFailure(message: "This record changed or is no longer available. Refresh before trying again.")
        }
        return value
    }
    private func listFilters(_ list: NativeShoppingList) -> [URLQueryItem] {
        [URLQueryItem(name: "workspace_id", value: "eq.\(workspaceID)"), URLQueryItem(name: "id", value: "eq.\(list.id)"), URLQueryItem(name: "title", value: "eq.\(list.title)"), URLQueryItem(name: "archived_at", value: list.archived_at.map { "eq.\($0)" } ?? "is.null")]
    }
    private func itemFilters(_ item: NativeShoppingItem) -> [URLQueryItem] {
        [URLQueryItem(name: "workspace_id", value: "eq.\(workspaceID)"), URLQueryItem(name: "list_id", value: "eq.\(item.list_id)"), URLQueryItem(name: "id", value: "eq.\(item.id)"), URLQueryItem(name: "name", value: "eq.\(item.name)"), URLQueryItem(name: "is_checked", value: "eq.\(item.is_checked)"), URLQueryItem(name: "checked_at", value: item.checked_at.map { "eq.\($0)" } ?? "is.null")]
    }
    private func replace(_ list: NativeShoppingList) {
        error = nil
        lists.removeAll { $0.id == list.id }; lists.append(list)
        lists.sort { ($0.created_at, $0.id) > ($1.created_at, $1.id) }
    }
    private func replace(_ item: NativeShoppingItem) {
        error = nil
        items.removeAll { $0.id == item.id }; items.append(item)
        items.sort { ($0.created_at, $0.id) < ($1.created_at, $1.id) }
    }
}
