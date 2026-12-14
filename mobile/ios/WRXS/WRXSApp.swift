import SwiftUI

@main
struct WRXSApp: App {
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
            RootView().environmentObject(meetings).tint(.indigo)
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
    @StateObject private var web = WorkspaceBrowser()
    @StateObject private var companion = WorkspaceBrowser()
    @State private var companionChoice = DeskCompanion.notes
    @State private var isPaired = false
    @State private var tab: AppTab = ProcessInfo.processInfo.arguments.contains("--meetings") || ProcessInfo.processInfo.arguments.contains("--duo-fixture") ? .meetings : .today

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                VStack(spacing: 0) {
                    HStack {
                        Text("wrxs.").font(.system(size: 28, weight: .black, design: .rounded)).tracking(-1.5)
                        Spacer()
                        if web.loading { ProgressView().controlSize(.small) }
                        Button { web.goBack() } label: { Image(systemName: "chevron.left") }.disabled(!web.canGoBack)
                            .accessibilityLabel("Back")
                        Menu {
                            Button("Shopping list", systemImage: "cart") { web.open("/shopping") }
                            Button("Notes", systemImage: "note.text") { web.open("/notes") }
                            Button("Campaigns", systemImage: "paperplane") { web.open("/crm/campaigns") }
                            Button("Settings", systemImage: "gear") { web.open("/settings") }
                            Button("Reload", systemImage: "arrow.clockwise") { web.reload() }
                        } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                        .accessibilityLabel("Workspace menu")
                    }.padding(.horizontal, 20).padding(.vertical, 12)
                    Divider()
                    WorkspaceDesk(primary: web, companion: companion, companionChoice: $companionChoice,
                                  isPaired: $isPaired, title: tab.rawValue) { tab = .meetings }
                }.opacity(tab == .meetings ? 0 : 1).allowsHitTesting(tab != .meetings)
                    .accessibilityHidden(tab == .meetings)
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
            WorkNavigationDock(tab: $tab, paired: isPaired) { item in
                if item != .meetings {
                    web.open(item.path)
                    companionChoice = .suggested(for: item)
                    if isPaired { companion.open(companionChoice.path) }
                }
                tab = item
            }
        }
        .sheet(item: $web.download) { item in ShareSheet(items: [item.url]) }
        .sheet(item: $companion.download) { item in ShareSheet(items: [item.url]) }
        .onAppear { web.open(tab.path) }
    }
}
