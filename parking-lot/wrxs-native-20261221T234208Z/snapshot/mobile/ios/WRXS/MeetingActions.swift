import SwiftUI
import AVFoundation
import EventKit
import EventKitUI
import MessageUI

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct CalendarEditor: UIViewControllerRepresentable {
    let title: String
    let notes: String
    var startDate: Date? = nil
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }
    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let controller = EKEventEditViewController()
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = title
        event.notes = notes
        event.startDate = startDate ?? Date().addingTimeInterval(3600)
        event.endDate = event.startDate.addingTimeInterval(1800)
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}
    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) { close() }
    }
}

struct MessageEditor: UIViewControllerRepresentable {
    let text: String
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }
    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let controller = MFMessageComposeViewController()
        controller.body = text
        controller.messageComposeDelegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}
    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) { close() }
    }
}

@MainActor
final class AudioPlayback: ObservableObject {
    @Published var playing = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    private var player: AVAudioPlayer?
    private var timer: Timer?
    func load(_ url: URL) throws {
        player = try AVAudioPlayer(contentsOf: url)
        duration = player?.duration ?? 0
        player?.prepareToPlay()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.position = self.player?.currentTime ?? 0
                self.playing = self.player?.isPlaying ?? false
            }
        }
    }
    func toggle() throws {
        guard let player else { return }
        if player.isPlaying { player.pause(); playing = false }
        else {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            playing = player.play()
        }
    }
    func seek(_ value: Double, play: Bool = false) throws {
        player?.currentTime = max(0, min(duration, value)); position = player?.currentTime ?? 0
        if play && !playing { try toggle() }
    }
    func stop() {
        timer?.invalidate(); timer = nil
        player?.stop(); playing = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
