import Foundation
import Combine
import CryptoKit

@MainActor
final class NativeWorkspaceStore: ObservableObject {
    @Published private(set) var workspaces: [NativeWorkspace] = []
    @Published private(set) var activeID: String?
    @Published private(set) var memberships: [NativeMembership] = []
    @Published private(set) var tasks: [WorkspaceTask] = []
    @Published private(set) var categories: [NativeCategory] = []
    @Published private(set) var loading = false
    @Published private(set) var discovering = false
    @Published private(set) var writing = false
    @Published var error: String?
    @Published private(set) var attention: [NativeLeadAttention] = []
    @Published private(set) var leadError: String?
    @Published private(set) var loadingLeads = false
    @Published private(set) var people: [NativePerson] = []
    @Published private(set) var companies: [NativeCategory] = []
    @Published private(set) var deals: [NativeDealChoice] = []
    @Published private(set) var peopleStatuses: [AttentionStatus] = []
    @Published private(set) var peopleTags: [NativeCategory] = []
    @Published private(set) var loadingPeople = false
    @Published var peopleError: String?
    private var peopleGeneration = UUID()
    private var peopleLoadedWorkspace: String?
    var canWriteCRM: Bool { membership?.writable == true && !discovering && !loadingPeople && !writing }
    private var attentionSource: (contacts: [AttentionContact], activities: [AttentionActivity], statuses: [AttentionStatus], companies: [NativeCategory], evidence: [AttentionEvidence])?
    private let account: AccountSession
    private var generation = UUID()
    private var attentionGeneration = UUID()
    private var discoveryGeneration = UUID()
    init(account: AccountSession) { self.account = account }
    var activeWorkspace: NativeWorkspace? { workspaces.first { $0.id == activeID } }
    var membership: NativeMembership? { memberships.first { $0.workspace_id == activeID } }
    var canCreate: Bool { membership?.canCreate == true && !loading && !writing && !discovering }
    var canSetP0: Bool { membership?.can_set_priority_p0 == true }
    var preferenceKey: String { "wrxs:\(account.userID):active-workspace" }
    func canEdit(_ task: WorkspaceTask) -> Bool {
        guard task.workspace_id == activeID, let member = membership, member.writable else { return false }
        return task.created_by == account.userID || member.admin || member.can_edit_others_tasks == true
    }

    func start() async {
        guard !discovering, !writing else { return }
        discovering = true; error = nil
        let version = UUID(); discoveryGeneration = version
        defer { if discoveryGeneration == version { discovering = false } }
        do {
            let members: [NativeMembership] = try await rows("workspace_members", query: [URLQueryItem(name: "user_id", value: "eq.\(account.userID)")], cursorField: "workspace_id")
            let owned: [NativeWorkspace] = try await rows("workspaces", query: [URLQueryItem(name: "created_by", value: "eq.\(account.userID)")])
            let ids = Set(members.map(\.workspace_id) + owned.map(\.id)).sorted()
            let spaces: [NativeWorkspace]
            if ids.isEmpty { spaces = [] }
            else { spaces = try await rows("workspaces", query: [URLQueryItem(name: "id", value: "in.(\(ids.joined(separator: ",")))")]) }
            guard discoveryGeneration == version else { return }
            memberships = members; workspaces = spaces.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let saved = activeID ?? UserDefaults.standard.string(forKey: preferenceKey)
            let selected = spaces.first { $0.id == saved }?.id ?? workspaces.first?.id
            discovering = false
            await select(selected)
        } catch { if discoveryGeneration == version { self.error = error.localizedDescription } }
    }

    func select(_ id: String?) async {
        guard !writing else { return }
        if id == activeID { await refresh(); return }
        generation = UUID(); activeID = id
        peopleGeneration = UUID(); peopleLoadedWorkspace = nil; people = []; companies = []; deals = []; peopleStatuses = []; peopleTags = []; peopleError = nil; loadingPeople = false
        tasks = []; categories = []; attention = []; attentionSource = nil; error = nil; leadError = nil
        UserDefaults.standard.set(id, forKey: preferenceKey)
        await refresh()
    }

    func refresh() async {
        guard !writing else { return }
        let version = UUID(); generation = version
        guard let workspace = activeID, membership?.shoppingOnly != true else { loading = false; loadingLeads = false; return }
        loading = true; loadingLeads = true; error = nil
        do {
            let query = [URLQueryItem(name: "workspace_id", value: "eq.\(workspace)")]
            let loadedTasks: [WorkspaceTask] = try await rows("tasks", query: query)
            let loadedCategories: [NativeCategory] = try await rows("categories", query: query)
            guard generation == version, activeID == workspace else { return }
            tasks = loadedTasks.sorted { ($0.priority, $0.due_at ?? "9999", $0.id) < ($1.priority, $1.due_at ?? "9999", $1.id) }
            categories = loadedCategories.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            loading = false
            await loadAttention(workspace: workspace, version: version)
        } catch {
            guard generation == version else { return }
            loading = false; loadingLeads = false; self.error = error.localizedDescription
            leadError = "Relationship reminders could not refresh because workspace tasks are unavailable."
        }
    }

    // Cursor pagination avoids silently dropping rows above Supabase's page limit.
    func rows<T: Decodable>(_ table: String, query: [URLQueryItem] = [], columns: String = "*", cursorField: String = "id") async throws -> [T] {
        var result: [T] = []; var cursor: String?
        while true {
            try Task.checkCancellation()
            var pageQuery = query + [URLQueryItem(name: "select", value: columns), URLQueryItem(name: "order", value: "\(cursorField).asc"), URLQueryItem(name: "limit", value: "200")]
            if let cursor { pageQuery.append(URLQueryItem(name: cursorField, value: "gt.\(cursor)")) }
            let data = try await account.workspaceRequest(table, query: pageQuery)
            let page = try JSONDecoder().decode([T].self, from: data)
            if page.isEmpty { return result }
            result += page
            let objects = try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
            guard let next = objects?.last?[cursorField] as? String, next != cursor else { throw WorkspaceFailure(message: "Unable to finish loading records. Please refresh.") }
            cursor = next
        }
    }

    func save(_ original: WorkspaceTask?, fields: [String: Any]) async throws {
        guard !writing, let workspace = activeID, !loading else { throw WorkspaceFailure(message: "Wait for the workspace to finish loading.") }
        guard original.map(canEdit) ?? canCreate else { throw WorkspaceFailure(message: "You don’t have permission to change this task.") }
        if let original, original.workspace_id != workspace { throw WorkspaceFailure(message: "This task belongs to another workspace.") }
        if fields["priority"] as? String == "P0", original?.priority != "P0", !canSetP0 { throw WorkspaceFailure(message: "You don’t have permission to set P0.") }
        writing = true
        defer { writing = false }
        var payload = fields
        var query = [URLQueryItem(name: "workspace_id", value: "eq.\(workspace)")]
        if let original {
            query += [URLQueryItem(name: "id", value: "eq.\(original.id)"), URLQueryItem(name: "updated_at", value: "eq.\(original.updated_at)")]
            payload["updated_at"] = ISO8601DateFormatter().string(from: Date())
        } else {
            payload["id"] = UUID().uuidString.lowercased(); payload["workspace_id"] = workspace; payload["created_by"] = account.userID
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await account.workspaceRequest("tasks", query: original == nil ? [] : query, method: original == nil ? "POST" : "PATCH", body: body)
        let saved = try JSONDecoder().decode([WorkspaceTask].self, from: data)
        guard let task = saved.first else { throw WorkspaceFailure(message: "This task changed or your permissions were updated. Refresh before trying again.") }
        guard activeID == workspace else { return }
        tasks.removeAll { $0.id == task.id }; tasks.append(task)
        error = nil
        tasks.sort { ($0.priority, $0.due_at ?? "9999", $0.id) < ($1.priority, $1.due_at ?? "9999", $1.id) }
        recomputeAttention()
    }

    func delete(_ task: WorkspaceTask) async throws {
        guard !writing, canEdit(task) else { throw WorkspaceFailure(message: "You don’t have permission to delete this task.") }
        writing = true; defer { writing = false }
        let data = try await account.workspaceRequest("tasks", query: [URLQueryItem(name: "workspace_id", value: "eq.\(task.workspace_id)"), URLQueryItem(name: "id", value: "eq.\(task.id)"), URLQueryItem(name: "updated_at", value: "eq.\(task.updated_at)")], method: "DELETE")
        let removed = try JSONDecoder().decode([WorkspaceTask].self, from: data)
        guard !removed.isEmpty else { throw WorkspaceFailure(message: "This task changed or your permissions were updated. Refresh before deleting it.") }
        tasks.removeAll { $0.id == task.id }
        recomputeAttention()
    }

    func refreshAttention() async {
        guard let workspace = activeID, !writing else { return }
        await loadAttention(workspace: workspace, version: generation)
    }

    private func recomputeAttention() {
        guard let source = attentionSource else { return }
        attention = NativeLeadAttention.make(contacts: source.contacts, activities: source.activities, statuses: source.statuses, companies: source.companies, evidence: source.evidence, tasks: tasks)
    }

    private func loadAttention(workspace: String, version: UUID) async {
        let attentionVersion = UUID(); attentionGeneration = attentionVersion
        loadingLeads = true; leadError = nil
        do {
            let q = [URLQueryItem(name: "workspace_id", value: "eq.\(workspace)")]
            let contacts: [AttentionContact] = try await rows("crm_contacts", query: q, columns: "id,first_name,last_name,email,company_id,lead_status,is_active,attention_reopened_at,created_at")
            let activities: [AttentionActivity] = try await rows("crm_interactions", query: q, columns: "id,contact_id,occurred_at,created_at,channel,activity_kind,next_action")
            let statuses: [AttentionStatus] = try await rows("crm_lead_statuses", query: q, columns: "id,key,name,home_attention_mode")
            let companies: [NativeCategory] = try await rows("crm_companies", query: q, columns: "id,name")
            var evidence: [AttentionEvidence] = []; var cursor: String?
            while true {
                var body: [String: Any] = ["p_workspace_id": workspace, "p_after": NSNull()]
                if let cursor { body["p_after"] = cursor }
                let data = try await account.workspaceRequest("rpc/home_email_contact_evidence", method: "POST", body: JSONSerialization.data(withJSONObject: body))
                let page = try JSONDecoder().decode([AttentionEvidence].self, from: data)
                if page.isEmpty { break }
                guard page.last?.id != cursor else { throw WorkspaceFailure(message: "Unable to finish loading confirmed email history.") }
                evidence += page; cursor = page.last?.id
            }
            guard generation == version, activeID == workspace else { return }
            guard attentionGeneration == attentionVersion else { return }
            attentionSource = (contacts, activities, statuses, companies, evidence)
            recomputeAttention()
            loadingLeads = false
        } catch {
            guard generation == version else { return }
            guard attentionGeneration == attentionVersion else { return }
            attention = []; loadingLeads = false; leadError = "Couldn’t load relationship reminders: \(error.localizedDescription)"
        }
    }
    func loadPeople() async {
        guard let workspace = activeID, membership?.shoppingOnly != true, !writing else { return }
        let version = UUID(); peopleGeneration = version
        loadingPeople = true; peopleError = nil
        do {
            let q = [URLQueryItem(name: "workspace_id", value: "eq.\(workspace)")]
            let contacts: [NativePerson] = try await rows("crm_contacts", query: q, columns: "id,workspace_id,first_name,last_name,email,phone,linkedin_url,company_id,associated_deal_id,lead_status,is_active,updated_at")
            let companyRows: [NativeCategory] = try await rows("crm_companies", query: q, columns: "id,name")
            let dealRows: [NativeDealChoice] = try await rows("crm_deals", query: q, columns: "id,name")
            let statusRows: [AttentionStatus] = try await rows("crm_lead_statuses", query: q, columns: "id,key,name,home_attention_mode")
            let tagRows: [NativeCategory] = try await rows("crm_tags", query: q, columns: "id,name")
            guard peopleGeneration == version, activeID == workspace else { return }
            people = contacts.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            companies = companyRows.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            deals = dealRows.sorted { ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending }
            peopleStatuses = statusRows; peopleTags = tagRows.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            peopleLoadedWorkspace = workspace
            loadingPeople = false
        } catch {
            guard peopleGeneration == version else { return }
            loadingPeople = false; peopleError = error.localizedDescription
        }
    }

    func loadPerson(id: String, workspace: String) async throws {
        guard activeID == workspace else { throw CancellationError() }
        if peopleLoadedWorkspace != workspace {
            await loadPeople()
            if let peopleError { throw WorkspaceFailure(message: peopleError) }
        }
        let loaded: [NativePerson] = try await rows("crm_contacts", query: [URLQueryItem(name: "workspace_id", value: "eq.\(workspace)"), URLQueryItem(name: "id", value: "eq.\(id)")], columns: "id,workspace_id,first_name,last_name,email,phone,linkedin_url,company_id,associated_deal_id,lead_status,is_active,updated_at")
        guard activeID == workspace else { throw CancellationError() }
        guard let contact = loaded.first else {
            people.removeAll { $0.id == id }
            throw WorkspaceFailure(message: "This contact was removed or is no longer accessible.")
        }
        people.removeAll { $0.id == id }; people.append(contact)
        people.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func savePerson(_ original: NativePerson?, workspace: String, fields: [String: Any]) async throws -> NativePerson {
        guard canWriteCRM, activeID == workspace, original == nil || original?.workspace_id == workspace else { throw WorkspaceFailure(message: "This workspace is no longer editable. Refresh and try again.") }
        writing = true; defer { writing = false }
        var body = fields
        var q = [URLQueryItem(name: "workspace_id", value: "eq.\(workspace)")]
        if let original {
            q += [URLQueryItem(name: "id", value: "eq.\(original.id)"), URLQueryItem(name: "updated_at", value: "eq.\(original.updated_at)")]
            body["updated_at"] = ISO8601DateFormatter().string(from: Date())
            if fields["lead_status"] != nil {
                let requested = fields["lead_status"] as? String
                if requested != original.lead_status { body["attention_reopened_at"] = ISO8601DateFormatter().string(from: Date()) }
            }
        } else {
            body["id"] = UUID().uuidString.lowercased(); body["workspace_id"] = workspace; body["created_by"] = account.userID
        }
        let data = try await account.workspaceRequest("crm_contacts", query: original == nil ? [] : q, method: original == nil ? "POST" : "PATCH", body: JSONSerialization.data(withJSONObject: body))
        let contacts = try JSONDecoder().decode([NativePerson].self, from: data)
        guard let contact = contacts.first else { throw WorkspaceFailure(message: "This contact changed or your permissions were updated. Refresh before saving again.") }
        if activeID == workspace {
            people.removeAll { $0.id == contact.id }; people.append(contact)
            people.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return contact
    }

    func deletePerson(_ contact: NativePerson) async throws {
        guard canWriteCRM, activeID == contact.workspace_id else { throw WorkspaceFailure(message: "This workspace is no longer editable.") }
        writing = true; defer { writing = false }
        let data = try await account.workspaceRequest("crm_contacts", query: [URLQueryItem(name: "workspace_id", value: "eq.\(contact.workspace_id)"), URLQueryItem(name: "id", value: "eq.\(contact.id)"), URLQueryItem(name: "updated_at", value: "eq.\(contact.updated_at)")], method: "DELETE")
        guard !(try JSONDecoder().decode([NativePerson].self, from: data)).isEmpty else { throw WorkspaceFailure(message: "This contact changed or cannot be deleted. Refresh and try again.") }
        people.removeAll { $0.id == contact.id }; attention.removeAll { $0.id == contact.id }; attentionSource = nil
    }

    func contactActivities(_ contact: NativePerson) async throws -> [NativeContactActivity] {
        guard activeID == contact.workspace_id else { throw CancellationError() }
        let rows: [NativeContactActivity] = try await rows("crm_interactions", query: [URLQueryItem(name: "workspace_id", value: "eq.\(contact.workspace_id)"), URLQueryItem(name: "contact_id", value: "eq.\(contact.id)")], columns: "id,contact_id,occurred_at,created_at,channel,activity_kind,title,note,notes,next_action")
        return rows.sorted { ($0.date, $0.created_at, $0.id) > ($1.date, $1.created_at, $1.id) }
    }

    func contactTags(_ contact: NativePerson) async throws -> Set<String> {
        guard activeID == contact.workspace_id else { throw CancellationError() }
        let links: [NativeTagLink] = try await rows("crm_contact_tags", query: [URLQueryItem(name: "workspace_id", value: "eq.\(contact.workspace_id)"), URLQueryItem(name: "contact_id", value: "eq.\(contact.id)")], columns: "tag_id,contact_id", cursorField: "tag_id")
        return Set(links.map(\.tag_id))
    }

    func changeContactTag(_ contact: NativePerson, tag: String, adding: Bool) async throws {
        guard canWriteCRM, activeID == contact.workspace_id else { throw WorkspaceFailure(message: "This workspace is no longer editable.") }
        writing = true; defer { writing = false }
        _ = try await account.workspaceRequest("rpc/wrxs_bulk_lead_tags", method: "POST", body: JSONSerialization.data(withJSONObject: ["p_workspace": contact.workspace_id, "p_contacts": [contact.id], "p_tags": [tag], "p_mode": adding ? "add" : "remove"]))
    }

    func logContactActivity(_ contact: NativePerson, kind: String, channel: String, date: Date, note: String) async throws {
        guard canWriteCRM, activeID == contact.workspace_id else { throw WorkspaceFailure(message: "This workspace is no longer editable.") }
        guard date <= Date() else { throw WorkspaceFailure(message: "Activity cannot be in the future.") }
        writing = true; defer { writing = false }
        let body: [String: Any] = ["id": UUID().uuidString.lowercased(), "workspace_id": contact.workspace_id, "contact_id": contact.id,
                                  "company_id": contact.company_id.map { $0 as Any } ?? NSNull(), "created_by": account.userID,
                                  "occurred_at": ISO8601DateFormatter().string(from: date), "channel": channel, "activity_kind": kind,
                                  "note": note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? NSNull() : note as Any, "next_action": "none"]
        _ = try await account.workspaceRequest("crm_interactions", method: "POST", body: JSONSerialization.data(withJSONObject: body))
    }

    func scheduleContactFollowUp(_ contact: NativePerson, date: Date) async throws {
        guard canWriteCRM, activeID == contact.workspace_id else { throw WorkspaceFailure(message: "This workspace is no longer editable.") }
        writing = true; defer { writing = false; recomputeAttention() }
        let workspace = contact.workspace_id
        let all: [WorkspaceTask] = try await rows("tasks", query: [URLQueryItem(name: "workspace_id", value: "eq.\(workspace)")])
        let activities: [AttentionActivity] = try await rows("crm_interactions", query: [URLQueryItem(name: "workspace_id", value: "eq.\(workspace)"), URLQueryItem(name: "contact_id", value: "eq.\(contact.id)")], columns: "id,contact_id,occurred_at,created_at,channel,activity_kind,next_action")
        let reconnect = Set(activities.filter { $0.next_action == "reconnect" }.map(\.id))
        let existing = all.filter { $0.crm_contact_id == contact.id && $0.open && ($0.is_crm_follow_up == true || $0.crm_interaction_id.map { reconnect.contains($0) } == true) }.sorted { $0.id < $1.id }
        // Same stable UUID as the web scheduler, so retries and both clients reuse one reminder.
        var bytes = Array(SHA256.hash(data: Data("planup-follow-up:\(workspace):\(contact.id)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 15) | 128; bytes[8] = (bytes[8] & 63) | 128
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let stableID = "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20))"
        let previous = existing.first ?? all.first { $0.id == stableID }
        if let previous, previous.crm_contact_id != contact.id || (existing.isEmpty && previous.is_crm_follow_up != true) { throw WorkspaceFailure(message: "Follow-up conflict. Refresh before trying again.") }
        var fields: [String: Any] = ["due_at": WorkspaceDates.day(date) + "T00:00:00.000Z", "is_crm_follow_up": true]
        if previous == nil || existing.isEmpty { fields["status"] = "scheduled" }
        if previous == nil {
            fields.merge(["id": stableID, "workspace_id": workspace, "created_by": account.userID, "title": "Follow up: \(contact.name)", "priority": "P1", "crm_contact_id": contact.id, "crm_company_id": contact.company_id.map { $0 as Any } ?? NSNull(), "next_step": "Reconnect", "time_estimate_min": 5]) { _, new in new }
        }
        let saved = try await writeFollowUp(previous, workspace: workspace, fields: fields)
        tasks.removeAll { $0.id == saved.id }; tasks.append(saved)
        for extra in existing.dropFirst() {
            do {
                let archived = try await writeFollowUp(extra, workspace: workspace, fields: ["status": "archived"])
                tasks.removeAll { $0.id == archived.id }; tasks.append(archived)
            } catch { throw WorkspaceFailure(message: "The new date was saved, but an older reminder could not be archived. Refresh to review follow-ups. \(error.localizedDescription)") }
        }
        recomputeAttention()
    }

    private func writeFollowUp(_ original: WorkspaceTask?, workspace: String, fields: [String: Any]) async throws -> WorkspaceTask {
        var body = fields
        var q = [URLQueryItem(name: "workspace_id", value: "eq.\(workspace)")]
        if let original {
            q += [URLQueryItem(name: "id", value: "eq.\(original.id)"), URLQueryItem(name: "updated_at", value: "eq.\(original.updated_at)")]
            body["updated_at"] = ISO8601DateFormatter().string(from: Date())
        }
        let data = try await account.workspaceRequest("tasks", query: original == nil ? [] : q, method: original == nil ? "POST" : "PATCH", body: JSONSerialization.data(withJSONObject: body))
        guard let saved = try JSONDecoder().decode([WorkspaceTask].self, from: data).first else { throw WorkspaceFailure(message: "This reminder changed or cannot be edited. Refresh and try again.") }
        return saved
    }

}
