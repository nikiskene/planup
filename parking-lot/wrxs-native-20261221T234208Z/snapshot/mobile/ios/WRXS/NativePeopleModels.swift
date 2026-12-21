import Foundation

struct NativePerson: Decodable, Identifiable {
    let id: String
    let workspace_id: String
    let first_name: String?
    let last_name: String?
    let email: String?
    let phone: String?
    let linkedin_url: String?
    let company_id: String?
    let associated_deal_id: String?
    let lead_status: String?
    let is_active: Bool
    let updated_at: String
    var name: String {
        let full = [first_name, last_name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return full.isEmpty ? email ?? "Unnamed person" : full
    }
}
struct NativeDealChoice: Decodable, Identifiable { let id: String; let name: String? }
struct NativeTagLink: Decodable { let tag_id: String; let contact_id: String }
struct NativeContactActivity: Decodable, Identifiable {
    let id: String
    let contact_id: String
    let occurred_at: String?
    let created_at: String
    let channel: String?
    let activity_kind: String?
    let title: String?
    let note: String?
    let notes: String?
    let next_action: String?
    var date: String { occurred_at ?? created_at }
}
struct NativeContactRoute: Identifiable { let id: String; let workspace: String }

// Contact actions open system apps only; they never send automatically or count as contact.
enum PersonLinks {
    static func email(_ value: String?) -> URL? {
        guard let value, !value.isEmpty, !value.contains("\n"), !value.contains("\r") else { return nil }
        var components = URLComponents(); components.scheme = "mailto"; components.path = value
        return components.url
    }
    static func phone(_ value: String?, sms: Bool = false) -> URL? {
        guard let value else { return nil }
        let clean = value.filter { $0.isNumber || $0 == "+" }
        return clean.isEmpty ? nil : URL(string: "\(sms ? "sms" : "tel"):\(clean)")
    }
    static func web(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }
}
