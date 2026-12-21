import SwiftUI
import UniformTypeIdentifiers

struct MeetingsView: View {
    @EnvironmentObject private var store: MeetingStore
    @State private var title = ""
    @State private var language = "auto"
    @State private var search = ""
    @State private var importing = false
    @State private var showSetup = false
    @State private var path: [UUID] = []
    @State private var pendingDelete: UUID?
    @State private var summarising = false
    private var busy: Bool { store.activeID != nil || store.processingID != nil || store.preparing || store.starting }
    private var filtered: [Meeting] {
        store.meetings.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.transcript.localizedCaseInsensitiveContains(search) || $0.notes.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            PairedSurface(primaryTitle: "Recorder", secondaryTitle: "Outcomes", compactSwitch: false) {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Label("MEETING MEMORY", systemImage: "waveform").font(.caption.weight(.bold)).tracking(1.5).foregroundStyle(.indigo)
                            Spacer()
                            Label("On device", systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Be in the conversation.").font(.system(size: 30, weight: .bold, design: .rounded)).tracking(-1)
                        Text("Record the room. Keep the words, the people and what comes next.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if store.activeID != nil {
                            recordingControls
                        } else {
                            TextField("Meeting name (optional)", text: $title).textFieldStyle(.roundedBorder)
                                .accessibilityIdentifier("meeting-title")
                            Picker("Language", selection: $language) {
                                Text("Auto · EN / DE").tag("auto")
                                Text("English").tag("en")
                                Text("Deutsch").tag("de")
                            }.pickerStyle(.segmented).disabled(busy)
                            Button {
                                Task { await store.start(title: title, language: language); if store.activeID != nil { title = "" } }
                            } label: {
                                Label("Record meeting", systemImage: "record.circle").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(busy)
                                .accessibilityIdentifier("record-meeting")
                            Text("Let everyone know you’re recording. Audio stays on this device unless you share it.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 10)
                }.listRowBackground(Color.indigo.opacity(0.035))

                if store.preparing || store.processingID != nil {
                    Section {
                        HStack(alignment: .top, spacing: 12) {
                            ProgressView()
                            VStack(alignment: .leading, spacing: 6) {
                                Text(store.phase.isEmpty ? "Getting ready…" : store.phase).font(.subheadline.weight(.semibold))
                                Text("Keep WRXS open while processing. Recording is saved separately.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 8)
                    }
                }

                if !store.modelsReady {
                    Section {
                        Button { showSetup = true } label: {
                            Label("Set up offline transcription", systemImage: "arrow.down.circle")
                        }.disabled(busy)
                        Text("Download speech and speaker models once. You can record before they’re ready.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section {
                    if filtered.isEmpty {
                        ContentUnavailableView(search.isEmpty ? "Your next conversation starts here" : "No matching meetings",
                                               systemImage: search.isEmpty ? "waveform" : "magnifyingglass",
                                               description: Text(search.isEmpty ? "Record a meeting or import an audio file. No transcription subscription needed." : "Try another name or phrase."))
                    } else {
                        ForEach(filtered) { meeting in
                            NavigationLink(value: meeting.id) {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: meeting.status == "transcribed" ? "text.bubble" : "waveform")
                                        .font(.title3).foregroundStyle(.indigo).frame(width: 40, height: 44).background(.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(meeting.title).font(.headline).lineLimit(2)
                                        Text("\(meeting.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(timestamp(meeting.duration))")
                                            .font(.caption).foregroundStyle(.secondary)
                                        Text(meeting.status == "transcribed" ? "Transcript ready" : meeting.status == "processing" ? "Processing…" : meeting.status == "recording" ? "Recording…" : "Audio saved · ready to transcribe")
                                            .font(.caption).foregroundStyle(meeting.status == "transcribed" ? .indigo : .secondary)
                                    }
                                }.padding(.vertical, 5)
                            }.swipeActions {
                                Button("Delete", role: .destructive) { pendingDelete = meeting.id }
                                    .disabled(meeting.id == store.activeID || meeting.id == store.processingID)
                            }
                        }
                    }
                } header: {
                    HStack { Text("Your meetings"); Spacer(); Text("\(store.meetings.count)") }
                } footer: {
                    Text("Meetings are private to this device, separate from your WRXS workspace. They aren’t uploaded, synced or included in device backups. Export anything you need to keep.")
                }
            }
            .listStyle(.insetGrouped)
            } secondary: {
                if let focused = store.activeID ?? store.meetings.first?.id {
                    MeetingOutcomesView(id: focused, summarising: $summarising)
                } else {
                    ContentUnavailableView {
                        Label("A second space to think", systemImage: "square.split.2x1")
                    } description: {
                        Text("Start a recording here. Keep notes, questions and important moments alongside it.")
                    }
                }
            }
            .navigationTitle("Meetings")
            .searchable(text: $search, prompt: "Search names and conversations")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Import audio", systemImage: "square.and.arrow.down") { importing = true }.disabled(busy)
                        Button("Offline models", systemImage: "cpu") { showSetup = true }
                    } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Meeting options")
                }
            }
            .navigationDestination(for: UUID.self) { MeetingDetailView(id: $0) }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--duo-fixture"), path.isEmpty { path = [DebugFixtures.meetingID] }
                #endif
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls): if let url = urls.first { Task { await store.importAudio(url) } }
                case .failure(let error): store.error = "Import failed: \(error.localizedDescription)"
                }
            }
            .sheet(isPresented: $showSetup) { modelSetup }
            .confirmationDialog("Delete this meeting and its audio permanently?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                Button("Delete meeting", role: .destructive) { if let id = pendingDelete { store.delete(id) }; pendingDelete = nil }
            }
        }
    }

    private var recordingControls: some View {
        VStack(spacing: 16) {
            HStack {
                Circle().fill(store.paused ? .orange : .red).frame(width: 10, height: 10)
                Text(store.paused ? "Paused" : "Recording").font(.subheadline.weight(.semibold))
                Spacer()
                Text(timestamp(store.elapsed)).font(.system(size: 28, weight: .medium, design: .monospaced))
                    .accessibilityIdentifier("recording-timer")
            }
            GeometryReader { geometry in
                RoundedRectangle(cornerRadius: 4).fill(.indigo.opacity(0.1))
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).fill(.indigo).frame(width: geometry.size.width * CGFloat(min(1, max(0.01, store.level))))
                    }
            }.frame(height: 8).accessibilityLabel("Microphone input level")
            HStack {
                Button { store.togglePause() } label: {
                    Label(store.paused ? "Resume" : "Pause", systemImage: store.paused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).controlSize(.large)
                Button {
                    if let id = store.stop() { path.append(id) }
                } label: { Label("Finish", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(.red).controlSize(.large).accessibilityIdentifier("finish-recording")
            }
        }.padding(.vertical, 8)
    }

    private var modelSetup: some View {
        NavigationStack {
            List {
                Section("Offline speech") {
                    Label("English and German transcription", systemImage: "text.bubble")
                    Label("Speaker labels within each meeting", systemImage: "person.2.wave.2")
                    Label("No audio sent to a transcription API", systemImage: "lock.shield")
                }
                Section {
                    Text("The first setup downloads large model files from Hugging Face. Use Wi-Fi and allow several minutes for download and compilation. Models are cached; iOS may clear the cache when space is low.")
                    Text("Automatic mode accepts multilingual speech. Mixed German/English sentences, dialect and overlapping voices can need correction. Speaker labels are suggestions, not verified identities.")
                    Text("Background recording is supported. Transcription runs while WRXS is open; it may stop if iOS suspends the app.")
                }.font(.subheadline).foregroundStyle(.secondary)
                Section {
                    Button(store.modelsReady ? "Check / prepare models" : "Download and prepare models") {
                        store.prepareModels(); showSetup = false
                    }.disabled(busy)
                    Link("Speech library and model information", destination: URL(string: "https://github.com/FluidInference/FluidAudio")!)
                }
            }.navigationTitle("Offline models").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSetup = false } } }
        }
    }
}
