import Foundation

struct NativeWorkspace: Decodable, Identifiable {
    let id: String
    let name: String
    let created_by: String
}

struct NativeMembership: Decodable {
    let workspace_id: String
    let role: String
    let only_shopping: Bool?
    let shopping_only: Bool?
    let can_create_tasks: Bool?
    let can_edit_others_tasks: Bool?
    let can_set_priority_p0: Bool?
    let can_add_shopping: Bool?
    let can_check_shopping: Bool?
    let can_write_shopping: Bool?
    var shoppingOnly: Bool { only_shopping == true || shopping_only == true }
    var admin: Bool { ["owner", "admin"].contains(role) }
    var writable: Bool { !shoppingOnly && ["owner", "admin", "contributor"].contains(role) }
    var canCreate: Bool { writable && (admin || can_create_tasks == true) }
}

struct NativeCategory: Decodable, Identifiable {
    let id: String
    let name: String
}

struct WorkspaceTask: Decodable, Identifiable {
    let id: String
    let workspace_id: String
    let title: String
    let description: String?
    let status: String
    let priority: String
    let next_step: String?
    let time_estimate_min: Int?
    let due_at: String?
    let waiting_for: String?
    let energy_level: String?
    let category_id: String?
    let assigned_to: String?
    let created_by: String
    let updated_at: String
    let crm_contact_id: String?
    let crm_interaction_id: String?
    let is_crm_follow_up: Bool?
    var dueDay: String? { due_at.map { String($0.prefix(10)) } }
    var open: Bool { !["done", "archived"].contains(status) }
    static let statuses = ["inbox", "next", "waiting", "scheduled", "done"]
    static func label(_ status: String) -> String { status == "next" ? "Next actions" : status.capitalized }
}

enum WorkspaceDates {
    static func day(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
    static func date(_ day: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: String(day.prefix(10)))
    }
    static func instant(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

struct WorkspaceFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
