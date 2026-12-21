import Foundation
import Combine
import Security
import WebKit

@MainActor
final class AccountSession: ObservableObject {
    @Published private(set) var session: String?
    @Published private(set) var restoring = true
    @Published private(set) var busy = false
    @Published var error: String?
    @Published var notice: String?
    private var restored = false
    private var tokenRefresh: Task<String, Error>?
    private let keychainService = "cc.wrxs.app.account"
    private let keychainAccount = "supabase-session"

    var email: String { user?["email"] as? String ?? "" }
    var userID: String { user?["id"] as? String ?? "" }
    private var user: [String: Any]? { Self.object(session)?["user"] as? [String: Any] }
    private static func object(_ value: String?) -> [String: Any]? {
        guard let value, let data = value.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func restore() async {
        guard !restored else { return }
        restored = true
        defer { restoring = false }
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let saved = String(data: data, encoding: .utf8),
              let token = Self.object(saved)?["refresh_token"] as? String else { return }
        do {
            let response = try await request("token?grant_type=refresh_token", body: ["refresh_token": token])
            try save(response)
        } catch {
            // Keep the saved credential on transient network failures so reopening can retry.
            self.error = "Unable to restore your account. Check your connection and sign in again."
        }
    }

    func signIn(email: String, password: String) async {
        guard !busy else { return }
        busy = true; error = nil; notice = nil
        defer { busy = false }
        do {
            let response = try await request("token?grant_type=password", body: ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password])
            try save(response)
        } catch { self.error = error.localizedDescription }
    }

    func resetPassword(email: String) async {
        guard !busy else { return }
        busy = true; error = nil; notice = nil
        defer { busy = false }
        do {
            _ = try await request("recover?redirect_to=https%3A%2F%2Fwrxs.cc%2Fauth%2Freset-password", body: ["email": email.trimmingCharacters(in: .whitespacesAndNewlines)])
            notice = "If this address has an account, a password reset link will arrive by email."
        } catch { self.error = error.localizedDescription }
    }

    func signOut() async {
        let token = Self.object(session)?["access_token"] as? String
        session = nil
        SecItemDelete(keychainQuery as CFDictionary)
        // Clear local access immediately, even offline. Revoke this session remotely when reachable.
        if let token { _ = try? await request("logout?scope=local", body: [:], token: token) }
    }

    func receiveWebSession(_ value: String) {
        guard let object = Self.object(value), let incoming = object["user"] as? [String: Any],
              incoming["id"] as? String == userID else { return }
        guard value != session else { return }
        do { try save(Data(value.utf8)) } catch { self.error = error.localizedDescription }
    }

    // Native workspace requests always use the current user's bearer token and database RLS.
    func workspaceRequest(_ path: String, query: [URLQueryItem] = [], method: String = "GET", body: Data? = nil, servicePath: String = "rest/v1/") async throws -> Data {
        let identity = userID
        for attempt in 0...1 {
            let token = try await accessToken(forceRefresh: attempt == 1)
            guard !identity.isEmpty, userID == identity else { throw AccountError(message: "Please sign in again.") }
            var components = URLComponents(url: ServiceConfiguration.url.appendingPathComponent(servicePath + path), resolvingAgainstBaseURL: false)!
            components.queryItems = query.isEmpty ? nil : query
            var request = URLRequest(url: components.url!)
            request.httpMethod = method; request.httpBody = body; request.timeoutInterval = 30
            request.setValue(ServiceConfiguration.publicKey, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if method != "GET", servicePath == "rest/v1/" { request.setValue("return=representation", forHTTPHeaderField: "Prefer") }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard userID == identity else { throw CancellationError() }
            guard let http = response as? HTTPURLResponse else { throw AccountError(message: "Unable to reach WRXS.") }
            if http.statusCode == 401, attempt == 0 { continue }
            guard (200..<300).contains(http.statusCode) else {
                let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let messages = ["campaign_not_found": "Campaign not found in your account.", "campaigns_disabled": "Campaigns are not enabled yet.", "workspace_access_required": "Campaign analytics requires workspace write access.", "outcome_requires_send": "Record outcomes only after a recipient has a submitted send.", "invalid_outcome": "Choose a valid recipient outcome."]
                let code = object?["error"] as? String ?? ""
                let pipelineMessages = ["nothing_to_review": "This send no longer needs review. Refresh the delivery history.", "unknown_send_cannot_retry": "This send cannot be retried safely. Verify Sent Items or stop follow-ups.", "invalid_resolution": "The recipient state changed. Refresh delivery evidence.", "pipeline_stale": "This lead moved while the board was open. Refresh before trying again.", "invalid_pipeline": "Check stage names, transitions and email start/destination rules.", "pipeline_email_identity_locked": "Existing email rules must retain their IDs and order after launch. Append new rules at the end.", "pending_campaign_send": "A send is pending or uncertain. Resolve it in delivery review before changing this campaign.", "campaign_structure_locked": "After launch, preserve the mailbox, campaign type and existing email allocation.", "pause_before_editing": "Pause the campaign before editing it.", "campaign_archived": "Restore the campaign before changing its pipeline."]
                let message = messages[code] ?? pipelineMessages[code] ?? (object?["message"] as? String)
                throw AccountError(message: http.statusCode == 403 ? "Your workspace permissions do not allow this action." : message ?? "Unable to load or save workspace data. Please try again.")
            }
            return data
        }
        throw AccountError(message: "Your session has expired. Please sign out and sign in again.")
    }

    private func accessToken(forceRefresh: Bool) async throws -> String {
        guard let object = Self.object(session), let token = object["access_token"] as? String else {
            throw AccountError(message: "Please sign in again.")
        }
        if !forceRefresh, let expires = object["expires_at"] as? Double, expires > Date().timeIntervalSince1970 + 60 { return token }
        if let tokenRefresh { return try await tokenRefresh.value }
        guard let refresh = object["refresh_token"] as? String else { throw AccountError(message: "Please sign in again.") }
        let identity = userID
        let task = Task { @MainActor in
            let data = try await self.request("token?grant_type=refresh_token", body: ["refresh_token": refresh])
            guard self.userID == identity, !identity.isEmpty else { throw CancellationError() }
            try self.save(data)
            guard let current = Self.object(self.session)?["access_token"] as? String else { throw CancellationError() }
            return current
        }
        tokenRefresh = task
        defer { tokenRefresh = nil }
        return try await task.value
    }

    private func save(_ data: Data) throws {
        guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["access_token"] is String,
              object["refresh_token"] is String,
              let user = object["user"] as? [String: Any], user["id"] is String else {
            throw AccountError(message: "The account service returned an incomplete session. Please sign in again.")
        }
        if object["expires_at"] == nil, let lifetime = object["expires_in"] as? Double {
            object["expires_at"] = Int(Date().timeIntervalSince1970 + lifetime)
        }
        let savedData = try JSONSerialization.data(withJSONObject: object)
        guard let value = String(data: savedData, encoding: .utf8) else {
            throw AccountError(message: "Unable to read your account session.")
        }
        let status = SecItemUpdate(keychainQuery as CFDictionary, [kSecValueData as String: savedData] as CFDictionary)
        if status == errSecItemNotFound {
            var item = keychainQuery
            item[kSecValueData as String] = savedData
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw AccountError(message: "Unable to save your account securely on this device.") }
        } else if status != errSecSuccess { throw AccountError(message: "Unable to update your saved account.") }
        session = value
    }

    private var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService, kSecAttrAccount as String: keychainAccount]
    }

    private func request(_ path: String, body: [String: String], token: String? = nil) async throws -> Data {
        let url = URL(string: "\(ServiceConfiguration.url.absoluteString)/auth/v1/\(path)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(ServiceConfiguration.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw AccountError(message: "Unable to reach WRXS.") }
        guard (200..<300).contains(response.statusCode) else {
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = object?["msg"] as? String ?? object?["error_description"] as? String ?? object?["message"] as? String
            throw AccountError(message: message ?? "Unable to sign in. Please try again.")
        }
        return data
    }
}

private struct AccountError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
