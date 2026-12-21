import Foundation

struct NativeSettingsWorkspace: Decodable {
    let id: String
    let name: String
    let photo_url: String?
    let updated_at: String
}

struct NativeSettingsProfile: Decodable, Identifiable {
    let id: String
    let full_name: String?
    let email: String?
    let updated_at: String
}

struct NativeSettingsMember: Decodable, Identifiable {
    let user_id: String
    let workspace_id: String
    let role: String
    let updated_at: String
    let only_shopping: Bool?
    let shopping_only: Bool?
    let can_create_tasks: Bool?
    let can_assign_tasks: Bool?
    let can_edit_others_tasks: Bool?
    let can_set_priority_p0: Bool?
    let can_manage_members: Bool?
    let can_manage_dues: Bool?
    let can_manage_bookings: Bool?
    let can_add_shopping: Bool?
    let can_check_shopping: Bool?
    let can_write_shopping: Bool?
    var id: String { user_id }
    var shoppingOnly: Bool { only_shopping == true || shopping_only == true }
    var admin: Bool { ["owner", "admin"].contains(role) }
    var manager: Bool { !shoppingOnly && (admin || (role == "contributor" && can_manage_members == true)) }
    var flags: [String: Bool] {
        ["can_create_tasks": can_create_tasks == true, "can_assign_tasks": can_assign_tasks == true,
         "can_edit_others_tasks": can_edit_others_tasks == true, "can_set_priority_p0": can_set_priority_p0 == true,
         "can_manage_members": can_manage_members == true, "can_manage_dues": can_manage_dues == true,
         "can_manage_bookings": can_manage_bookings == true, "can_add_shopping": can_add_shopping == true,
         "can_check_shopping": can_check_shopping == true, "can_write_shopping": can_write_shopping == true]
    }
}

enum NativeSettingsCatalog: String, CaseIterable, Identifiable {
    case categories, tags, statuses
    var id: String { rawValue }
    var title: String {
        switch self { case .categories: "Categories"; case .tags: "Lead tags"; case .statuses: "Relationship statuses" }
    }
    var table: String {
        switch self { case .categories: "categories"; case .tags: "crm_tags"; case .statuses: "crm_lead_statuses" }
    }
    var symbol: String {
        switch self { case .categories: "folder"; case .tags: "tag"; case .statuses: "person.crop.circle.badge.checkmark" }
    }
}

struct NativeSettingsEntry: Decodable, Identifiable {
    let id: String
    let workspace_id: String
    let name: String
    let is_system: Bool?
    let key: String?
    let home_attention_mode: String?
    let updated_at: String?
    let sort_order: Int?
    var attentionLabel: String {
        if key == "bad_timing" { return "Deferred" }
        if key == "in_progress" || key == "connected" { return "Normal" }
        return home_attention_mode?.capitalized ?? "Needs classification"
    }
}

struct NativeSettingsPermission: Identifiable {
    let id: String
    let title: String
    static let tasks: [Self] = [
        .init(id: "can_create_tasks", title: "Create tasks"), .init(id: "can_assign_tasks", title: "Assign tasks"),
        .init(id: "can_edit_others_tasks", title: "Edit other people’s tasks"), .init(id: "can_set_priority_p0", title: "Set priority P0")
    ]
    static let management: [Self] = [
        .init(id: "can_manage_members", title: "Manage members and categories"),
        .init(id: "can_manage_dues", title: "Manage dues"), .init(id: "can_manage_bookings", title: "Manage bookings")
    ]
    static let shopping: [Self] = [
        .init(id: "can_add_shopping", title: "Add shopping items"), .init(id: "can_check_shopping", title: "Check shopping items"),
        .init(id: "can_write_shopping", title: "Manage shopping lists and items")
    ]
}
