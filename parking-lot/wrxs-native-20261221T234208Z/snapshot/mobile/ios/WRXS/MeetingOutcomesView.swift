import SwiftUI
import MessageUI

private struct FollowUpDraft: Identifiable {
    let id = UUID()
    let title: String
    let notes: String
    var date: Date? = nil
}

struct MeetingOutcomesView: View {
    let id: UUID
    var highlightedID: UUID? = nil
    @Binding var summarising: Bool
    var onOpenSource: (MeetingOutcome) -> Void = { _ in }
    @EnvironmentObject private var store: MeetingStore
    @State private var editing: MeetingOutcome?
    @State private var filter: OutcomeKind?
    @State private var summaryError: String?
    @State private var followUp: FollowUpDraft?
    @State private var sharing = false
    @State private var messaging = false
    private var meeting: Meeting? { store.meeting(id) }
    private var busy: Bool { store.activeID != nil || store.processingID != nil || store.preparing || store.starting || summarising }

    var body: some View {
        if let meeting {
            ScrollViewReader { scroll in
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("OUTCOMES", systemImage: "arrow.up.forward.circle.fill")
                                .font(.caption.weight(.bold)).tracking(1.5).foregroundStyle(.teal)
                            Text(store.activeID == id ? "Catch what matters." : "What happens next.")
                                .font(.system(.title, design: .rounded, weight: .bold))
                            Text(store.activeID == id ? "Keep notes and mark moments without stopping the recording." : "Keep the conversation in view while you turn it into decisions and next steps.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            HStack {
                                Menu {
                                    ForEach(OutcomeKind.allCases, id: \.self) { kind in
                                        Button(kind.rawValue, systemImage: kind.symbol) { add(kind) }
                                    }
                                } label: { Label("Add", systemImage: "plus") }.buttonStyle(.borderedProminent).tint(.teal)
                                if store.activeID == id {
                                    Button {
                                        if let cardID = store.keep(nil, as: .moment, in: id, at: store.elapsed) {
                                            editing = store.meeting(id)?.outcomes?.first { $0.id == cardID }
                                        }
                                    } label: { Label("Mark \(timestamp(store.elapsed))", systemImage: "bookmark") }
                                        .buttonStyle(.bordered).accessibilityIdentifier("mark-moment")
                                }
                                Spacer(minLength: 0)
                                Text("\((meeting.outcomes ?? []).filter(\.completed).count)/\((meeting.outcomes ?? []).count)")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 8)
                    }.listRowBackground(Color.teal.opacity(0.04))

                    Section {
                        Picker("Show", selection: $filter) {
                            Text("Everything").tag(OutcomeKind?.none)
                            ForEach(OutcomeKind.allCases, id: \.self) { kind in Text(kind.rawValue + "s").tag(Optional(kind)) }
                        }.pickerStyle(.menu)
                        let cards = (meeting.outcomes ?? []).filter { filter == nil || $0.kind == filter }
                        if cards.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: "quote.bubble").font(.title2).foregroundStyle(.teal)
                                Text("Keep a thought. Make it useful.").font(.headline)
                                Text("Use Keep beside a transcript passage, or add your own action, decision or question here.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }.padding(.vertical, 14)
                        }
                        ForEach(cards) { card in
                            cardView(card)
                                .id(card.id)
                                .listRowBackground(highlightedID == card.id ? Color.teal.opacity(0.12) : Color(uiColor: .secondarySystemGroupedBackground))
                                .swipeActions {
                                    Button("Delete", role: .destructive) {
                                        update { $0.outcomes?.removeAll { $0.id == card.id } }
                                    }
                                }
                        }
                    } header: { Text("Decisions · actions · open questions") }

                    Section("Scratchpad") {
                        TextEditor(text: Binding(get: { self.meeting?.notes ?? "" }, set: { text in update { $0.notes = text } }))
                            .frame(minHeight: 140).accessibilityLabel("Meeting notes")
                    }
                    if !meeting.lines.isEmpty {
                        Section("Summary") {
                            if summarising { HStack { ProgressView(); Text("Summarising on this device…") } }
                            if !meeting.summary.isEmpty { Text(meeting.summary).textSelection(.enabled) }
                            if let summaryError { Text(summaryError).font(.caption).foregroundStyle(.secondary) }
                            Button {
                                summarising = true; summaryError = nil
                                let transcript = meeting.transcript
                                Task {
                                    defer { summarising = false }
                                    do {
                                        let summary = try await LocalMeetingSummary.generate(transcript: transcript)
                                        guard self.meeting?.transcript == transcript else {
                                            summaryError = "The transcript changed. Generate the summary again."; return
                                        }
                                        update { $0.summary = summary }
                                    } catch { summaryError = error.localizedDescription }
                                }
                            } label: { Label(meeting.summary.isEmpty ? "Create summary" : "Regenerate summary", systemImage: "sparkles") }
                                .disabled(busy)
                            Text("AI draft. Check owners and dates against the recording. Requires Apple Intelligence; no paid AI API is used.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Section("Take it forward") {
                        Button { followUp = FollowUpDraft(title: "Follow up: \(meeting.title)", notes: meeting.outcomesText + "\n" + meeting.notes) }
                            label: { Label("Schedule a follow-up", systemImage: "calendar.badge.plus") }
                        if MFMessageComposeViewController.canSendText() {
                            Button { messaging = true } label: { Label("Prepare a message", systemImage: "message") }
                        }
                        Button { sharing = true } label: { Label("Share transcript and outcomes", systemImage: "square.and.arrow.up") }
                        Text("Outcomes and notes stay on this device until you share them. Owners and dates are yours to confirm.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .listStyle(.insetGrouped)
                .accessibilityIdentifier("outcomes-surface")
                .onChange(of: highlightedID) { _, value in
                    if let value { filter = nil; withAnimation { scroll.scrollTo(value, anchor: .center) } }
                }
            }
            .sheet(item: $editing) { card in OutcomeEditor(card: card) { store.updateOutcome($0, in: id) } }
            .sheet(item: $followUp) { draft in CalendarEditor(title: draft.title, notes: draft.notes, startDate: draft.date) }
            .sheet(isPresented: $sharing) { ShareSheet(items: [meeting.exportText]) }
            .sheet(isPresented: $messaging) { MessageEditor(text: meeting.outcomesText + "\n" + meeting.notes) }
        }
    }

    private func cardView(_ card: MeetingOutcome) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    var edited = card; edited.completed.toggle(); store.updateOutcome(edited, in: id)
                } label: { Image(systemName: card.completed ? "checkmark.circle.fill" : card.kind.symbol).foregroundStyle(card.completed ? .teal : .secondary) }
                    .buttonStyle(.borderless).accessibilityLabel(card.completed ? "Reopen outcome" : "Complete outcome")
                Text(card.kind.rawValue).font(.caption.weight(.bold)).foregroundStyle(.teal)
                Spacer()
                Button { editing = card } label: { Image(systemName: "pencil") }.buttonStyle(.borderless).accessibilityLabel("Edit outcome")
            }
            Text(card.text.isEmpty ? "Untitled \(card.kind.rawValue.lowercased())" : card.text)
                .font(.headline).strikethrough(card.completed).textSelection(.enabled)
            if !card.owner.isEmpty || card.dueDate != nil {
                HStack {
                    if !card.owner.isEmpty { Label(card.owner, systemImage: "person") }
                    if let date = card.dueDate { Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar") }
                }.font(.caption).foregroundStyle(.secondary)
            }
            if let quote = card.quote { Text("“\(quote)”").font(.caption).foregroundStyle(.secondary).lineLimit(4) }
            HStack {
                if let time = card.sourceStart {
                    Button { onOpenSource(card) } label: { Label("Source · \(timestamp(time))", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.borderless).font(.caption).disabled(store.activeID != nil)
                        .accessibilityIdentifier("outcome-source")
                }
                Spacer()
                if card.kind == .action {
                    Button { followUp = FollowUpDraft(title: card.text, notes: "\(card.owner)\n\(card.quote ?? "")", date: card.dueDate) }
                        label: { Image(systemName: "calendar.badge.plus") }
                        .buttonStyle(.borderless).accessibilityLabel("Schedule this action")
                }
            }
        }.padding(.vertical, 8)
    }
    private func update(_ change: (inout Meeting) -> Void) {
        guard var current = meeting else { return }; change(&current); store.save(current)
    }
    private func add(_ kind: OutcomeKind) {
        editing = MeetingOutcome(kind: kind)
    }
}

private struct OutcomeEditor: View {
    @State var card: MeetingOutcome
    let save: (MeetingOutcome) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Picker("Kind", selection: $card.kind) { ForEach(OutcomeKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                TextEditor(text: $card.text).frame(minHeight: 130).accessibilityLabel("Outcome text")
                TextField("Owner (optional)", text: $card.owner)
                Toggle("Set a date", isOn: Binding(get: { card.dueDate != nil }, set: { card.dueDate = $0 ? Date() : nil }))
                if card.dueDate != nil {
                    DatePicker("Date", selection: Binding(get: { card.dueDate ?? Date() }, set: { card.dueDate = $0 }), displayedComponents: .date)
                }
                if let quote = card.quote { Section("Source passage") { Text(quote).foregroundStyle(.secondary) } }
            }.navigationTitle("\(card.kind.rawValue)").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { save(card); dismiss() }.accessibilityIdentifier("save-outcome").disabled(card.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                }
        }
    }
}
