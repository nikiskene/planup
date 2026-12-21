import Foundation
import AVFoundation
import UIKit
import WRXSSpeech

@MainActor
final class MeetingStore: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var meetings: [Meeting] = []
    @Published var activeID: UUID?
    @Published var paused = false
    @Published var starting = false
    @Published var elapsed: Double = 0
    @Published var level: Float = 0
    @Published var processingID: UUID?
    @Published var phase = ""
    @Published var preparing = false
    @Published var error: String?
    @Published var modelsReady = UserDefaults.standard.bool(forKey: "meetingModelsReady")
    let directory: URL
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var work: Task<Void, Never>?
    private let transcriber = MeetingTranscriber(modelDirectory: URL.cachesDirectory.appendingPathComponent("WRXSSpeech", isDirectory: true))
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init(directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory.appendingPathComponent("Meetings", isDirectory: true)
        super.init()
        do {
            try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            var resource = URLResourceValues()
            resource.isExcludedFromBackup = true
            var folder = self.directory
            try folder.setResourceValues(resource)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: folder.path)
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            for url in files where url.pathExtension == "json" {
                do {
                    var meeting = try JSONDecoder().decode(Meeting.self, from: Data(contentsOf: url))
                    if meeting.status == "recording" || meeting.status == "processing" {
                        meeting.status = "recorded"
                        if let audio = try? AVAudioFile(forReading: self.directory.appendingPathComponent(meeting.audioFilename)), audio.processingFormat.sampleRate > 0 {
                            meeting.duration = Double(audio.length) / audio.processingFormat.sampleRate
                        }
                        meeting.warning = "Interrupted before completion. Your saved audio is available; retry transcription."
                        try persist(meeting)
                    }
                    meetings.append(meeting)
                } catch { self.error = "Could not open \(url.lastPathComponent). The file has been kept for recovery." }
            }
            meetings.sort { $0.createdAt > $1.createdAt }
        } catch { self.error = "Could not open meeting storage: \(error.localizedDescription)" }
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
    }

    func audioURL(_ meeting: Meeting) -> URL { directory.appendingPathComponent(meeting.audioFilename) }
    func meeting(_ id: UUID) -> Meeting? { meetings.first { $0.id == id } }

    @discardableResult
    func keep(_ line: TranscriptLine?, as kind: OutcomeKind, in id: UUID, at time: Double? = nil) -> UUID? {
        guard var current = meeting(id) else { return nil }
        if let line, let existing = (current.outcomes ?? []).first(where: { $0.sourceLineID == line.id && $0.kind == kind }) {
            return existing.id
        }
        let card = MeetingOutcome(kind: kind, text: line?.text ?? (kind == .moment ? "Review this moment" : ""),
                                  sourceLineID: line?.id, sourceStart: line?.start ?? time, quote: line?.text)
        current.outcomes = (current.outcomes ?? []) + [card]
        save(current)
        return card.id
    }

    func updateOutcome(_ outcome: MeetingOutcome, in id: UUID) {
        guard var current = meeting(id) else { return }
        if let index = current.outcomes?.firstIndex(where: { $0.id == outcome.id }) { current.outcomes?[index] = outcome }
        else { current.outcomes = (current.outcomes ?? []) + [outcome] }
        save(current)
    }

    private func persist(_ meeting: Meeting) throws {
        let url = directory.appendingPathComponent("\(meeting.id).json")
        try JSONEncoder().encode(meeting).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func save(_ meeting: Meeting) {
        do {
            try persist(meeting)
            if let index = meetings.firstIndex(where: { $0.id == meeting.id }) { meetings[index] = meeting }
            else { meetings.insert(meeting, at: 0) }
        } catch { self.error = "Could not save your meeting: \(error.localizedDescription)" }
    }

    func start(title: String, language: String) async {
        guard activeID == nil, processingID == nil, !preparing, !starting else { return }
        starting = true
        defer { starting = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "Microphone access is off. Enable WRXS in Settings → Privacy & Security → Microphone."
            return
        }
        let id = UUID()
        var meeting = Meeting(id: id, title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Meeting · \(Date().formatted(date: .abbreviated, time: .shortened))" : title,
                              language: language, audioFilename: "\(id).caf", status: "recording")
        do {
            let capacity = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
            guard capacity > 100_000_000 else { throw RecorderError.storage }
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            try persist(meeting) // Establish the recovery record before audio starts.
            let recording = try AVAudioRecorder(url: audioURL(meeting), settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ])
            recording.delegate = self
            recording.isMeteringEnabled = true
            guard recording.record() else { throw RecorderError.start }
            recorder = recording
            activeID = id
            paused = false
            elapsed = 0
            save(meeting)
            timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let recorder = self.recorder else { return }
                    self.elapsed = recorder.currentTime
                    recorder.updateMeters()
                    self.level = pow(10, recorder.averagePower(forChannel: 0) / 30)
                }
            }
        } catch {
            meeting.status = "recorded"
            meeting.warning = error.localizedDescription
            if FileManager.default.fileExists(atPath: audioURL(meeting).path) { save(meeting) }
            else { try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).json")) }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            self.error = "Recording could not start: \(error.localizedDescription)"
        }
    }

    func togglePause() {
        guard let recorder else { return }
        if paused {
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                guard recorder.record() else { throw RecorderError.start }
                paused = false
            } catch { self.error = "Could not resume: \(error.localizedDescription)" }
        } else { recorder.pause(); paused = true }
    }

    @discardableResult func stop() -> UUID? {
        guard let id = activeID, var meeting = meeting(id) else { return nil }
        meeting.duration = recorder?.currentTime ?? elapsed
        recorder?.stop()
        recorder = nil
        timer?.invalidate(); timer = nil
        activeID = nil; paused = false; level = 0
        meeting.status = "recorded"
        save(meeting)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return id
    }

    @objc private func interrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              raw == AVAudioSession.InterruptionType.began.rawValue, activeID != nil else { return }
        recorder?.pause(); paused = true
        error = "Recording paused by an interruption. Return to the recorder to resume."
    }

    @objc private func routeChanged(_ note: Notification) {
        guard let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue, activeID != nil else { return }
        recorder?.pause(); paused = true
        error = "The audio input disconnected. Check your microphone and resume recording."
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        Task { @MainActor in
            self.stop()
            self.error = "Recording stopped because of an audio error. The saved audio has been kept."
        }
    }

    func importAudio(_ source: URL) async {
        guard activeID == nil, processingID == nil else { return }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let file = "\(id).\(source.pathExtension.isEmpty ? "caf" : source.pathExtension)"
        let destination = directory.appendingPathComponent(file)
        do {
            let asset = AVURLAsset(url: source)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0 else { throw RecorderError.invalidAudio }
            try FileManager.default.copyItem(at: source, to: destination)
            let meeting = Meeting(id: id, title: source.deletingPathExtension().lastPathComponent,
                                  duration: duration, audioFilename: file)
            try persist(meeting)
            meetings.insert(meeting, at: 0)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            self.error = "Could not import audio: \(error.localizedDescription)"
        }
    }

    func prepareModels() {
        guard !preparing, processingID == nil, activeID == nil else { return }
        preparing = true
        work = Task {
            defer { preparing = false; phase = "" }
            do {
                try await transcriber.prepare { [weak self] text in await self?.setPhase(text) }
                modelsReady = true
                UserDefaults.standard.set(true, forKey: "meetingModelsReady")
            } catch { self.error = "Models are not ready: \(error.localizedDescription). You can still record and retry later." }
        }
    }

    private func setPhase(_ text: String) { phase = text }

    func transcribe(_ id: UUID) {
        guard let item = meeting(id), processingID == nil, activeID == nil, !preparing else { return }
        processingID = id
        var started = item; started.status = "processing"; save(started)
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish meeting transcription") { [weak self] in
            Task { @MainActor in self?.work?.cancel() }
        }
        work = Task {
            defer {
                processingID = nil; phase = ""
                if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
            }
            do {
                let result = try await transcriber.transcribe(url: audioURL(item), language: item.language, expectedSpeakers: item.expectedSpeakers) { [weak self] text in
                    await self?.setPhase(text)
                }
                try Task.checkCancellation()
                guard var current = meeting(id) else { return }
                current.lines = TranscriptAlignment.lines(words: result.words, turns: result.turns, fallback: result.text, duration: current.duration)
                // Cluster IDs can change between runs; old names must never be reassigned to a new voice.
                current.speakerNames = [:]
                current.summary = ""
                current.status = "transcribed"
                current.warning = result.speakerWarning
                var ids: [String] = []
                for line in current.lines where !ids.contains(line.speaker) { ids.append(line.speaker) }
                var number = 0
                for speaker in ids where current.speakerNames[speaker] == nil {
                    if speaker == "unknown" { current.speakerNames[speaker] = "Unassigned" }
                    else if speaker == "overlap" { current.speakerNames[speaker] = "Overlapping voices" }
                    else { number += 1; current.speakerNames[speaker] = "Speaker \(number)" }
                }
                save(current)
                modelsReady = true
                UserDefaults.standard.set(true, forKey: "meetingModelsReady")
            } catch {
                if var current = meeting(id) {
                    current.status = current.lines.isEmpty ? "recorded" : "transcribed"
                    current.warning = error is CancellationError ? "Processing stopped. Keep WRXS open and retry; your audio is safe."
                        : "Transcription failed: \(error.localizedDescription). Your audio is safe; retry when ready."
                    save(current)
                }
            }
        }
    }

    func delete(_ id: UUID) {
        guard id != activeID, id != processingID, let meeting = meeting(id) else { return }
        do {
            let audio = audioURL(meeting)
            if FileManager.default.fileExists(atPath: audio.path) { try FileManager.default.removeItem(at: audio) }
            try FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).json"))
            meetings.removeAll { $0.id == id }
        } catch { self.error = "Could not delete the meeting: \(error.localizedDescription)" }
    }
}

enum RecorderError: LocalizedError {
    case storage, start, invalidAudio
    var errorDescription: String? {
        switch self {
        case .storage: "At least 100 MB of free space is needed to start recording."
        case .start: "The microphone could not start recording."
        case .invalidAudio: "This file does not contain readable audio."
        }
    }
}
