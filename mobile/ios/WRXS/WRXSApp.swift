import SwiftUI

@main
struct WRXSApp: App {
    @StateObject private var meetings = MeetingStore()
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
    @State private var tab: AppTab = ProcessInfo.processInfo.arguments.contains("--meetings") ? .meetings : .today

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
                    WorkspaceWebView(browser: web)
                        .overlay {
                            if let error = web.error {
                                ContentUnavailableView {
                                    Label("Workspace unavailable", systemImage: "wifi.slash")
                                } description: { Text(error) } actions: {
                                    Button("Try again") { web.reload() }.buttonStyle(.borderedProminent)
                                    Button("Open local meetings") { tab = .meetings }
                                }.background(.background)
                            }
                        }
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
            HStack(spacing: 0) {
                ForEach(AppTab.allCases, id: \.self) { item in
                    Button {
                        if item != .meetings { web.open(item.path) }
                        tab = item
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.symbol).font(.system(size: 20, weight: tab == item ? .semibold : .regular))
                            Text(item.rawValue).font(.system(size: 10, weight: .semibold))
                        }.frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 8)
                            .foregroundStyle(tab == item ? Color.indigo : Color.secondary)
                    }.accessibilityIdentifier("tab-\(item.rawValue.lowercased())")
                        .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }.background(.bar)
        }
        .sheet(item: $web.download) { item in ShareSheet(items: [item.url]) }
        .onAppear { web.open(tab.path) }
    }
}
