// MARK: - PracticeSessionController.swift

// FlushedGolf - Hands-free practice session state
//
// One tap arms auto-detect; CaptureViewModel records, saves and analyses each swing and
// CameraService re-arms itself after every stop. This type turns those signals into what the
// golfer needs from 4 m away: a big state, a spoken line, and an instant replay.

import AVFoundation
import CoreMotion
import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - PracticeSessionController

@MainActor
@Observable
final class PracticeSessionController {
    enum State: Equatable {
        /// Camera on, nothing armed.
        case idle
        /// Armed and waiting for the golfer to address and swing.
        case ready
        /// A swing is being recorded.
        case recording
    }

    private(set) var state: State = .idle

    /// Swings saved since Start session, newest last.
    private(set) var savedSwings: [RecordedSwing] = []

    /// The swing shown in the instant replay; nil when no replay is up.
    var replaySwing: RecordedSwing?

    /// Shown after End session: how many swings were kept.
    var finishedSummary: Int?

    /// Swings the golfer deleted from the replay while analysis was still running; removed once it ends.
    private var pendingDeletion: Set<UUID> = []
    private var tempoWatchTasks: [UUID: Task<Void, Never>] = [:]

    let voice = PracticeVoice()

    /// "Call it first": the swing just saved, held back while the golfer says how it felt
    private(set) var awaitingCall: RecordedSwing?
    private var callTask: Task<Void, Never>?

    /// Goes up each time the golfer asks to see the last swing again (hands-free buttons), so
    /// the phone's replay and the TV's start it over
    private(set) var replayAgainCount = 0

    var isActive: Bool { state != .idle }

    /// The check that the whole swing, club included, is in the picture, made on a practice
    /// swing before the swings that count (21 Nov 2026). Nil when no check is going on.
    enum PictureCheck: Equatable {
        /// Waiting for the practice swing
        case waiting
        /// The practice swing is being analysed
        case checking
    }

    private(set) var pictureCheck: PictureCheck?
    /// What the last practice swing showed. Stays up until the next swing is saved.
    private(set) var pictureVerdict: ClubInFrame?
    private var pictureTask: Task<Void, Never>?

    init() {}

    /// For tests: a session part-way through
    init(state: State, savedSwings: [RecordedSwing]) {
        self.state = state
        self.savedSwings = savedSwings
    }

    // MARK: - Session

    /// - Parameter practiceSwingFirst: The first swing is a practice swing: it is analysed to
    ///   see that the club stays in the picture, then thrown away.
    func start(viewModel: CaptureViewModel, practiceSwingFirst: Bool = false) {
        guard state == .idle else { return }
        savedSwings = []
        finishedSummary = nil
        replaySwing = nil
        pictureVerdict = nil
        state = .ready
        UIApplication.shared.isIdleTimerDisabled = true
        voice.activate()
        viewModel.beginAutoDetectSession()
        if practiceSwingFirst {
            askForAPracticeSwing()
        } else {
            let club = viewModel.selectedClubCategory?.displayName.lowercased() ?? "your club"
            voice.say("Ready. Swing your \(club) when you like.")
        }
    }

    /// The next swing is a practice swing. (Apart from `start` so tests can ask without a camera.)
    func askForAPracticeSwing() {
        guard state != .idle else { return }
        pictureCheck = .waiting
        pictureVerdict = nil
        FilmLog.note("picture check: waiting for a practice swing")
        voice.say("Make a practice swing so I can check the picture.")
    }

    func end(viewModel: CaptureViewModel, modelContext: ModelContext) async {
        guard state != .idle else { return }
        await viewModel.endAutoDetectSession()
        state = .idle
        replaySwing = nil
        callTask?.cancel()
        callTask = nil
        awaitingCall = nil
        // A practice swing still being analysed is thrown away by its own task when that ends
        pictureCheck = nil
        UIApplication.shared.isIdleTimerDisabled = false
        let kept = savedSwings.filter { !pendingDeletion.contains($0.id) }.count
        voice.say(kept == 1 ? "Session over. One swing saved." : "Session over. \(kept) swings saved.")
        finishedSummary = kept
        // Let the last line finish before releasing the audio session
        try? await Task.sleep(for: .seconds(2.5))
        if state == .idle { voice.deactivate() }
        deleteFinishedPending(modelContext: modelContext)
    }

    // MARK: - Signals from CaptureViewModel

    /// The camera has lost sight of the golfer, or found them again. Said once each time it loses
    /// them: from the mat the screen is too small to read.
    func golferOutOfSight(_ isOut: Bool) {
        guard state == .ready else { return }
        FilmLog.note(isOut ? "the golfer is out of sight" : "the golfer is back in sight")
        if isOut { voice.say("I can't see you.") }
    }

    func recordingChanged(isRecording: Bool) {
        guard state != .idle else { return }
        if isRecording {
            state = .recording
            replaySwing = nil
            // The next swing has started: the question about the last one goes unanswered
            callTask?.cancel()
            callTask = nil
            awaitingCall = nil
        } else if state == .recording {
            state = .ready
        }
    }

    func swingSaved(_ swing: RecordedSwing, modelContext: ModelContext) {
        guard state != .idle else { return }
        if pictureCheck == .waiting {
            checkPicture(on: swing, modelContext: modelContext)
            return
        }
        pictureVerdict = nil
        savedSwings.append(swing)
        let number = Self.numberToday(of: swing, modelContext: modelContext)
        if CallItFirst.isOn {
            // The replay waits: the golfer says how it felt before seeing it
            awaitingCall = swing
            voice.say("Swing \(number). Good one?")
            callTask?.cancel()
            callTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(CallItFirst.seconds))
                guard !Task.isCancelled else { return }
                self?.call(nil, modelContext: modelContext)
            }
        } else {
            replaySwing = swing
            voice.say("Swing \(number) saved.")
        }
        watchForTempo(swing, number: number, modelContext: modelContext)
    }

    // MARK: - The practice swing

    /// The practice swing has been filmed. It is analysed like any swing, and its club path says
    /// whether the head stayed in the picture; then it is removed: it is not a swing to keep.
    /// It is never in `savedSwings`, never replayed and never counted.
    private func checkPicture(on swing: RecordedSwing, modelContext: ModelContext) {
        pictureCheck = .checking
        pictureVerdict = nil
        FilmLog.note("picture check: practice swing filmed, analysing")
        voice.say("Checking the picture.")
        // Holds the session until it ends, so the practice swing is removed even when the session
        // is ended or the screen closed meanwhile
        pictureTask = Task {
            // Analysis takes about 10 s. Wait for it to end rather than remove a swing that is
            // still being written to; after four minutes something is wrong, and it is left.
            for _ in 0 ..< 960 where swing.isProcessing {
                try? await Task.sleep(for: .milliseconds(250))
            }
            self.pictureTask = nil
            guard swing.modelContext != nil, !swing.isDeleted else { return }
            guard !swing.isProcessing else {
                FilmLog.note("picture check: the analysis did not end; the practice swing is left in the library")
                if self.pictureCheck == .checking { self.pictureCheck = nil }
                return
            }
            let verdict = Self.clubInFrame(swing)
            Self.remove(swing, modelContext: modelContext)
            FilmLog.note("picture check: \(verdict); practice swing removed")
            guard self.state != .idle, self.pictureCheck == .checking else { return }
            self.pictureVerdict = verdict
            // The check is over whatever it found: the golfer has been told once, and from here
            // every swing is filmed and kept. (Until 22 Nov 2026 a club that left the picture
            // set the check waiting again, and each swing made meanwhile was removed as another
            // practice swing: in a room too small for the swing, every swing of the session.)
            self.pictureCheck = nil
            self.voice.say(PracticeText.picture(verdict) + " Swing when you like.")
        }
    }

    /// Whether the club head stayed in the picture, from a swing's saved analysis
    static func clubInFrame(_ swing: RecordedSwing) -> ClubInFrame {
        guard let data = swing.clubs, let clubs = try? JSONDecoder().decode([ClubDetection].self, from: data) else {
            return .noClub
        }
        // With each head: when it was, whether it was measured, and the box the detector drew
        // round the club (a club cut off by the picture's edge shows only in that)
        return ClubInFrame.judge(clubs.compactMap(ClubInFrame.Seen.init))
    }

    // MARK: - Call it first

    /// "Call it first" (20 Nov 2026): after each swing the replay is held for a few seconds and
    /// the golfer says whether it felt like a good one, so every replay checks feel against real.
    /// The call is saved with the swing (`RecordedSwing.feelCall`).
    enum CallItFirst {
        static let key = "practice.callItFirst"
        static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        /// How long the replay waits for a call
        static let seconds: Double = 4
        static let question = "Was that a good one?"
        static let hint = "Volume up · yes    Volume down · no"
    }

    enum FeelCall: String {
        case good, not

        /// On the TV and in the session's summary
        var said: String {
            switch self {
            case .good: "You said: good"
            case .not: "You said: not good"
            }
        }
    }

    /// The golfer's call, or nil when the time ran out without one. Then the replay plays.
    func call(_ call: FeelCall?, modelContext: ModelContext) {
        guard let swing = awaitingCall else { return }
        callTask?.cancel()
        callTask = nil
        awaitingCall = nil
        // The swing may have been deleted, or a new swing may be recording, while the question stood
        guard swing.modelContext != nil, !swing.isDeleted else { return }
        if let call {
            swing.feelCall = call.rawValue
            try? modelContext.save()
            voice.say(call == .good ? "Good." : "Not good.", interrupting: true)
        }
        if state == .ready { replaySwing = swing }
    }

    /// How many of the session's swings the golfer called good
    var calledGood: Int {
        savedSwings.filter { $0.feelCall == FeelCall.good.rawValue }.count
    }

    /// The first button (volume down, an AirPods click): "no" while a call is awaited, otherwise
    /// the last swing again
    func firstButton(modelContext: ModelContext) {
        if awaitingCall != nil { call(.not, modelContext: modelContext) } else { replayAgain() }
    }

    /// The second button (volume up): "yes" while a call is awaited, otherwise keep the last swing
    func secondButton(modelContext: ModelContext) {
        if awaitingCall != nil { call(.good, modelContext: modelContext) } else { toggleKeep(modelContext: modelContext) }
    }

    // MARK: - Hands-free buttons

    /// Hands-free buttons (20 Nov 2026): the phone is on a tripod out of reach, so the phone's
    /// volume buttons and an AirPods click act on the last swing of the session.
    enum HandsFree {
        /// Whether the buttons act. Remembered; on by default.
        static let key = "practice.handsFree"
        static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        /// What the TV says the buttons do
        static let hint = "Click · again    Volume up · keep"
    }

    /// The first button (an AirPods click, volume down): show the last swing again, from its start
    func replayAgain() {
        guard state == .ready, let last = savedSwings.last else { return }
        replaySwing = last
        replayAgainCount += 1
    }

    /// The second button (volume up): keep the last swing, which stars it; again takes the star off
    @discardableResult
    func toggleKeep(modelContext: ModelContext) -> Bool? {
        guard state != .idle, let last = savedSwings.last else { return nil }
        last.isFavorite.toggle()
        try? modelContext.save()
        voice.say(last.isFavorite ? "Kept." : "Not kept.", interrupting: true)
        return last.isFavorite
    }

    /// Delete from the replay. Analysis may still be writing to the swing, so a swing that is
    /// still processing is removed when its analysis ends.
    func delete(_ swing: RecordedSwing, modelContext: ModelContext) {
        if replaySwing?.id == swing.id { replaySwing = nil }
        if awaitingCall?.id == swing.id {
            callTask?.cancel()
            callTask = nil
            awaitingCall = nil
        }
        savedSwings.removeAll { $0.id == swing.id }
        if swing.isProcessing {
            pendingDeletion.insert(swing.id)
        } else {
            Self.remove(swing, modelContext: modelContext)
        }
        voice.say("Deleted.", interrupting: true)
    }

    // MARK: - Private

    private func watchForTempo(_ swing: RecordedSwing, number: Int, modelContext: ModelContext) {
        tempoWatchTasks[swing.id]?.cancel()
        tempoWatchTasks[swing.id] = Task { [weak self] in
            // Analysis takes ~10 s; give up after 60 s
            for _ in 0 ..< 240 where swing.isProcessing {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            guard let self else { return }
            self.tempoWatchTasks[swing.id] = nil
            if self.pendingDeletion.contains(swing.id) {
                self.pendingDeletion.remove(swing.id)
                Self.remove(swing, modelContext: modelContext)
                return
            }
            guard self.state != .idle, !swing.isProcessing,
                  let ratio = swing.decodedMetrics?.tempoRatio, ratio.isFinite, ratio > 0 else { return }
            self.voice.say("Swing \(number). Tempo \(Self.spokenRatio(Double(ratio))).")
        }
    }

    private func deleteFinishedPending(modelContext: ModelContext) {
        // Anything still pending is handled by its tempo watcher when analysis ends
        for id in pendingDeletion where tempoWatchTasks[id] == nil {
            if let swing = try? modelContext.fetch(FetchDescriptor<RecordedSwing>(predicate: #Predicate { $0.id == id })).first {
                Self.remove(swing, modelContext: modelContext)
            }
            pendingDeletion.remove(id)
        }
    }

    private static func remove(_ swing: RecordedSwing, modelContext: ModelContext) {
        // Saved as gone before its video is removed, as everywhere else
        SwingDeletion.delete(swing, in: modelContext)
    }

    /// Matches the Swings tab, which numbers each day's swings from 1 in recording order.
    static func numberToday(of swing: RecordedSwing, modelContext: ModelContext) -> Int {
        let start = Calendar.current.startOfDay(for: swing.recordedAt)
        let end = swing.recordedAt
        let descriptor = FetchDescriptor<RecordedSwing>(
            predicate: #Predicate { $0.recordedAt >= start && $0.recordedAt <= end }
        )
        return max(1, (try? modelContext.fetchCount(descriptor)) ?? 1)
    }

    /// 3.4 → "3 and a half to one"
    static func spokenRatio(_ ratio: Double) -> String {
        // To the nearest half, as the screen writes it (20 Nov 2026; it read out a decimal)
        SwingObservations.Tempo.spoken(ratio).replacingOccurrences(of: "to 1", with: "to one")
    }
}

// MARK: - FilmAudio

/// The phone's audio while the filming screen is up: one set-up that the camera's microphone and
/// the spoken prompts share.
///
/// Until 20 Nov 2026 the camera set the audio up for recording by itself, and starting a session
/// then switched it to playback only for the voice, which can take the microphone away from a
/// running camera. Now it is set once, for playing and recording together, and nothing switches it.
@MainActor
enum FilmAudio {
    /// Play and record; prompts come from the speaker (or headphones), with the silent switch on
    /// too, and music from another app keeps playing.
    static func activate() {
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP])
            try audio.setActive(true)
        } catch {
            FilmLog.note("audio set-up failed: \(error.localizedDescription); trying the plain one")
            // The plainest set-up that still records and plays: without it the camera, which no
            // longer sets the audio up itself, would have no microphone
            do {
                try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                try audio.setActive(true)
            } catch {
                FilmLog.note("plain audio set-up failed too: \(error.localizedDescription)")
            }
        }
    }

    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
}

// MARK: - PracticeVoice

/// Spoken prompts during a session. They play through the filming screen's audio (`FilmAudio`).
@MainActor
final class PracticeVoice {
    private let synthesizer = AVSpeechSynthesizer()

    private var isEnabled: Bool {
        UserDefaults.standard.object(forKey: PracticePreferences.voicePromptsKey) as? Bool ?? true
    }

    func activate() {
        guard isEnabled else { return }
        // Already set when the screen opened; set again in case something else changed it
        FilmAudio.activate()
    }

    /// Stops speaking. The audio stays as it is: the camera's microphone is still using it, and
    /// the filming screen lets it go when it closes.
    func deactivate() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    func say(_ text: String, interrupting: Bool = false) {
        guard isEnabled else { return }
        if interrupting { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: text)
        utterance.volume = 1
        synthesizer.speak(utterance)
    }
}

// MARK: - DeviceLevelMonitor

/// Whether the phone is upright and square, from gravity. A tilted phone skews every line the
/// app draws (plane, club path), and it is the easiest setup mistake to fix before the session.
@MainActor
@Observable
final class DeviceLevelMonitor {
    /// Side-to-side tilt in degrees (0 = upright portrait).
    private(set) var rollDegrees: Double = 0
    /// Forward/back tilt in degrees (0 = screen vertical).
    private(set) var pitchDegrees: Double = 0
    private(set) var isAvailable = false

    private let motion = CMMotionManager()

    var isLevel: Bool {
        isAvailable && abs(rollDegrees) <= 3 && abs(pitchDegrees) <= 12
    }

    func start() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 15
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let gravity = data?.gravity else { return }
            MainActor.assumeIsolated {
                // Portrait upright: gravity ≈ (0, −1, 0)
                self.rollDegrees = atan2(gravity.x, -gravity.y) * 180 / .pi
                self.pitchDegrees = asin(max(-1, min(1, gravity.z))) * 180 / .pi
                self.isAvailable = true
            }
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
    }
}
