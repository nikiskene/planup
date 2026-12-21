import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var account: AccountSession
    @State private var email = ""
    @State private var password = ""
    @State private var resetting = false
    @State private var localMeetings = false
    @FocusState private var focus: Field?
    private enum Field: Hashable { case email, password }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(red: 0.035, green: 0.055, blue: 0.12)
                AsyncImage(url: URL(string: "https://zvdraynveyfktpfmoetv.supabase.co/storage/v1/object/public/Assets/wrxsfemale.png")) { image in
                    image.resizable().scaledToFill()
                } placeholder: { Color.clear }
                .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        Text("wrxs.").font(.system(size: 52, weight: .black, design: .rounded)).tracking(-3)
                            .accessibilityLabel("WRXS")
                        VStack(alignment: .leading, spacing: 12) {
                            Text("A LITTLE ORDER. A CLEARER DAY.").font(.caption.weight(.semibold)).tracking(2).foregroundStyle(.white.opacity(0.7))
                            Text(resetting ? "Find your way back." : "Make room for\nwhat matters.")
                                .font(.system(size: 38, weight: .semibold)).tracking(-1)
                            Text(resetting ? "We’ll email you a link to reset your password." : "Your tasks, relationships and next steps, together.")
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        VStack(alignment: .leading, spacing: 18) {
                            Text(resetting ? "Reset your password" : "Welcome back").font(.title2.weight(.semibold))
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Email").font(.subheadline.weight(.medium))
                                TextField("you@company.com", text: $email)
                                    .textContentType(.username).keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .focused($focus, equals: .email).submitLabel(resetting ? .send : .next)
                                    .onSubmit { if resetting { submit() } else { focus = .password } }
                                    .modifier(SignInField())
                            }
                            if !resetting {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Password").font(.subheadline.weight(.medium))
                                    SecureField("Your password", text: $password).textContentType(.password)
                                        .focused($focus, equals: .password).submitLabel(.go)
                                        .onSubmit(submit).modifier(SignInField())
                                }
                            }
                            if let error = account.error { Text(error).font(.subheadline).foregroundStyle(Color(red: 1, green: 0.72, blue: 0.7)).accessibilityAddTraits(.updatesFrequently) }
                            if let notice = account.notice { Text(notice).font(.subheadline).foregroundStyle(.white.opacity(0.85)) }
                            Button(action: submit) {
                                HStack {
                                    Spacer()
                                    if account.busy { ProgressView().tint(.white) }
                                    Text(account.busy ? "Please wait…" : resetting ? "Send reset link" : "Log in").fontWeight(.semibold)
                                    Spacer()
                                }.padding(.vertical, 15).background(.blue, in: RoundedRectangle(cornerRadius: 14))
                            }.disabled(account.busy || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!resetting && password.isEmpty))
                            Button(resetting ? "Back to log in" : "Forgot password?") {
                                resetting.toggle(); account.error = nil; account.notice = nil
                            }.font(.subheadline).disabled(account.busy)
                        }
                        .padding(24).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 24))
                        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.18)))
                        Button { localMeetings = true } label: { Label("Open on-device meetings", systemImage: "waveform") }
                            .font(.subheadline)
                        HStack(spacing: 20) {
                            Link("Privacy", destination: URL(string: "https://wrxs.cc/privacy")!)
                            Link("Terms", destination: URL(string: "https://wrxs.cc/terms")!)
                            Link("Support", destination: URL(string: "mailto:wrxs@iacy.com")!)
                        }.font(.caption).foregroundStyle(.white.opacity(0.7))
                    }.frame(maxWidth: 430).padding(.horizontal, 24).padding(.vertical, 45).frame(maxWidth: .infinity)
                }.scrollDismissesKeyboard(.interactively)
            }.foregroundStyle(.white).tint(.white)
        }
        .ignoresSafeArea(edges: [.top, .bottom])
        .preferredColorScheme(.dark)
        .sheet(isPresented: $localMeetings) {
            VStack(spacing: 0) {
                HStack { Spacer(); Button("Done") { localMeetings = false }.padding() }
                MeetingsView()
            }.preferredColorScheme(nil)
        }
    }

    private func submit() {
        guard !account.busy, !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              resetting || !password.isEmpty else { return }
        focus = nil
        Task {
            if resetting { await account.resetPassword(email: email) }
            else { await account.signIn(email: email, password: password); password = "" }
        }
    }
}

private struct SignInField: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(14).background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.25)))
    }
}

struct AccountView: View {
    @EnvironmentObject private var account: AccountSession
    @EnvironmentObject private var meetings: MeetingStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingSignOut = false
    var body: some View {
        NavigationStack {
            List {
                Section("Signed in") { Label(account.email, systemImage: "person.crop.circle") }
                Section {
                    Text("Meetings are saved on this device. Signing out keeps those recordings here; anyone using this device can still open them.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Sign out", role: .destructive) { confirmingSignOut = true }
                        .disabled(meetings.activeID != nil)
                    if meetings.activeID != nil { Text("Finish your recording before signing out.").font(.caption) }
                }
                Section {
                    Link("Privacy", destination: URL(string: "https://wrxs.cc/privacy")!)
                    Link("Terms", destination: URL(string: "https://wrxs.cc/terms")!)
                    Link("Contact support", destination: URL(string: "mailto:wrxs@iacy.com")!)
                }
            }.navigationTitle("Account")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .confirmationDialog("Sign out of WRXS?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                    Button("Sign out", role: .destructive) { Task { dismiss(); await account.signOut() } }
                } message: { Text("Your on-device meetings will remain available.") }
        }
    }
}
