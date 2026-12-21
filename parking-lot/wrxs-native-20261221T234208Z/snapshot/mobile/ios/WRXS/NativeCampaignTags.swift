import SwiftUI

enum NativeCampaignTagRule: String, CaseIterable, Identifiable {
    case add = "after_send_add_tags", remove = "after_send_remove_tags", exclude = "exclude_tag_ids"
    var id: String { rawValue }
    var title: String {
        switch self { case .add: "Add after sending"; case .remove: "Remove after sending"; case .exclude: "Exclude tagged leads" }
    }
}

struct NativeCampaignTagSettings: View {
    @Binding var draft: [String: Any]
    let tags: [NativeCategory]
    let editable: Bool
    var body: some View {
        Section {
            Text("After Microsoft accepts the first email, WRXS records the interaction and applies these tag changes. Failed or uncertain sends leave tags unchanged. Multistage follow-ups continue normally.").font(.footnote).foregroundStyle(.secondary)
            ForEach(NativeCampaignTagRule.allCases) { rule in
                NavigationLink {
                    NativeCampaignTagPicker(draft: $draft, tags: tags, rule: rule, editable: editable)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(rule.title)
                        let selected = draft[rule.rawValue] as? [String] ?? []
                        Text(selected.isEmpty ? "None" : selected.map { id in tags.first { $0.id == id }?.name ?? "Unavailable tag" }.joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !editable { Text("Tag rules are read-only after launch. Configure them while the campaign is a draft.").font(.caption).foregroundStyle(.secondary) }
            Text("Tags added after sending also prevent repeat sends across related campaigns in this workspace. Use the same sent tag on each related campaign. Exclusions are checked when recipients are added and again before sending, by email address. Tag audiences are not continuously imported.").font(.caption).foregroundStyle(.secondary)
        } header: { Text("After sending and duplicate protection") }
    }
}

private struct NativeCampaignTagPicker: View {
    @Binding var draft: [String: Any]
    let tags: [NativeCategory]
    let rule: NativeCampaignTagRule
    let editable: Bool
    @State private var query = ""
    private var selected: [String] { draft[rule.rawValue] as? [String] ?? [] }
    private var unavailable: [String] { selected.filter { id in !tags.contains { $0.id == id } } }
    private var opposite: Set<String> {
        if rule == .exclude { return [] }
        return Set(draft[rule == .add ? NativeCampaignTagRule.remove.rawValue : NativeCampaignTagRule.add.rawValue] as? [String] ?? [])
    }
    var body: some View {
        List {
            Section { Text("\(selected.count) of 20 selected. Changes update this campaign draft; save the campaign to apply them.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(tags.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { tag in
                Toggle(tag.name, isOn: Binding(get: { selected.contains(tag.id) }, set: { enabled in
                    var values = selected; values.removeAll { $0 == tag.id }
                    if enabled && values.count < 20 && !opposite.contains(tag.id) { values.append(tag.id) }
                    draft[rule.rawValue] = values
                })).disabled(!editable || (!selected.contains(tag.id) && (selected.count >= 20 || opposite.contains(tag.id))))
            }
            if tags.isEmpty { Text("No tags available. Create Lead tags in workspace settings, then reopen the campaign.").foregroundStyle(.secondary) }
            if !unavailable.isEmpty {
                Section("Unavailable saved tags") {
                    ForEach(unavailable, id: \.self) { id in
                        VStack(alignment: .leading) {
                            Text("Unavailable tag").foregroundStyle(.orange)
                            Text(id).font(.caption).textSelection(.enabled)
                            Button("Remove from this rule", role: .destructive) { draft[rule.rawValue] = selected.filter { $0 != id } }.disabled(!editable)
                        }
                    }
                }
            }
            if rule != .exclude { Section { Text("A tag selected for adding cannot also be selected for removal. Clear it from the other rule first.").font(.footnote).foregroundStyle(.secondary) } }
        }.navigationTitle(rule.title).searchable(text: $query, prompt: "Search tags")
    }
}

enum NativeCampaignTagValidation {
    static func validate(_ draft: [String: Any], original: [String: Any], tags: [NativeCategory], editable: Bool) throws {
        let known = Set(tags.map(\.id))
        for rule in NativeCampaignTagRule.allCases {
            let selected = draft[rule.rawValue] as? [String] ?? []
            let old = original[rule.rawValue] as? [String] ?? []
            guard selected.count <= 20, Set(selected).count == selected.count else { throw WorkspaceFailure(message: "Choose up to 20 different tags per rule.") }
            if !editable && selected != old { throw WorkspaceFailure(message: "Tag automation can only be changed on draft campaigns.") }
            guard selected.allSatisfy(known.contains) else { throw WorkspaceFailure(message: "A selected tag is unavailable. Reopen the campaign to refresh tags and review the saved rules.") }
        }
        let added = Set(draft[NativeCampaignTagRule.add.rawValue] as? [String] ?? [])
        let removed = Set(draft[NativeCampaignTagRule.remove.rawValue] as? [String] ?? [])
        guard added.isDisjoint(with: removed) else { throw WorkspaceFailure(message: "A tag cannot be both added and removed after sending.") }
    }
}
