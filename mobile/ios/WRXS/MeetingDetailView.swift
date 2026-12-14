import SwiftUI
import MessageUI

private enum MeetingSheet: String, Identifiable {
    case speakers, transcript, audio, calendar, message
    var id: String { rawValue }
}

struct MeetingDetailView: View {
    let id: UUID
    @EnvironmentObject private var store: MeetingStore
    @StateObject private var player = AudioPlayback()
    @State private var sheet: MeetingSheet?
    @State private var editing: TranscriptLine?
    @State private var summarising = false
    @State private var retry = false
    @State private var summaryError: String?
    private var meeting: Meeting? { store.meeting(id) }
    private var busy: Bool { store.processingID != nil || store.preparing || store.activeID != nil || store.starting || summarising }

    var body: some View {
        Group {
            if let meeting {
                List {
                    Section {
                        TextField("Meeting name", text: binding(\.title)).font(.title2.weight(.bold))
                        HStack {
                            Text(meeting.createdAt.formatted(date: .abbreviated, time: .shortened))
                            Spacer()
                            Label(timestamp(meeting.duration), systemImage: "clock")
                        }.font(.caption).foregroundStyle(.secondary)
                        if let warning = meeting.warning { Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                        if store.activeID == id { Text("Recording is still in progress. Go back to pause or finish.").font(.subheadline).foregroundStyle(.red) }
                        if store.processingID == id {
                            HStack { ProgressView(); Text(store.phase).font(.subheadline) }
                        }
                    }

                    if store.activeID == nil {
                        Section("Recording") {
                            HStack(spacing: 16) {
                                Button {
                                    do { try player.toggle() } catch { store.error = error.localizedDescription }
                                } label: { Image(systemName: player.playing ? "pause.circle.fill" : "play.circle.fill").font(.largeTitle) }
                                    .buttonStyle(.plain).accessibilityLabel(player.playing ? "Pause audio" : "Play audio")
                                VStack(alignment: .leading) {
                                    Slider(value: Binding(get: { min(player.position, max(1, player.duration)) }, set: { value in
                                        try? player.seek(value)
                                    }), in: 0...max(1, player.duration)).accessibilityLabel("Recording position")
                                    HStack { Text(timestamp(player.position)); Spacer(); Text(timestamp(player.duration)) }
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                            Picker("Speech", selection: binding(\.language)) {
                                Text("Auto · English / German").tag("auto")
                                Text("English").tag("en")
                                Text("Deutsch").tag("de")
                            }.disabled(busy)
                            Picker("Number of speakers", selection: Binding(get: { meeting.expectedSpeakers ?? 0 }, set: { count in
                                update { $0.expectedSpeakers = count == 0 ? nil : count }
                            })) {
                                Text("Detect automatically").tag(0)
                                ForEach(1...8, id: \.self) { count in Text("\(count)").tag(count) }
                            }.disabled(busy)
                            Button {
                                player.stop()
                                if meeting.lines.isEmpty { store.transcribe(id) } else { retry = true }
                            } label: { Label(meeting.lines.isEmpty ? "Transcribe and separate speakers" : "Transcribe again", systemImage: "waveform.badge.magnifyingglass") }
                                .disabled(busy).accessibilityIdentifier("transcribe-meeting")
                        }
                    }

                    if !meeting.lines.isEmpty {
                        Section {
                            Button { sheet = .speakers } label: { Label("Name speakers", systemImage: "person.2") }
                            ForEach(meeting.lines) { line in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Button {
                                            guard store.activeID == nil else { return }
                                            do { try player.seek(line.start, play: true) } catch { store.error = error.localizedDescription }
                                        } label: { Label(timestamp(line.start), systemImage: "play.fill").font(.caption.monospacedDigit()) }
                                            .buttonStyle(.borderless).disabled(store.activeID != nil)
                                        Text(meeting.speakerName(line.speaker)).font(.caption.weight(.semibold)).foregroundStyle(.indigo)
                                        Spacer()
                                        Button { editing = line } label: { Image(systemName: "pencil").font(.caption) }
                                            .buttonStyle(.borderless).accessibilityLabel("Edit passage at \(timestamp(line.start))").disabled(busy)
                                    }
                                    Text(line.text).font(.body).textSelection(.enabled)
                                }.padding(.vertical, 6)
                            }
                        } header: { Text("Transcript") } footer: { Text("Speaker labels and words may need correction, particularly with overlapping speech. Tap a timestamp to check the recording.") }

                        Section("Summary") {
                            if summarising { HStack { ProgressView(); Text("Summarising on this device…") } }
                            if !meeting.summary.isEmpty { Text(meeting.summary).textSelection(.enabled) }
                            if let summaryError { Text(summaryError).font(.caption).foregroundStyle(.secondary) }
                            Button {
                                summarising = true; summaryError = nil
                                Task {
                                    defer { summarising = false }
                                    do {
                                        let summary = try await LocalMeetingSummary.generate(transcript: meeting.transcript)
                                        update { $0.summary = summary }
                                    } catch { summaryError = error.localizedDescription }
                                }
                            } label: { Label(meeting.summary.isEmpty ? "Create summary and suggested actions" : "Regenerate summary", systemImage: "sparkles") }
                                .disabled(busy)
                            Text("AI draft. Check commitments, names and dates against the transcript before acting. Available on devices with Apple Intelligence enabled; no paid AI API is used.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    Section("Your notes and next steps") {
                        TextEditor(text: binding(\.notes)).frame(minHeight: 100).accessibilityLabel("Meeting notes")
                        Button { sheet = .calendar } label: { Label("Schedule a follow-up", systemImage: "calendar.badge.plus") }
                        if MFMessageComposeViewController.canSendText() {
                            Button { sheet = .message } label: { Label("Prepare a message", systemImage: "message") }
                        }
                        Button { sheet = .transcript } label: { Label("Share transcript and notes", systemImage: "square.and.arrow.up") }
                            .disabled(meeting.lines.isEmpty && meeting.notes.isEmpty)
                        Button { sheet = .audio } label: { Label("Export recording", systemImage: "waveform") }
                            .disabled(store.activeID == id)
                    }
                    Section {
                        Text("Private to this device. Changing or signing out of a workspace does not remove local meetings. Shared exports leave WRXS only when you choose a destination.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .sheet(item: $sheet) { selected in
                    switch selected {
                    case .speakers: speakerEditor(meeting)
                    case .transcript: ShareSheet(items: [meeting.exportText])
                    case .audio: ShareSheet(items: [store.audioURL(meeting)])
                    case .calendar: CalendarEditor(title: "Follow up: \(meeting.title)", notes: meeting.notes.isEmpty ? "Follow-up from \(meeting.title). Review the meeting in WRXS." : meeting.notes)
                    case .message: MessageEditor(text: meeting.notes.isEmpty ? "Following up on \(meeting.title): " : meeting.notes)
                    }
                }
                .sheet(item: $editing) { line in PassageEditor(line: line, speakers: meeting.speakerNames) { edited in
                    update { current in if let index = current.lines.firstIndex(where: { $0.id == edited.id }) { current.lines[index] = edited; current.summary = "" } }
                } }
                .confirmationDialog("Replace this transcript? Your text and speaker corrections will be overwritten. Export them first if needed.", isPresented: $retry, titleVisibility: .visible) {
                    Button("Replace transcript", role: .destructive) { store.transcribe(id) }
                }
                .task(id: meeting.audioFilename) {
                    guard store.activeID == nil else { return }
                    do { try player.load(store.audioURL(meeting)) } catch { store.error = "Audio could not be opened: \(error.localizedDescription)" }
                }
            } else {
                ContentUnavailableView("Meeting unavailable", systemImage: "waveform")
            }
        }
        .navigationTitle("Meeting").navigationBarTitleDisplayMode(.inline)
        .onDisappear { player.stop() }
    }

    private func binding(_ key: WritableKeyPath<Meeting, String>) -> Binding<String> {
        Binding(get: { meeting?[keyPath: key] ?? "" }, set: { value in update { $0[keyPath: key] = value } })
    }
    private func update(_ change: (inout Meeting) -> Void) {
        guard var current = meeting else { return }
        change(&current); store.save(current)
    }
    private func speakerEditor(_ snapshot: Meeting) -> some View {
        NavigationStack {
            Form {
                Section {
                    ForEach((meeting?.speakerNames ?? snapshot.speakerNames).keys.sorted(), id: \.self) { speaker in
                        TextField("Speaker name", text: Binding(get: { meeting?.speakerNames[speaker] ?? "" }, set: { name in
                            update { $0.speakerNames[speaker] = name; $0.summary = "" }
                        })).accessibilityLabel("Name for \(snapshot.speakerName(speaker))")
                    }
                    Button("Add speaker", systemImage: "person.badge.plus") {
                        update { $0.speakerNames["manual-\(UUID())"] = "New speaker" }
                    }
                } footer: { Text("Renaming updates every passage with this label. Voices are labelled within this meeting; identities aren’t automatically remembered across meetings.") }
            }.navigationTitle("Speakers").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = nil } } }
        }.presentationDetents([.medium, .large])
    }
}

private struct PassageEditor: View {
    @State var line: TranscriptLine
    let speakers: [String: String]
    let save: (TranscriptLine) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Picker("Speaker", selection: $line.speaker) {
                    ForEach(speakers.keys.sorted(), id: \.self) { id in Text(speakers[id] ?? id).tag(id) }
                }
                TextEditor(text: $line.text).frame(minHeight: 180).accessibilityLabel("Passage text")
            }.navigationTitle("Edit passage").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { save(line); dismiss() } }
                }
        }
    }
}
