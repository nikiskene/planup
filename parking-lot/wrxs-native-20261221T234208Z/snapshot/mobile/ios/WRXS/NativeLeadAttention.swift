import Foundation

struct AttentionContact: Decodable, Identifiable {
    let id: String
    let first_name: String?
    let last_name: String?
    let email: String?
    let company_id: String?
    let lead_status: String?
    let is_active: Bool
    let attention_reopened_at: String?
    let created_at: String
}
struct AttentionActivity: Decodable, Identifiable {
    let id: String
    let contact_id: String
    let occurred_at: String
    let created_at: String
    let channel: String
    let activity_kind: String?
    let next_action: String?
}
struct AttentionStatus: Decodable {
    let id: String
    let key: String
    let name: String
    let home_attention_mode: String?
}
struct AttentionEvidence: Decodable {
    let id: String
    let contact_id: String?
    let interaction_id: String?
}
struct NativeLeadAttention: Identifiable {
    let id: String
    let name: String
    let company: String?
    let status: String
    let reason: String
    let lastContact: String?
    let age: Int
    let due: String?
    let created: String
    var rank: Int { ["follow_up", "reconnect", "never", "missing_date", "classify"].firstIndex(of: reason) ?? 5 }
    var explanation: String {
        switch reason {
        case "follow_up": due.map { String($0.prefix(10)) < WorkspaceDates.day() ? "Follow-up overdue · \(String($0.prefix(10)))" : "Follow-up due today" } ?? "Follow-up due"
        case "reconnect": "No contact for \(age) days"
        case "never": "No contact recorded"
        case "missing_date": "Needs a follow-up date"
        default: "Relationship status needs a Home rule"
        }
    }
    static func make(contacts: [AttentionContact], activities: [AttentionActivity], statuses: [AttentionStatus], companies: [NativeCategory], evidence: [AttentionEvidence], tasks: [WorkspaceTask]) -> [Self] {
        let now = Date(); let today = WorkspaceDates.day(now)
        let statusMap = Dictionary(statuses.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let companyMap = Dictionary(companies.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let activityMap = Dictionary(activities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let historyMap = Dictionary(grouping: activities, by: \.contact_id)
        let followMap = Dictionary(grouping: tasks.filter { task in
            guard task.open, let contact = task.crm_contact_id else { return false }
            let origin = task.crm_interaction_id.flatMap { activityMap[$0] }
            return task.is_crm_follow_up == true || (origin?.contact_id == contact && origin?.next_action == "reconnect")
        }, by: { $0.crm_contact_id! })
        let confirmed = Set(evidence.compactMap { row -> String? in
            guard let contact = row.contact_id, let interaction = row.interaction_id else { return nil }
            return contact + ":" + interaction
        })
        var result: [Self] = []
        for contact in contacts {
            let status = contact.lead_status.flatMap { statusMap[$0] }
            let mode: String?
            if contact.lead_status != nil && status == nil { mode = nil }
            else if status?.key == "bad_timing" { mode = "deferred" }
            else if status == nil || ["in_progress", "connected"].contains(status!.key) { mode = "normal" }
            else { mode = status?.home_attention_mode }
            let history = (historyMap[contact.id] ?? []).sorted {
                ($0.occurred_at, $0.created_at, $0.id) > ($1.occurred_at, $1.created_at, $1.id)
            }
            let decision = history.first { ["disconnect", "reconnect"].contains($0.next_action ?? "") && (WorkspaceDates.instant($0.occurred_at) ?? .distantFuture) <= now }
            if mode == "excluded" { continue }
            if let decision, decision.next_action == "disconnect", contact.attention_reopened_at == nil || decision.created_at > contact.attention_reopened_at! { continue }
            let last = history.first { activity in
                (WorkspaceDates.instant(activity.occurred_at) ?? .distantFuture) <= now &&
                (activity.activity_kind == "contact" || (activity.activity_kind == nil && activity.channel == "email" && confirmed.contains(contact.id + ":" + activity.id)))
            }
            let followups = (followMap[contact.id] ?? []).sorted { ($0.due_at ?? "9999", $0.id) < ($1.due_at ?? "9999", $1.id) }
            let due = followups.first { ($0.dueDay ?? "9999") <= today }?.dueDay
            let future = followups.contains { ($0.dueDay ?? "") > today }
            let age = last.flatMap { WorkspaceDates.instant($0.occurred_at) }.map {
                Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: $0), to: Calendar.current.startOfDay(for: now)).day ?? 0
            } ?? 0
            let reason: String
            if mode == nil { reason = "classify" }
            else if due != nil { reason = "follow_up" }
            else if future { continue }
            else if mode == "deferred" { reason = "missing_date" }
            else if !contact.is_active { continue }
            else if last == nil { reason = "never" }
            else if age >= 30 { reason = "reconnect" }
            else { continue }
            let fullName = [contact.first_name, contact.last_name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            result.append(Self(id: contact.id, name: fullName.isEmpty ? contact.email ?? "Unnamed person" : fullName,
                               company: contact.company_id.flatMap { companyMap[$0] }, status: status?.name ?? "No status", reason: reason,
                               lastContact: last.map { String($0.occurred_at.prefix(10)) + " · " + $0.channel }, age: age,
                               due: followups.first?.due_at, created: contact.created_at))
        }
        return result.sorted { ($0.rank, $0.rank == 0 ? $0.due ?? "" : "", -$0.age, $0.created, $0.id) < ($1.rank, $1.rank == 0 ? $1.due ?? "" : "", -$1.age, $1.created, $1.id) }
    }
}
