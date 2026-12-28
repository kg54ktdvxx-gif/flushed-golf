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
    /// The training focus this session's swings are judged against, as it was at the start; nil
    /// with none set (Docs/COACH_LOOP_PLAN_2026-12-01.md, change B)
    private(set) var focus: CoachingNote.Focus?
    /// This session's reps against the focus: those that counted, and those that could be judged
    private(set) var repsMet = 0
    private(set) var repsJudged = 0

    /// Swings the golfer deleted from the replay while analysis was still running; removed once it ends.
    private var pendingDeletion: Set<UUID> = []
    private var tempoWatchTasks: [UUID: Task<Void, Never>] = [:]

    let voice: PracticeVoice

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

    private(set) var pictureCheck: PictureCheck? {
        // The practice swing's check waits on its analysis: never held for a pause
        didSet { AnalysisPacing.shared.practiceCheckPending = pictureCheck != nil }
    }
    /// What the last practice swing showed. Stays up until the next swing is saved.
    private(set) var pictureVerdict: ClubInFrame?
    private var pictureTask: Task<Void, Never>?

    /// The camera's rate the golfer knows of: what the screen showed when the session started,
    /// then what was last said
    private var announcedRate: Double = PracticeText.fullFrameRate
    private let heatLog = HeatLog()
    /// The voice said the phone was hot: it will say when it cools
    private var warnedOfHeat = false
    /// The cue said after the last swing analysed, so the same one is said shorter next time
    private var lastCue: Cue?
    /// The golfer is standing to the ball (`addressChanged`)
    private var golferAtAddress = false
    /// The camera has stopped sending pictures (`cameraStopped`)
    private var cameraIsBlind = false
    /// This session's swings that could not be saved
    private(set) var notSaved = 0
    /// "A swing wasn't saved." is waiting to be said: a second one waiting would say no more
    private var notSavedWaiting = false
    /// The session is over but its last lines are still being said: the last swing can still fail to save
    private var isEnding = false

    init() { voice = PracticeVoice() }

    /// For tests: a session part-way through
    init(state: State, savedSwings: [RecordedSwing], voice: PracticeVoice = PracticeVoice()) {
        self.voice = voice
        self.state = state
        self.savedSwings = savedSwings
    }

    // MARK: - Session

    /// - Parameter practiceSwingFirst: The first swing is a practice swing: it is analysed to
    ///   see that the club stays in the picture, then thrown away.
    func start(viewModel: CaptureViewModel, practiceSwingFirst: Bool = false, focus: CoachingNote.Focus? = nil) {
        guard state == .idle else { return }
        savedSwings = []
        finishedSummary = nil
        replaySwing = nil
        pictureVerdict = nil
        state = .ready
        lastCue = nil
        notSaved = 0
        notSavedWaiting = false
        self.focus = focus
        repsMet = 0
        repsJudged = 0
        // A rate already lowered before the start was on the screen's chip: not said again
        announcedRate = viewModel.filmingFrameRate
        UIApplication.shared.isIdleTimerDisabled = true
        voice.activate()
        viewModel.beginAutoDetectSession()
        // The heat and what makes it, every 30 s; the trials of 28 Nov 2026
        AnalysisPacing.shared.sessionActive = true
        ScreenDimmer.shared.sessionStarted()
        heatLog.start { [weak viewModel] in
            HeatLog.describe(
                frameRate: viewModel?.filmingFrameRate ?? 0,
                looksPerSecond: viewModel?.looksPerSecond ?? 0,
                analysesRunning: viewModel?.analysesRunning ?? 0,
                tvShowing: TVDisplayModel.shared.isShowing
            )
        }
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
        isEnding = true
        defer { isEnding = false }
        await viewModel.endAutoDetectSession()
        state = .idle
        replaySwing = nil
        callTask?.cancel()
        callTask = nil
        awaitingCall = nil
        // A practice swing still being analysed is thrown away by its own task when that ends
        pictureCheck = nil
        UIApplication.shared.isIdleTimerDisabled = false
        AnalysisPacing.shared.sessionActive = false
        AnalysisPacing.shared.practiceCheckPending = false
        ScreenDimmer.shared.stop()
        heatLog.stop()
        let kept = savedSwings.filter { !pendingDeletion.contains($0.id) }.count
        voice.golferBusy = false
        voice.say((kept == 1 ? "Session over. One swing saved." : "Session over. \(kept) swings saved.")
            + (focus != nil && repsJudged > 0 ? " \(repsMet) of \(repsJudged) counted." : ""))
        finishedSummary = kept
        // Let the line in progress and the last line finish before releasing the audio session
        // (it was a fixed 2.5 s, which cut a tempo line still being said: 29 Nov 2026)
        for _ in 0 ..< 100 where !voice.isQuiet {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if state == .idle { voice.deactivate() }
        deleteFinishedPending(modelContext: modelContext)
    }

    // MARK: - Signals from CaptureViewModel

    /// The camera has lost sight of the golfer, or found them again. Said once each time it loses
    /// them: from the mat the screen is too small to read.
    /// The camera's rate changed with the phone's heat. During a session it is said once per
    /// change, after anything being said; outside one it is only remembered, and the chip shows it.
    /// Returns what was said, for tests.
    @discardableResult
    func filmingRateChanged(to rate: Double) -> String? {
        let previous = announcedRate
        announcedRate = rate
        guard state != .idle, let line = PracticeText.heatLine(rate: rate, previous: previous, warned: warnedOfHeat) else { return nil }
        // A warning said is taken back when the phone has cooled to the full rate
        if rate < previous { warnedOfHeat = true }
        if rate >= PracticeText.fullFrameRate { warnedOfHeat = false }
        FilmLog.note("said: " + line)
        voice.say(line)
        return line
    }

    func golferOutOfSight(_ isOut: Bool) {
        guard state == .ready else { return }
        FilmLog.note(isOut ? "the golfer is out of sight" : "the golfer is back in sight")
        if isOut { voice.say("I can't see you.") }
    }

    /// The golfer stood to the ball, or left it: nothing new is said while they are at address
    func addressChanged(isInAddress: Bool) {
        golferAtAddress = isInAddress
        updateVoice()
    }

    /// Nothing new is said while the golfer is at address or swinging. With no pictures coming both
    /// are only what was last seen, and would keep the voice quiet for good.
    private func updateVoice() {
        voice.golferBusy = state != .idle && !cameraIsBlind && (golferAtAddress || state == .recording)
    }

    /// The camera has stopped sending pictures during a session, or they are back. Said once each
    /// time it stops: the screen says so too, but can't be read from the mat.
    func cameraStopped(_ isBlind: Bool) {
        guard isBlind != cameraIsBlind else { return }
        cameraIsBlind = isBlind
        updateVoice()
        if isBlind, state != .idle { voice.say("The camera has stopped. Check your phone.") }
    }

    /// A swing was filmed but could not be saved
    func swingNotSaved() {
        guard state != .idle || isEnding else { return }
        if pictureCheck == .waiting {
            // The practice swing itself: it is never kept, and without another the next real
            // swing would be taken for it and removed
            voice.say("That one didn't record. Make another practice swing.")
            return
        }
        notSaved += 1
        guard !notSavedWaiting else { return }
        notSavedWaiting = true
        // "A swing", not "that swing": it may have to wait until after the next one
        voice.say("A swing wasn't saved.", onStart: { [weak self] in self?.notSavedWaiting = false })
    }

    func recordingChanged(isRecording: Bool) {
        guard state != .idle else { return }
        AnalysisPacing.shared.recording(isRecording)
        defer { updateVoice() }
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
            callTask?.cancel()
            callTask = nil
            // The window to answer starts when the question is heard, not when it is queued: behind
            // a long line it was heard after its window had closed (29 Nov 2026). Late (the next
            // swing has begun), it is not asked.
            voice.say(
                "Swing \(number). Good one?", kind: .feedback,
                isStale: { [weak self] in self?.awaitingCall?.id != swing.id },
                onStart: { [weak self] in
                    guard let self, self.awaitingCall?.id == swing.id else { return }
                    self.callTask = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(CallItFirst.seconds))
                        guard !Task.isCancelled else { return }
                        self?.call(nil, modelContext: modelContext)
                    }
                },
                onDrop: { [weak self] in
                    guard let self, self.awaitingCall?.id == swing.id else { return }
                    self.call(nil, modelContext: modelContext)
                }
            )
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
        /// The buttons, and the way past the question: a click plays the replay with nothing saved
        static let hint = "Volume up · yes    Volume down · no\nAirPods click · skip"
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
            voice.say(call == .good ? "Good." : "Not good.", kind: .confirmation)
        }
        if state == .ready { replaySwing = swing }
    }

    /// How many of the session's swings the golfer called good
    var calledGood: Int {
        savedSwings.filter { $0.feelCall == FeelCall.good.rawValue }.count
    }

    /// An AirPods click: the replay. While a call is awaited it skips the question and saves no
    /// answer; until 25 Dec 2026 it saved "not good", though the menu says a click replays.
    func airPodsClick(modelContext: ModelContext) {
        if awaitingCall != nil { call(nil, modelContext: modelContext) } else { replayAgain() }
    }

    /// The first button (volume down): "no" while a call is awaited, otherwise the last swing again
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
        voice.say(last.isFavorite ? "Kept." : "Not kept.", kind: .confirmation)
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
        voice.say("Deleted.", kind: .confirmation)
    }

    // MARK: - Private

    private func watchForTempo(_ swing: RecordedSwing, number: Int, modelContext: ModelContext) {
        tempoWatchTasks[swing.id]?.cancel()
        tempoWatchTasks[swing.id] = Task { [weak self] in
            // Analysis takes ~10 s; give up after 60 s. With a training focus, wait as long as the
            // session runs (up to 10 min): the rep is counted however late its analysis ends, and
            // a line that comes too late is dropped as out of date (seen on the simulator, 1 Dec
            // 2026: an analysis that took 2 min was never judged)
            let limit = self?.focus == nil ? 240 : 2_400
            for _ in 0 ..< limit where swing.isProcessing {
                if limit > 240, self?.state == .idle { break }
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
            // Analysed after the session (Eco Mode): no tempo line during it, and none late at its
            // end; the batch's end says one line for all of them (`AnalysisPacing.batchSummary`)
            guard EcoMode.analysisTiming != .afterSession else { return }
            // With a training focus, one line for the rep instead of the tempo cue
            if let focus = self.focus {
                await self.sayRep(swing, focus: focus, modelContext: modelContext)
                return
            }
            guard self.state != .idle, !swing.isProcessing else { return }
            // With Call It First, the tempo comes after the call (or its window), not over it
            for _ in 0 ..< 60 where self.awaitingCall?.id == swing.id {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            // Deleted while the call was awaited
            guard swing.modelContext != nil, !swing.isDeleted else { return }
            // Said only while it is news: not once a later swing has been saved, nor after the end
            let id = swing.id
            let isStale: () -> Bool = { [weak self] in
                guard let self else { return true }
                return self.state == .idle || self.savedSwings.last?.id != id
            }
            guard let ratio = swing.decodedMetrics?.tempoRatio, ratio.isFinite, ratio > 0 else {
                // Said, so silence never leaves the golfer wondering (25 Dec 2026). Not of an
                // analysis stopped part way: that one is finished later.
                if !AnalysisPacing.shared.abandoned.contains(id) {
                    self.voice.say(Self.noTempoLine, kind: .feedback, isStale: isStale)
                }
                return
            }
            // One cue from what was measured well: the tempo against the band and the golfer's own
            // (the owner, 25 Nov 2026: "Shot seven, good shot" should help instead)
            let cue = Self.coachCue(for: swing, modelContext: modelContext)
            self.voice.say(
                Self.coachLine(number: number, ratio: Double(ratio), cue: cue, previous: self.lastCue),
                kind: .feedback, isStale: isStale
            )
            self.lastCue = cue
        }
    }

    /// In place of the tempo, for a swing analysed without one
    static let noTempoLine = "No tempo for that one."

    // MARK: - The cue after each swing

    /// What the voice tells the golfer once a swing is analysed
    enum Cue: Equatable {
        case quick, slow, good

        var said: String {
            switch self {
            case .quick: "Smooth back."
            case .slow: "Keep it moving."
            case .good: "Good tempo."
            }
        }

        /// Said the second time running, so it does not drone
        var again: String {
            switch self {
            case .quick: "Again, smooth back."
            case .slow: "Again, keep it moving."
            case .good: "Good again."
            }
        }
    }

    /// The cue for a tempo: quick or slow against the usual band for the club, or half a point or
    /// more off the golfer's own usual (`TempoAgainstOwn`); otherwise good. Head steadiness and the
    /// follow-through are not measured, so nothing is said of them.
    static func coachCue(ratio: Double, backswing: TimeInterval, downswing: TimeInterval, club: SimplifiedClubCategory?, usual: Double?) -> Cue {
        switch SwingObservations.Tempo(ratio: ratio, backswing: backswing, downswing: downswing, club: club).band {
        case .quickBackswing: return .quick
        case .slowBackswing: return .slow
        case .usual: break
        }
        if let usual, TempoAgainstOwn.isOffOwn(ratio, usual: usual) {
            return ratio < usual ? .quick : .slow
        }
        return .good
    }

    /// "Three to one. Smooth back.": one short line, about 2.5 s, said before the next address
    /// (29 Nov 2026; it was "Swing 7. Tempo 3 to one. Smooth back, then let it go.", up to 6.5 s,
    /// and ran into the next swing). The number is on the screen; `number` stays for the film log.
    static func coachLine(number: Int, ratio: Double, cue: Cue, previous: Cue?) -> String {
        "\(spokenRatio(ratio).capitalizedFirst). " + (cue == previous ? cue.again : cue.said)
    }

    /// Judges the swing against the focus from its own measurements, counts it, and says one line:
    /// "3, in range. 4 of 6." A swing whose figure wasn't measured is "Not seen." and is
    /// not counted either way.
    private func sayRep(_ swing: RecordedSwing, focus: CoachingNote.Focus, modelContext: ModelContext) async {
        guard state != .idle, !swing.isProcessing else { return }
        let measure = await RepMeasures.load([swing], in: modelContext)[swing.id] ?? RepMeasure()
        guard state != .idle, !pendingDeletion.contains(swing.id) else { return }
        // With Call It First, the line comes after the call (or its window), not over it
        for _ in 0 ..< 60 where awaitingCall?.id == swing.id {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
        }
        let outcome = TrainingRules.judge(focus, measure)
        if outcome != .notJudged { repsJudged += 1 }
        if outcome == .met { repsMet += 1 }
        FilmLog.note("rep against \(focus.rawValue): \(outcome.rawValue), \(repsMet) of \(repsJudged)")
        voice.say(
            Self.repLine(focus: focus, outcome: outcome, measure: measure, met: repsMet, judged: repsJudged), kind: .feedback,
            isStale: { [weak self] in
                guard let self else { return true }
                return self.state == .idle || self.savedSwings.last?.id != swing.id
            }
        )
    }

    /// "3, in range. 4 of 6." / "Over the top. 2 of 5." / "Not seen. 2 of 5.": one short
    /// line, as the 29 Nov 2026 voice rules ask
    static func repLine(focus: CoachingNote.Focus, outcome: RepOutcome, measure: RepMeasure, met: Int, judged: Int) -> String {
        var said = TrainingRules.spokenOutcome(focus, outcome, measure: measure)
        if outcome != .notJudged, focus == .tempoQuick || focus == .tempoSlow, let ratio = measure.tempoRatio {
            // "3 and a half", without "to one": with a tempo focus the number can only be the tempo,
            // and the line stays within the 29 Nov rule's ten words
            let number = SwingObservations.Tempo.spoken(ratio).replacingOccurrences(of: " to 1", with: "")
            said = number.capitalizedFirst + ", " + said.prefix(1).lowercased() + said.dropFirst()
        }
        return judged > 0 ? said + " \(met) of \(judged)." : said
    }

    private static func coachCue(for swing: RecordedSwing, modelContext: ModelContext) -> Cue {
        guard let this = TempoAgainstOwn.Sample(swing) else { return .good }
        let since = swing.recordedAt.addingTimeInterval(-TempoAgainstOwn.window)
        let end = swing.recordedAt
        let descriptor = FetchDescriptor<RecordedSwing>(predicate: #Predicate { $0.recordedAt >= since && $0.recordedAt <= end })
        let others = ((try? modelContext.fetch(descriptor)) ?? []).compactMap(TempoAgainstOwn.Sample.init)
        // Off the usual only where the review says so too
        let own = TempoAgainstOwn.make(this: this, others: others)
        let usual = own.cue == nil ? nil : own.usual?.ratio
        return coachCue(
            ratio: this.ratio, backswing: this.backswing, downswing: this.downswing,
            club: swing.club.flatMap(SimplifiedClubCategory.init(rawValue:)), usual: usual
        )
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
            if FilmingTrials.echoCancelledInput, activateWithEchoCancelledInput(audio) { return }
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

    /// The trial of iOS's echo-cancelled input (item 3 (a) of the feedback plan of 28 Nov 2026):
    /// the microphone without the speaker's sound, "tuned for a wider range of audio signals" than
    /// voice processing, on some 2024 and later iPhones, and only in the default mode. Whether the
    /// strike survives it, and whether the default mode changes the microphone's rate or timing,
    /// is to be measured on the phone before it is kept (the film log says what it got). False:
    /// not available here, and the usual set-up is used.
    private static func activateWithEchoCancelledInput(_ audio: AVAudioSession) -> Bool {
        do {
            try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP])
            guard audio.isEchoCancelledInputAvailable else {
                FilmLog.note("echo-cancelled input: not available on this phone or route; the usual audio set-up")
                return false
            }
            try audio.setPrefersEchoCancelledInput(true)
            try audio.setActive(true)
            FilmLog.note(
                "echo-cancelled input: asked for, \(audio.isEchoCancelledInputEnabled ? "on" : "NOT on"); "
                    + "\(Int(audio.sampleRate)) samples a second, mode default"
            )
            return true
        } catch {
            FilmLog.note("echo-cancelled input failed: \(error.localizedDescription); the usual audio set-up")
            try? audio.setPrefersEchoCancelledInput(false)
            return false
        }
    }
}

// MARK: - PracticeVoice

/// Spoken prompts during a session. They play through the filming screen's audio (`FilmAudio`).
///
/// One line at a time, from a queue of its own (the owner, 29 Nov 2026: "the audio feedback from
/// each swing is often still talking but the swing has finished, so it gets cut off mid sentence").
/// Docs/FEEDBACK_PLAN_2026-11-29.md, item 3:
/// - a line being said is never cut off;
/// - nothing new starts while the golfer is at address or swinging (`golferBusy`): a prompt waits;
/// - feedback about a swing (`.feedback`) is said only while it is still news: when its turn comes
///   and the golfer is at address again, or it has gone stale, it is dropped, not said late, and
///   the film log says so. A line running into a swing would also be silenced in that swing's
///   sound (`AppSoundQuiet`), so dropping it keeps the strike;
/// - a confirmation of a press ("Good.", "Kept.", "Deleted.") is said next, after the line in
///   progress, and the feedback queued behind it is dropped.
@MainActor
final class PracticeVoice {
    enum Kind { case prompt, feedback, confirmation }

    struct Line {
        let text: String
        let kind: Kind
        /// Asked when the line's turn comes: true and the line is dropped
        var isStale: () -> Bool = { false }
        /// When it is heard: the moment `AVSpeechSynthesizer` starts saying it
        var onStart: (() -> Void)?
        /// When it is dropped without being said
        var onDrop: (() -> Void)?
    }

    private let synthesizer = AVSpeechSynthesizer()
    /// When each prompt was spoken, to keep it out of the swings' sound, and when it ends
    private let spokenTimes = SpokenTimes()
    /// Tests speak through this instead of the synthesizer, and call `lineStarted` and `lineEnded`
    private let testSpeaker: ((String) -> Void)?

    private var queue: [Line] = []
    private var speaking: Line?
    /// The lines dropped as late, for tests
    private(set) var dropped: [String] = []

    /// The golfer is at address or swinging: nothing new starts until they are not
    var golferBusy = false {
        didSet { if !golferBusy { next() } }
    }

    /// Nothing being said or waiting
    var isQuiet: Bool { speaking == nil && queue.isEmpty }

    init(testSpeaker: ((String) -> Void)? = nil) {
        self.testSpeaker = testSpeaker
        synthesizer.delegate = spokenTimes
        spokenTimes.onStart = { [weak self] in self?.lineStarted() }
        spokenTimes.onEnd = { [weak self] in self?.lineEnded() }
    }

    private var isEnabled: Bool {
        UserDefaults.standard.object(forKey: PracticePreferences.voicePromptsKey) as? Bool ?? true
    }

    func activate() {
        guard isEnabled else { return }
        // Already set when the screen opened; set again in case something else changed it
        FilmAudio.activate()
    }

    /// Stops speaking and forgets what was waiting. The audio stays as it is: the camera's
    /// microphone is still using it, and the filming screen lets it go when it closes.
    func deactivate() {
        queue.removeAll()
        speaking = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    func say(_ text: String, kind: Kind = .prompt, isStale: @escaping () -> Bool = { false }, onStart: (() -> Void)? = nil, onDrop: (() -> Void)? = nil) {
        // With the voice off nothing is said, and what waits on a line being heard goes on now
        // (the window to answer "Good one?" still opens)
        guard isEnabled else {
            onStart?()
            return
        }
        let line = Line(text: text, kind: kind, isStale: isStale, onStart: onStart, onDrop: onDrop)
        if kind == .confirmation {
            // Said next: what was queued about a swing is out of date once the golfer has pressed
            for waiting in queue where waiting.kind != .prompt {
                waiting.onDrop?()
            }
            queue.removeAll { $0.kind != .prompt }
            queue.insert(line, at: 0)
        } else {
            queue.append(line)
        }
        next()
    }

    /// The synthesizer started the line in progress
    func lineStarted() {
        speaking?.onStart?()
    }

    /// The line in progress ended (said or cancelled)
    func lineEnded() {
        speaking = nil
        next()
    }

    private func next() {
        guard speaking == nil else { return }
        while let line = queue.first {
            if line.kind == .feedback, golferBusy || line.isStale() {
                queue.removeFirst()
                dropped.append(line.text)
                FilmLog.note("voice: dropped a late line (\(golferBusy ? "golfer at address" : "out of date")): \(line.text)")
                line.onDrop?()
                continue
            }
            if golferBusy, line.kind == .prompt { return }
            queue.removeFirst()
            speaking = line
            if let testSpeaker {
                testSpeaker(line.text)
            } else {
                let utterance = AVSpeechUtterance(string: line.text)
                utterance.volume = 1
                // The voice chosen in Settings › Voice; otherwise the best on the phone, not the basic
                // one (the owner, 25 Nov 2026: "very robotic"), or their Read & Speak voice if chosen
                let chosen = UserDefaults.standard.string(forKey: PracticePreferences.voiceIdentifierKey)
                    .flatMap(AVSpeechSynthesisVoice.init(identifier:))
                utterance.voice = chosen ?? Self.bestVoice
                utterance.prefersAssistiveTechnologySettings = chosen == nil
                synthesizer.speak(utterance)
            }
            return
        }
    }

    /// Premium, then Enhanced, then the default, in the phone's own English
    static var bestVoice: AVSpeechSynthesisVoice? { voice }

    private static let voice: AVSpeechSynthesisVoice? = {
        // Never a novelty voice (Zarvox, Wobble…) or the golfer's Personal Voice
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
            .map {
            VoiceChoice.Candidate(identifier: $0.identifier, language: $0.language, quality: $0.quality.rawValue)
        }
        let wanted = Locale.current.identifier(.bcp47)
        guard let id = VoiceChoice.best(of: voices, for: wanted) else { return AVSpeechSynthesisVoice(language: wanted) }
        return AVSpeechSynthesisVoice(identifier: id)
    }()
}

/// Which installed voice speaks: the highest quality in the phone's language, its own region
/// first. Apart from `PracticeVoice` so it can be tested without voices installed.
enum VoiceChoice {
    struct Candidate: Equatable {
        let identifier: String
        /// "en-GB"
        let language: String
        /// `AVSpeechSynthesisVoiceQuality.rawValue`: 1 default, 2 enhanced, 3 premium
        let quality: Int
    }

    static func best(of voices: [Candidate], for wanted: String) -> String? {
        let parts = wanted.split(separator: "-")
        guard let language = parts.first.map(String.init) else { return nil }
        let region = parts.count > 1 ? String(parts[parts.count - 1]) : nil
        let speaking = voices.filter { $0.language.split(separator: "-").first.map(String.init) == language }
        return speaking.max { lhs, rhs in
            let left = (lhs.quality, region.map { lhs.language.hasSuffix("-" + $0) } == true ? 1 : 0)
            let right = (rhs.quality, region.map { rhs.language.hasSuffix("-" + $0) } == true ? 1 : 0)
            return left < right
        }?.identifier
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

// MARK: - EcoMode

/// Eco Mode, a switch in Settings, off by default (the owner, 29 Nov 2026: "Could we have a Eco Mode
/// in settings that adds all these battery saving features when the user chooses it? Default will
/// be the current app settings with no manipulation"). On, it keeps the phone cooler in the sun:
/// - swings are analysed after the session, not while filming goes on;
/// - the pose check looks fewer times a second between swings when the phone is warm (12, not 15);
/// - the screen dims sooner and darker.
/// It never changes what is captured: the frame rate and the bit rate are the same either way
/// ("I never want to reduce what we capture"). Plan: Docs/USER_FEEDBACK_PLAN_2026-11-28.md.
enum EcoMode {
    static let key = "eco_mode"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// When a kept swing is analysed during a session
    static var analysisTiming: FilmingTrials.AnalysisTiming {
        FilmingTrials.analysisTimingOverride ?? (isOn ? .afterSession : .straightAway)
    }

    /// Fewer pose-check looks when warm
    static var slowerLooksWhenHot: Bool { isOn }

    /// Seconds without a touch before the screen dims, and how far
    static var dimAfter: Double { isOn ? 5 : 10 }
    static var dimLevel: CGFloat { isOn ? 0.08 : 0.15 }

    /// One line for the film log, so a session says how it was filmed
    static var summary: String {
        "Eco Mode \(isOn ? "on" : "off"): analysis \(analysisTiming.title.lowercased()), "
            + "\(slowerLooksWhenHot ? "fewer" : "the usual") body looks between swings when hot, "
            + "screen dims after \(Int(dimAfter)) s to \(Int(dimLevel * 100))%"
            + (FilmingTrials.echoCancelledInput ? ", echo-cancelled microphone (development)" : "")
    }
}

// MARK: - FilmingTrials

/// Switches for development builds only (Guideline 2.3.1: no hidden features in the App Store
/// build). Until 29 Nov 2026 they were in the optimised build behind seven taps on Version; the
/// switches the owner kept became the defaults and Eco Mode, and the lower bit rate went.
enum FilmingTrials {
    /// When a kept swing is analysed during a session (`AnalysisPacing`)
    enum AnalysisTiming: String, CaseIterable, Identifiable {
        case straightAway
        case inPausesWhenHot
        case afterSession

        var id: String { rawValue }

        var title: String {
            switch self {
            case .straightAway: "Straight Away"
            case .inPausesWhenHot: "In Pauses When Hot"
            case .afterSession: "After the Session"
            }
        }
    }

    static let analysisTimingKey = "trial_analysis_timing"
    static let echoCancelledInputKey = "trial_echo_cancelled_input"

    /// A development build's choice of analysis timing, over Eco Mode's; never in the App Store build
    static var analysisTimingOverride: AnalysisTiming? {
        #if DEBUG
            UserDefaults.standard.string(forKey: analysisTimingKey).flatMap(AnalysisTiming.init(rawValue:))
        #else
            nil
        #endif
    }

    /// The microphone takes out the speaker's sound (iOS's echo-cancelled input), where the phone
    /// has it; it needs the audio's default mode instead of video recording. Off; development only.
    static var echoCancelledInput: Bool {
        #if DEBUG
            UserDefaults.standard.bool(forKey: echoCancelledInputKey)
        #else
            false
        #endif
    }
}

// MARK: - AppSounds

/// When the app makes a sound during a session, so the recorder can keep it out of the swings'
/// sound (users' feedback, 28 Nov 2026, item 3). The voice and the "saved" beep report here; the
/// camera, while it runs, is told (`CameraService.appSoundBegan`).
@MainActor
enum AppSounds {
    /// Set while the filming screen's camera runs
    static weak var camera: CameraService?

    /// Host-clock seconds, the clock the camera's stamps are reckoned from
    static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    /// How long a sound takes to leave the speaker (Bluetooth adds about 0.15 to 0.25 s), read
    /// from the route in use, and how long the room rings after it
    static var outputDelay: Double {
        let audio = AVAudioSession.sharedInstance()
        return audio.outputLatency + audio.ioBufferDuration
    }

    static let roomTail: Double = 0.3

    /// A sound that has begun: its start on the camera's clock, as the camera worked it out
    /// (nil without a running camera). The end is given this exact start back.
    struct Began {
        let cameraStart: Double?
        let host: Double
    }

    /// A sound began: silence the microphone from now, open-ended until `ended` says when it stopped
    static func began(_ what: String) -> Began {
        let host = now
        return Began(cameraStart: camera?.appSoundBegan(atHost: host), host: host)
    }

    /// The sound that began as `began` said stopped at `endedAtHost` (now by default): silenced to
    /// there plus the speaker's delay and the room's ring, and said in the film log
    static func ended(_ what: String, began: Began, endedAtHost: Double? = nil) {
        guard let start = began.cameraStart else { return }
        camera?.appSoundEnded(what, startedAt: start, endedAtHost: endedAtHost ?? now, padding: outputDelay + roomTail)
    }

    /// A short sound of known length: the "saved" beep
    static func played(_ what: String, lasting seconds: Double) {
        let start = began(what)
        ended(what, began: start, endedAtHost: start.host + seconds)
    }
}

/// Tells `AppSounds` when each prompt starts and stops being spoken
@MainActor
final class SpokenTimes: NSObject, AVSpeechSynthesizerDelegate {
    private var started: [ObjectIdentifier: (text: String, began: AppSounds.Began)] = [:]
    /// The voice's own queue is told when a line starts and ends (`PracticeVoice`)
    var onStart: (() -> Void)?
    var onEnd: (() -> Void)?

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        let text = utterance.speechString
        Task { @MainActor in
            self.started[key] = (text, AppSounds.began(text))
            self.onStart?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish(utterance)
    }

    private nonisolated func finish(_ utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        Task { @MainActor in
            if let start = self.started.removeValue(forKey: key) { AppSounds.ended(start.text, began: start.began) }
            self.onEnd?()
        }
    }
}

// MARK: - ScreenDimmer

/// Dims the screen during a session after 10 s without a touch (users' feedback, 28 Nov 2026: the
/// heat warning comes quickly in the sun, where the screen runs at its brightest; for everyone
/// since 29 Nov, the owner: "Dimming the screen should be default"). Eco Mode dims sooner and
/// darker (`EcoMode.dimAfter`, `dimLevel`). A touch brings
/// the golfer's own brightness back at once, and so do the end of the session, leaving the screen
/// and the app going inactive: iOS keeps a brightness an app set after the app has gone.
@MainActor
final class ScreenDimmer {
    static let shared = ScreenDimmer()

    /// The golfer's brightness, while the screen is dimmed
    private(set) var savedBrightness: CGFloat?
    private var timer: Task<Void, Never>?
    private var isActive = false
    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .screen
    }

    /// How long without a touch, and how far: read at each session's start
    private var idleSeconds = EcoMode.dimAfter
    /// Low enough to save power, high enough to see the screen from the mat
    private var dimmed = EcoMode.dimLevel

    /// A session began: dim after a while without a touch
    func sessionStarted() {
        isActive = true
        idleSeconds = EcoMode.dimAfter
        dimmed = EcoMode.dimLevel
        touched()
    }

    /// A touch: the golfer's brightness back, and the wait starts again
    func touched() {
        restore()
        timer?.cancel()
        guard isActive else { return }
        let wait = idleSeconds
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.dim()
        }
    }

    /// The session ended, the screen closed or the app is going inactive
    func stop() {
        isActive = false
        timer?.cancel()
        timer = nil
        restore()
    }

    private func dim() {
        guard isActive, savedBrightness == nil, let screen else { return }
        savedBrightness = screen.brightness
        screen.brightness = min(screen.brightness, dimmed)
        FilmLog.note("screen dimmed to \(Int(dimmed * 100))% (was \(Int((savedBrightness ?? 0) * 100))%)")
    }

    private func restore() {
        guard let saved = savedBrightness else { return }
        savedBrightness = nil
        // Any screen of the app's, so the brightness comes back even while the app is going inactive
        let screen = screen ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        screen?.brightness = saved
    }
}

// MARK: - AnalysisPacing

/// When a kept swing's analysis runs during a session (users' feedback, 28 Nov 2026, item 6). Each
/// analysis is about 10 s of full work beside the camera; on 25 Nov a swing was kept every 20 s,
/// so one ran about half the time. Three settings (`FilmingTrials.AnalysisTiming`), chosen by
/// Eco Mode (`EcoMode.analysisTiming`: straight away when off, after the session when on); a
/// development build can choose any of them:
/// - straight away, as before;
/// - in pauses when hot: from the first heat level, an analysis waits until no swing has been
///   filmed or started for `pause` seconds;
/// - after the session: every analysis waits for the session's end, whatever the heat, and then
///   they run one at a time, with their progress on the filming screen.
/// Whatever the setting, the practice swing's check is analysed at once (it waits on it). An
/// analysis that would wait never starts in the background; one stopped while waiting (iOS ends
/// the app's background time) is left unfinished, never marked failed, and is analysed when the
/// app is back in front (`resumeAbandoned`) or at the next launch (`AnalysisResume`).
@MainActor
@Observable
final class AnalysisPacing {
    static let shared = AnalysisPacing()

    static let pause: TimeInterval = 8

    /// What a held swing's tile says (`RecordedSwing.processingStage`). The swing stays marked
    /// analysing, so if the app is closed meanwhile `AnalysisResume` finishes it at the next launch.
    static let waitingStage = "Waiting to be analysed"

    var sessionActive = false {
        didSet { if oldValue, !sessionActive { sessionEnded() } }
    }
    /// The practice swing's check waits on its analysis: never held
    var practiceCheckPending = false
    @ObservationIgnored private(set) var lastSwingActivity = Date.distantPast
    @ObservationIgnored private(set) var isRecording = false

    /// After the session: how many analyses the batch holds, and how many have ended
    private(set) var batchTotal = 0
    private(set) var batchDone = 0
    /// The tempos of the batch's swings, for its summary line
    @ObservationIgnored private var batchTempos: [Double] = []
    /// Analyses waiting for their turn, and the one running in the batch
    @ObservationIgnored private var waiting: Set<UUID> = []
    @ObservationIgnored private var batchRunning: UUID?
    @ObservationIgnored private var batchStarted = Date.now
    /// Swings whose analysis was stopped while waiting, to analyse when the app is back in front
    @ObservationIgnored private(set) var abandoned: [UUID] = []
    /// For tests: whether the app is in front, in place of asking UIKit
    @ObservationIgnored var appActiveOverride: Bool?

    func recording(_ isRecording: Bool) {
        self.isRecording = isRecording
        lastSwingActivity = .now
    }

    /// The rule, apart from the clock and the app's state so it can be tested: whether an analysis
    /// should wait now
    nonisolated static func shouldWait(
        timing: FilmingTrials.AnalysisTiming, heat: ProcessInfo.ThermalState, sessionActive: Bool,
        isPracticeCheck: Bool, appActive: Bool, swingRecently: Bool
    ) -> Bool {
        if isPracticeCheck { return false }
        switch timing {
        case .straightAway:
            return false
        case .inPausesWhenHot:
            // In the background the time to analyse is short: never spend it waiting
            guard sessionActive, appActive else { return false }
            return heat.rawValue >= ProcessInfo.ThermalState.fair.rawValue && swingRecently
        case .afterSession:
            // Never in the background: what is left is analysed when the app is back in front
            return sessionActive || !appActive
        }
    }

    private var shouldWaitNow: Bool {
        Self.shouldWait(
            timing: EcoMode.analysisTiming, heat: ProcessInfo.processInfo.thermalState,
            sessionActive: sessionActive, isPracticeCheck: practiceCheckPending,
            appActive: appActiveOverride ?? (UIApplication.shared.applicationState == .active),
            swingRecently: isRecording || Date.now.timeIntervalSince(lastSwingActivity) < Self.pause
        )
    }

    /// Waits until the swing's analysis may run. False: stopped while waiting (the swing is left
    /// unfinished, for later). After the session the batch runs one analysis at a time; call
    /// `finished` when it ends.
    func waitForTurn(_ swing: UUID, onHold: () -> Void = {}) async -> Bool {
        let timing = EcoMode.analysisTiming
        let began = Date.now
        var waited = false
        if timing == .afterSession, shouldWaitNow { waiting.insert(swing) }
        while !Task.isCancelled {
            let isBatch = timing == .afterSession && waiting.contains(swing)
            if !shouldWaitNow, !isBatch || batchRunning == nil {
                if isBatch { batchRunning = swing }
                break
            }
            // In pauses, an analysis that has waited two minutes goes ahead
            if timing == .inPausesWhenHot, Date.now.timeIntervalSince(began) > 120 { break }
            if !waited { onHold() }
            waited = true
            try? await Task.sleep(for: .seconds(0.5))
        }
        if Task.isCancelled {
            waiting.remove(swing)
            if batchRunning == swing { batchRunning = nil }
            abandoned.append(swing)
            FilmLog.note("analysis of a swing was stopped while it waited; it is analysed later")
            // The last of the batch stopped: its progress goes, so it never stays on the screen
            if waiting.isEmpty { endBatch(because: "stopped") }
            return false
        }
        if waited, timing == .inPausesWhenHot {
            FilmLog.note("analysis waited \(Int(Date.now.timeIntervalSince(began))) s for a pause (phone warm)")
        }
        return true
    }

    /// The swing's analysis ended (or failed)
    func finished(_ swing: UUID, tempo: Double? = nil) {
        guard waiting.remove(swing) != nil else { return }
        if batchRunning == swing { batchRunning = nil }
        batchDone += 1
        if let tempo, tempo.isFinite, tempo > 0 { batchTempos.append(tempo) }
        if waiting.isEmpty { endBatch(because: "ended") }
    }

    private func endBatch(because how: String) {
        guard batchTotal > 0 else { return }
        let left = abandoned.isEmpty ? "" : "; \(abandoned.count) left for later"
        FilmLog.note("analysis batch \(how): \(batchDone) of \(batchTotal) analysed in \(HeatLog.minutes(Date.now.timeIntervalSince(batchStarted)))" + left)
        if how == "ended", batchDone > 0 { sayBatchSummary(count: batchDone, tempos: batchTempos) }
        batchTotal = 0
        batchDone = 0
        batchTempos = []
    }

    /// After the session (Eco Mode) no tempo is said swing by swing; when the batch ends, one
    /// line for all of them, only while the app is in front and the voice is on (29 Nov 2026)
    static func batchSummary(count: Int, tempos: [Double]) -> String {
        let spelled = NumberFormatter.localizedString(from: NSNumber(value: count), number: .spellOut)
        let swings = count == 1 ? "One swing analysed." : "\(spelled.prefix(1).uppercased() + spelled.dropFirst()) swings analysed."
        guard !tempos.isEmpty else { return swings }
        let average = tempos.reduce(0, +) / Double(tempos.count)
        return swings + " Average tempo \(PracticeSessionController.spokenRatio(average))."
    }

    /// For tests: the summary said, in place of speaking it
    @ObservationIgnored var summarySpoken: ((String) -> Void)?
    @ObservationIgnored private lazy var summaryVoice = PracticeVoice()

    private func sayBatchSummary(count: Int, tempos: [Double]) {
        let line = Self.batchSummary(count: count, tempos: tempos)
        let voiceOn = UserDefaults.standard.object(forKey: PracticePreferences.voicePromptsKey) as? Bool ?? true
        let inFront = appActiveOverride ?? (UIApplication.shared.applicationState == .active)
        guard voiceOn, inFront else {
            FilmLog.note("not said (\(voiceOn ? "app not in front" : "voice off")): " + line)
            return
        }
        FilmLog.note("said: " + line)
        if let summarySpoken { summarySpoken(line) } else { summaryVoice.say(line) }
    }

    private func sessionEnded() {
        guard EcoMode.analysisTiming == .afterSession, !waiting.isEmpty else { return }
        batchTotal = waiting.count
        batchDone = 0
        batchStarted = .now
        FilmLog.note("analysis batch started: \(batchTotal == 1 ? "1 swing" : "\(batchTotal) swings") after the session")
    }

    /// Swings stopped while waiting, analysed now the app is back in front: one at a time, as at
    /// launch. Not during a session that holds analyses back.
    /// A swing whose analysis was stopped while it ran (iOS took the background time back): it is
    /// analysed when the app is back in front, as one stopped while it waited (audit A5, 1 Dec 2026)
    func stoppedPartWay(_ swing: UUID) {
        guard !abandoned.contains(swing) else { return }
        abandoned.append(swing)
        FilmLog.note("analysis of a swing was stopped part way; it is analysed when the app is back in front")
    }

    func resumeAbandoned(modelContext: ModelContext, processor: any VideoProcessingServiceProtocol) async {
        guard !abandoned.isEmpty, !shouldWaitNow else { return }
        let ids = abandoned
        abandoned = []
        let swings = ((try? modelContext.fetch(FetchDescriptor<RecordedSwing>())) ?? []).filter { ids.contains($0.id) }
        let pending = AnalysisResume.unfinished(in: swings)
        guard !pending.isEmpty else { return }
        FilmLog.note("analysing \(pending.count) swings stopped earlier while they waited")
        // The same progress as after a session, from first to last
        batchTotal = pending.count
        batchDone = 0
        batchStarted = .now
        await AnalysisResume.run(pending, modelContext: modelContext, processor: processor) { [weak self] in
            self?.batchDone += 1
        }
        endBatch(because: "ended")
    }
}

// MARK: - HeatLog

/// A film-log line every 30 s of a session (users' feedback, 28 Nov 2026, item 6, step A): the
/// heat and what may be making it, so sessions with and without each trial can be compared. At the
/// end, how long the phone took to reach each heat level.
@MainActor
final class HeatLog {
    static let interval: Duration = .seconds(30)

    private var task: Task<Void, Never>?
    private var began = Date.now
    private var reached: [Int: TimeInterval] = [:]

    func start(lines: @escaping @MainActor () -> String) {
        stop(summary: false)
        began = .now
        reached = [:]
        UIDevice.current.isBatteryMonitoringEnabled = true
        FilmLog.note(EcoMode.summary)
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.note(lines())
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func stop(summary: Bool = true) {
        task?.cancel()
        task = nil
        guard summary else { return }
        let parts = (1 ... 3).map { level -> String in
            reached[level].map { "level \(level) after \(Self.minutes($0))" } ?? "level \(level) not reached"
        }
        FilmLog.note("heat over the session (\(Self.minutes(Date.now.timeIntervalSince(began)))): " + parts.joined(separator: ", "))
    }

    private func note(_ text: String) {
        let level = ProcessInfo.processInfo.thermalState.rawValue
        let elapsed = Date.now.timeIntervalSince(began)
        for step in 1 ... 3 where level >= step && reached[step] == nil { reached[step] = elapsed }
        FilmLog.note("heat \(level) of 3 at \(Self.minutes(elapsed)): " + text)
    }

    static func minutes(_ seconds: TimeInterval) -> String {
        String(format: "%d min %02d s", Int(seconds) / 60, Int(seconds) % 60)
    }

    /// What the line says besides the heat
    static func describe(
        frameRate: Double, looksPerSecond: Double, analysesRunning: Int, tvShowing: Bool
    ) -> String {
        let device = UIDevice.current
        let battery = device.batteryLevel < 0 ? "unknown" : "\(Int((device.batteryLevel * 100).rounded()))%"
        let charging = device.batteryState == .charging || device.batteryState == .full ? " charging" : ""
        let brightness = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.brightness }.first
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue).joined(separator: "+")
        return "camera \(Int(frameRate)) fps, \(Int(looksPerSecond)) looks a second, analyses running \(analysesRunning), "
            + "screen \(brightness.map { "\(Int(($0 * 100).rounded()))%" } ?? "unknown")"
            + (ScreenDimmer.shared.savedBrightness == nil ? "" : " (dimmed)")
            + ", battery \(battery)\(charging), TV \(tvShowing ? "on" : "off"), sound out \(route)"
    }
}


private extension String {
    /// "three to one" → "Three to one"
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
