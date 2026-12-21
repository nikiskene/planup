import SwiftUI
import WebKit

@main
struct WRXSApp: App {
    @StateObject private var account = AccountSession()
    @StateObject private var meetings: MeetingStore
    init() {
        let store = MeetingStore()
        #if DEBUG
        DebugFixtures.seed(store)
        #endif
        _meetings = StateObject(wrappedValue: store)
    }
    var body: some Scene {
        WindowGroup {
            Group {
                if account.restoring {
                    ZStack {
                        Color(red: 0.035, green: 0.055, blue: 0.12).ignoresSafeArea()
                        VStack(spacing: 20) {
                            Text("wrxs.").font(.system(size: 48, weight: .black, design: .rounded)).tracking(-3)
                            ProgressView("Opening your workspace…")
                        }.foregroundStyle(.white).tint(.white)
                    }
                } else if account.session != nil {
                    RootView(account: account).id(account.userID)
                } else {
                    SignInView()
                }
            }.environmentObject(account).environmentObject(meetings).tint(.indigo)
                .task { await account.restore() }
                .alert("WRXS", isPresented: Binding(get: { meetings.error != nil }, set: { if !$0 { meetings.error = nil } })) {
                    Button("OK") { meetings.error = nil }
                } message: { Text(meetings.error ?? "") }
        }
    }
}

enum AppTab: String, CaseIterable {
    case today = "Today", tasks = "Tasks", people = "People", results = "Results", meetings = "Meetings"
    var symbol: String {
        switch self {
        case .today: "sun.max"
        case .tasks: "checkmark.circle"
        case .people: "person.2"
        case .results: "chart.bar.xaxis"
        case .meetings: "waveform"
        }
    }
    var path: String {
        switch self {
        case .today: "/inbox"
        case .tasks: "/tasks"
        case .people: "/crm/contacts"
        case .results: "/crm/analytics"
        case .meetings: "/inbox"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var meetings: MeetingStore
    @EnvironmentObject private var account: AccountSession
    @StateObject private var workspace: NativeWorkspaceStore
    @StateObject private var results: NativeResultsStore
    @State private var websiteStore = WKWebsiteDataStore.nonPersistent()
    @State private var showAccount = false
    @State private var showNotes = false
    @State private var showShopping = false
    @State private var showSettings = false
    @State private var showCampaigns = false
    @State private var shortcut: WorkspaceShortcut?
    @State private var contactRoute: NativeContactRoute?
    @State private var tab: AppTab = ProcessInfo.processInfo.arguments.contains("--meetings") || ProcessInfo.processInfo.arguments.contains("--duo-fixture") ? .meetings : .today

    init(account: AccountSession) {
        _workspace = StateObject(wrappedValue: NativeWorkspaceStore(account: account))
        _results = StateObject(wrappedValue: NativeResultsStore(account: account))
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("wrxs.").font(.system(size: 28, weight: .black, design: .rounded)).tracking(-1.5)
                Spacer()
                Menu {
                    ForEach(workspace.workspaces) { item in
                        Button {
                            Task { await workspace.select(item.id) }
                        } label: {
                            if item.id == workspace.activeID { Label(item.name, systemImage: "checkmark") }
                            else { Text(item.name) }
                        }
                    }
                    Button("Refresh workspaces", systemImage: "arrow.clockwise") { Task { await workspace.start() } }
                } label: {
                    Label(workspace.activeWorkspace?.name ?? "Workspace", systemImage: "chevron.down")
                        .font(.subheadline).lineLimit(1)
                }.disabled(workspace.writing || workspace.discovering || results.writing)
                Menu {
                    Button("Shopping list", systemImage: "cart") { showShopping = true }.disabled(workspace.activeID == nil)
                    Button("Notes", systemImage: "note.text") { showNotes = true }.disabled(workspace.activeID == nil || workspace.membership?.shoppingOnly == true)
                    Button("Campaigns", systemImage: "paperplane") { showCampaigns = true }.disabled(workspace.activeID == nil || workspace.membership?.writable != true)
                    Button("Workspace settings", systemImage: "gear") { showSettings = true }.disabled(workspace.activeID == nil || workspace.membership?.shoppingOnly == true)
                    Divider()
                    Button("Account", systemImage: "person.crop.circle") { showAccount = true }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .accessibilityLabel("Workspace menu")
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            ZStack {
                if tab == .today || tab == .tasks {
                    NativeTaskScreens(store: workspace, today: tab == .today) { id in openContact(id) }
                        .id(tab)
                }
                if tab == .people { NativePeopleView(store: workspace) { openContact($0) } }
                if tab == .results { NativeResultsView(workspace: workspace, results: results) { openContact($0) } }
                MeetingsView().opacity(tab == .meetings ? 1 : 0).allowsHitTesting(tab == .meetings)
                    .accessibilityHidden(tab != .meetings)
            }
            if meetings.activeID != nil && tab != .meetings {
                Button { tab = .meetings } label: {
                    HStack { Image(systemName: "record.circle.fill"); Text(meetings.paused ? "Recording paused" : "Recording meeting"); Spacer(); Text(timestamp(meetings.elapsed)).monospacedDigit() }
                        .font(.subheadline.weight(.semibold)).padding(12).background(.red.opacity(0.08))
                }.tint(.red)
            }
            Divider()
            WorkNavigationDock(tab: $tab, paired: false) { tab = $0 }
        }
        .sheet(isPresented: $showAccount) { AccountView() }
        .sheet(isPresented: $showCampaigns) {
            if let workspaceID = workspace.activeID { NativeCampaignsView(account: account, workspaceID: workspaceID, websiteStore: websiteStore) }
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            Task { await workspace.start(); await workspace.loadPeople() }
        }) {
            if let workspaceID = workspace.activeID {
                NativeWorkspaceSettingsView(account: account, workspace: workspace, workspaceID: workspaceID, websiteStore: websiteStore)
            }
        }
        .sheet(isPresented: $showShopping) {
            if let workspaceID = workspace.activeID {
                NativeShoppingView(account: account, workspace: workspace, workspaceID: workspaceID)
            }
        }
        .sheet(isPresented: $showNotes) {
            if let workspaceID = workspace.activeID {
                NativeNotesView(account: account, workspace: workspace, workspaceID: workspaceID)
            }
        }
        .sheet(item: $contactRoute) { NativeContactDetail(store: workspace, route: $0) }
        .sheet(item: $shortcut, onDismiss: { Task { if !workspace.writing { await workspace.start() } } }) { route in
            NativeWorkspaceShortcut(account: account, store: websiteStore, workspaceID: workspace.activeID, route: route)
        }
        .task { await workspace.start() }
        .onChange(of: workspace.activeID) { _, id in results.selectWorkspace(id) }
    }
    private func openContact(_ id: String) {
        guard let activeID = workspace.activeID else { return }
        contactRoute = NativeContactRoute(id: id, workspace: activeID)
    }
    private func openShortcut(_ title: String, _ path: String) { shortcut = WorkspaceShortcut(title: title, path: path) }
}

struct WorkspaceShortcut: Identifiable {
    let id = UUID()
    let title: String
    let path: String
}

struct NativeWorkspaceShortcut: View {
    @EnvironmentObject private var account: AccountSession
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser: WorkspaceBrowser
    let workspaceID: String?
    let route: WorkspaceShortcut
    init(account: AccountSession, store: WKWebsiteDataStore, workspaceID: String?, route: WorkspaceShortcut) {
        _browser = StateObject(wrappedValue: WorkspaceBrowser(account: account, store: store))
        self.workspaceID = workspaceID; self.route = route
    }
    var body: some View {
        NavigationStack {
            WorkspaceWebView(browser: browser)
                .overlay {
                    if let error = browser.error {
                        ContentUnavailableView { Label("Workspace unavailable", systemImage: "wifi.slash") }
                        description: { Text(error) }
                        actions: { Button("Try again") { browser.reload() } }.background(.background)
                    }
                }
                .navigationTitle(route.title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) { Button { browser.goBack() } label: { Image(systemName: "chevron.left") }.disabled(!browser.canGoBack) }
                }
                .task { browser.updateContext(account: account, workspaceID: workspaceID); browser.open(route.path) }
                .onChange(of: account.session) { _, _ in browser.updateContext(account: account, workspaceID: workspaceID) }
                .sheet(item: $browser.download) { ShareSheet(items: [$0.url]) }
        }
    }
}
