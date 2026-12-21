import SwiftUI

enum DeskCompanion: String, CaseIterable {
    case notes = "Notes", tasks = "Tasks", people = "People", campaigns = "Campaigns", results = "Results"
    var path: String {
        switch self {
        case .notes: "/notes"
        case .tasks: "/tasks"
        case .people: "/crm/contacts"
        case .campaigns: "/crm/campaigns"
        case .results: "/crm/analytics"
        }
    }
    static func suggested(for tab: AppTab) -> Self { tab == .results ? .campaigns : .notes }
}

struct WorkspaceDesk: View {
    @ObservedObject var primary: WorkspaceBrowser
    @ObservedObject var companion: WorkspaceBrowser
    @Binding var companionChoice: DeskCompanion
    @Binding var isPaired: Bool
    let title: String
    var openMeetings: () -> Void

    var body: some View {
        PairedSurface(primaryTitle: title, secondaryTitle: companionChoice.rawValue, compactSwitch: false, onPairingChange: { paired in
            isPaired = paired
            if paired { companion.open(companionChoice.path) }
        }) {
            browser(primary)
        } secondary: {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "square.split.2x1").foregroundStyle(.teal)
                    Menu {
                        ForEach(DeskCompanion.allCases, id: \.self) { item in
                            Button(item.rawValue) { companionChoice = item; companion.open(item.path) }
                        }
                    } label: { Label(companionChoice.rawValue, systemImage: "chevron.down").font(.subheadline.weight(.semibold)) }
                    Spacer()
                    if companion.loading { ProgressView().controlSize(.small) }
                    Button { companion.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(!companion.canGoBack).accessibilityLabel("Back on second surface")
                    Button { companion.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Reload second surface")
                }.padding(14).background(.teal.opacity(0.04))
                Divider()
                if primary.currentPath == "/auth" {
                    ContentUnavailableView("One workspace, two working surfaces", systemImage: "lock")
                        .overlay(alignment: .bottom) {
                            Text("Sign in on the other side. Both surfaces use the same WRXS account.")
                                .font(.subheadline).foregroundStyle(.secondary).padding(24)
                        }
                } else { browser(companion) }
            }.accessibilityIdentifier("workspace-companion")
        }
        .onChange(of: primary.currentPath) { old, new in
            if old == "/auth", new != "/auth", isPaired { companion.open(companionChoice.path) }
        }
    }

    private func browser(_ model: WorkspaceBrowser) -> some View {
        WorkspaceWebView(browser: model).overlay {
            if let error = model.error {
                ContentUnavailableView {
                    Label("Workspace unavailable", systemImage: "wifi.slash")
                } description: { Text(error) } actions: {
                    Button("Try again") { model.reload() }.buttonStyle(.borderedProminent)
                    Button("Open local meetings", action: openMeetings)
                }.background(.background)
            }
        }
    }
}

struct WorkNavigationDock: View {
    @Binding var tab: AppTab
    var paired: Bool
    var select: (AppTab) -> Void
    var body: some View {
        GeometryReader { proxy in
            if paired {
                let fold = FoldGeometry.division(in: proxy)
                let valid = fold.map { $0.height > $0.width && $0.minX > 100 && $0.maxX < proxy.size.width - 100 } ?? false
                let left = valid ? fold!.minX : (proxy.size.width - 24) / 2
                let rightStart = valid ? fold!.maxX : left + 24
                HStack(spacing: 0) {
                    buttons(Array(AppTab.allCases.prefix(2))).frame(width: left)
                    Spacer(minLength: 0).frame(width: rightStart - left)
                    buttons(Array(AppTab.allCases.suffix(3))).frame(width: proxy.size.width - rightStart)
                }
            } else { buttons(AppTab.allCases) }
        }.frame(height: 60).background(.bar)
    }
    private func buttons(_ items: [AppTab]) -> some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                Button { select(item) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.symbol).font(.system(size: 20, weight: tab == item ? .semibold : .regular))
                        Text(item.rawValue).font(.system(size: 10, weight: .semibold))
                    }.frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(tab == item ? Color.indigo : Color.secondary)
                }.accessibilityIdentifier("tab-\(item.rawValue.lowercased())")
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
    }
}
