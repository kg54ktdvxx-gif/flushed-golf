// MARK: - SettingsSheet.swift

// FlushedGolf - Settings, presented as a sheet from Swings, Progress and the camera.
//
// Only settings that change something today. The old Settings tab (SettingsViewV2) had
// toggles with no consumer (Auto-Detect Swing, Kinematic Sequence), a Celsius switch that only
// affected the cut Range Finder, and links to parked features (Get Fitted). Since 18 Nov 2026:
// Help, the privacy policy and true acknowledgements; analytics removed; the storage count
// includes the database; Delete all removes every record and file (APP_EXPERIENCE_PLAN §3.10).

import AVFoundation
import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - PracticePreferences

/// Keys shared by the Practice tab and this sheet.
enum PracticePreferences {
    /// Spoken prompts during a practice session ("Ready", "Swing four saved").
    static let voicePromptsKey = "practice_voice_prompts"
    /// The voice the golfer chose in Settings › Voice; none for the best on the phone
    static let voiceIdentifierKey = "practice_voice_identifier"
}

// MARK: - SettingsSheet

struct SettingsSheet: View {
    /// The App Store's write-a-review page for this app (app 6758231416)
    static let writeReviewURL = URL(string: "https://apps.apple.com/app/id6758231416?action=write-review")!

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allSwings: [RecordedSwing]
    @Query(filter: #Predicate<TrainingFocus> { $0.endedAt == nil }, sort: \TrainingFocus.setAt, order: .reverse)
    private var activeFocuses: [TrainingFocus]

    @AppStorage(PracticePreferences.voicePromptsKey) private var voicePrompts = true
    @AppStorage("user_handedness") private var handednessRaw = "right"
    @AppStorage("isLeftHanded") private var isLeftHanded = false

    @State private var storageUsed = "…"
    @State private var confirmClearCache = false
    @State private var confirmDeleteAll = false
    @State private var showSetupGuide = false
    @State private var showTVHelp = false
    @State private var showTempo = false
    @State private var deleteFailures = 0
    /// Eco Mode (29 Nov 2026): off by default
    @AppStorage(EcoMode.key) private var ecoMode = false
    #if DEBUG
        @State private var trialsRefresh = 0
    #endif

    private let settings = AppSettings.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                tempoCard

                section("Golfer") {
                    DesignRow(title: "Hand") {
                        Picker("Hand", selection: handBinding) {
                            Text("Right").tag("right")
                            Text("Left").tag("left")
                        }
                        .pickerStyle(.menu)
                        .tint(Design.Palette.secondText)
                        // "Right" stays one word at the largest text
                        .fixedSize()
                        .accessibilityIdentifier("settings.hand")
                    }
                    // The one thing being worked on (Docs/COACH_LOOP_PLAN_2026-12-01.md)
                    NavigationLink { FocusPickerView() } label: {
                        DesignRow(title: "Focus") { DesignRowValue(text: activeFocuses.first?.focus.map(TrainingRules.title) ?? "None") }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.focus")
                }

                section("Practice", footer: "The phone says when it is ready, when it saved a swing and the tempo, so you never need to look at it from the mat. Prompts play even with the silent switch on.") {
                    // The waiting screen's tips, one after another (the owner, 7 Dec 2026); first,
                    // so the footer about the voice sits under the voice rows
                    NavigationLink { GolfTipsView() } label: {
                        DesignRow(title: "Golf Tips") { DesignRowValue() }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.golfTips")
                    Toggle(isOn: $voicePrompts) {
                        Text("Voice Prompts")
                            .font(Design.TextStyle.body)
                            .foregroundStyle(Design.Palette.text)
                    }
                    .tint(Design.Palette.accent)
                    .frame(minHeight: 52)
                    .accessibilityIdentifier("settings.voicePrompts")
                    // Which voice speaks (the owner, 25 Nov 2026: the voice was "very robotic")
                    NavigationLink { VoiceSettingsView() } label: {
                        DesignRow(title: "Voice") { DesignRowValue(text: VoiceSettingsView.currentName) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.voice")
                }

                section("Filming", footer: "Keeps your phone cooler in the sun: the screen dims sooner and swings are analysed when you stop filming. What you film is never reduced.") {
                    Toggle(isOn: $ecoMode) {
                        Text("Eco Mode")
                            .font(Design.TextStyle.body)
                            .foregroundStyle(Design.Palette.text)
                    }
                    .tint(Design.Palette.accent)
                    .frame(minHeight: 52)
                    .accessibilityIdentifier("settings.ecoMode")
                }

                section("Help") {
                    opens("How to Film", identifier: "settings.howToFilm") { showSetupGuide = true }
                    // Here since the Tools menu on Swings went (redesign R5, 19 Nov 2026)
                    if TVSupport.hasOwnScreen {
                        opens("Replays on a TV", identifier: "settings.tvHelp") { showTVHelp = true }
                    }
                    // What each line on a swing means (the owner, 1 Dec 2026: users asked about the
                    // dotted, thin and thick white lines; "explain them in the settings area")
                    NavigationLink { LinesGuideView() } label: {
                        DesignRow(title: "Reading the Lines") { DesignRowValue() }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.linesGuide")
                    // What the coach's sentences rest on (coach plan stage 4, 8 Dec 2026)
                    // In the owner's builds only until a golf coach has reviewed the advice
                    if CoachPreview.offersCoachScreens {
                        NavigationLink { AdviceSourcesView() } label: {
                            DesignRow(title: "Where the Advice Comes From") { DesignRowValue() }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.adviceSources")
                    }
                }

                section("Swings", footer: deleteFailures > 0 ? "\(deleteFailures) files could not be removed. Deleting the app removes everything." : LibraryInDeviceBackup.note) {
                    DesignRow(title: "Storage Used") { DesignRowValue(text: storageUsed, opens: false) }
                        .accessibilityElement(children: .combine)
                    LibraryBackupRow(swings: allSwings.count)
                    LibraryRestoreRow()
                    Button { confirmClearCache = true } label: { DesignRow(title: "Clear Cache") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.clearCache")
                    Button { confirmDeleteAll = true } label: {
                        DesignRow(title: "Delete All Swings", tint: allSwings.isEmpty ? Design.Palette.secondText : Design.Palette.danger)
                    }
                    .buttonStyle(.plain)
                    .disabled(allSwings.isEmpty)
                    .accessibilityIdentifier("settings.deleteAll")
                }

                #if DEBUG
                    section("Developer") {
                        // It probes iOS 27's shutter priority
                        if #available(iOS 27.0, *) {
                            NavigationLink { CaptureProbeView() } label: {
                                DesignRow(title: "Capture Probe") { DesignRowValue() }
                            }
                            .buttonStyle(.plain)
                        }
                        // Swing videos no swing points to, back in the library (19 Nov 2026)
                        LibraryRecoveryRow()
                            .frame(minHeight: 52)
                        // Shows the welcome screens and the set-up guide again, keeping every swing
                        Button {
                            UserDefaults.standard.set(false, forKey: SetupGuide.seenKey)
                            UserDefaults.standard.set(false, forKey: UserPreferences.Keys.onboardingComplete)
                            dismiss()
                        } label: { DesignRow(title: "Show First Open Again") }
                            .buttonStyle(.plain)
                        Toggle("Raw club trail", isOn: Binding(
                            get: { UserPreferences.shared.showRawClubTrail },
                            set: { UserPreferences.shared.showRawClubTrail = $0 }
                        ))
                        .tint(Design.Palette.accent)
                        .frame(minHeight: 52)
                        Toggle("Verbose logging", isOn: Binding(
                            get: { UserPreferences.shared.verboseLogging },
                            set: { UserPreferences.shared.verboseLogging = $0 }
                        ))
                        .tint(Design.Palette.accent)
                        .frame(minHeight: 52)
                        // Development only (Guideline 2.3.1): the switches that were filming trials
                        Toggle("Echo-cancelled microphone", isOn: Binding(
                            get: { FilmingTrials.echoCancelledInput },
                            set: { UserDefaults.standard.set($0, forKey: FilmingTrials.echoCancelledInputKey); trialsRefresh += 1 }
                        ))
                        .tint(Design.Palette.accent)
                        .frame(minHeight: 52)
                        .id("echo-\(trialsRefresh)")
                        DesignRow(title: "Analyse swings") {
                            Picker("Analyse swings", selection: Binding(
                                get: { FilmingTrials.analysisTimingOverride?.rawValue ?? "" },
                                set: {
                                    if $0.isEmpty {
                                        UserDefaults.standard.removeObject(forKey: FilmingTrials.analysisTimingKey)
                                    } else {
                                        UserDefaults.standard.set($0, forKey: FilmingTrials.analysisTimingKey)
                                    }
                                    trialsRefresh += 1
                                }
                            )) {
                                Text("As Eco Mode says").tag("")
                                ForEach(FilmingTrials.AnalysisTiming.allCases) { Text($0.title).tag($0.rawValue) }
                            }
                            .pickerStyle(.menu)
                            .tint(Design.Palette.secondText)
                            .fixedSize()
                        }
                        .id("timing-\(trialsRefresh)")
                    }
                #endif

                section("Privacy", footer: "No account. Nothing leaves this iPhone unless you share it.") {
                    NavigationLink { PrivacyPolicyView() } label: {
                        DesignRow(title: "Privacy Policy") { DesignRowValue() }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.privacy")
                }

                section("About") {
                    DesignRow(title: "Version") { DesignRowValue(text: settings.fullVersionString, opens: false) }
                        .accessibilityElement(children: .combine)
                    // The App Store's own rating page (no ratings in any storefront on 8 Dec 2026)
                    Link(destination: Self.writeReviewURL) {
                        DesignRow(title: "Rate Flushed Golf") { DesignRowValue() }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.rate")
                }
            }
            .padding(.horizontal, Design.Space.margin)
            .padding(.top, Design.Space.tight)
            .padding(.bottom, 24)
        }
        .designSheet(title: "Settings") { dismiss() }
        .task { storageUsed = settings.calculateStorageUsed() }
        // A restore adds videos
        .onChange(of: LibraryBackupRun.shared.state) { _, state in
            if state == .idle { storageUsed = settings.calculateStorageUsed() }
        }
        .sheet(isPresented: $showSetupGuide) {
            SetupGuideView(mode: .help) { showSetupGuide = false }
        }
        .fullScreenCover(isPresented: $showTempo) { TempoTrainerView() }
        .sheet(isPresented: $showTVHelp) { TVHelpSheet(model: .shared) }
        .confirmationDialog("Clear Cache?", isPresented: $confirmClearCache, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) {
                settings.clearCache()
                storageUsed = settings.calculateStorageUsed()
            }
        } message: {
            Text("Removes temporary files. Swings and their analysis stay.")
        }
        .confirmationDialog("Delete All Swings?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button(allSwings.count == 1 ? "Delete 1 Swing" : "Delete All \(allSwings.count) Swings", role: .destructive) {
                deleteAllSwings()
            }
        } message: {
            Text("Every video and its analysis are removed from this iPhone, and your training focus with them. This cannot be undone.")
        }
    }

    // MARK: - Pieces

    /// Tempo Trainer lives here since 20 Nov 2026 (the owner); it was a row on Swings
    private var tempoCard: some View {
        Button {
            showTempo = true
        } label: {
            HStack(spacing: Design.Space.gap) {
                Image(symbol: .tempo)
                    .font(.largeTitle)
                    .foregroundStyle(Design.Palette.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tempo Trainer")
                        .font(Design.TextStyle.sectionTitle)
                        .foregroundStyle(Design.Palette.text)
                    Text("Swing your club in time with the beats")
                        .font(Design.TextStyle.detail)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                DesignRowValue()
            }
            .designCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.tempo")
    }

    /// A named group of rows, with a line under it where something needs saying
    private func section(_ title: String, footer: String? = nil, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Design.TextStyle.note.weight(.semibold))
                .foregroundStyle(Design.Palette.secondText)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            DesignGroup { rows() }
            if let footer {
                Text(footer)
                    .font(Design.TextStyle.note)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// A row that opens something
    private func opens(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            DesignRow(title: title) { DesignRowValue() }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    /// Writes both handedness stores: `user_handedness` (UserPreferences.handedness) and the older
    /// `isLeftHanded` flag, which the capture path and analysis still read.
    private var handBinding: Binding<String> {
        Binding(
            get: { handednessRaw == "left" ? "left" : "right" },
            set: { newValue in
                handednessRaw = newValue
                isLeftHanded = newValue == "left"
            }
        )
    }

    /// Every swing record and every file: videos, probe clips, MetricKit reports and caches. The
    /// records of cut features (practice sessions, range shots, fittings, pro swings) left the
    /// store with its version 2 (`FlushedSchema.swift`, 18 Nov 2026).
    private func deleteAllSwings() {
        // Every analysis stops first (audit A7, 1 Dec 2026)
        AnalysisTasks.cancelAll()
        for swing in allSwings {
            ViewModelStore.shared.removeViewModel(for: swing.id)
        }
        do {
            try modelContext.delete(model: RecordedSwing.self)
            // The training focus and its baseline were worked out from these swings
            try modelContext.delete(model: TrainingFocus.self)
            try modelContext.save()
        } catch {
            AppLog.storage.error("Delete all failed: \(error.localizedDescription)")
        }
        deleteFailures = settings.removeAllFiles()
        storageUsed = settings.calculateStorageUsed()
        UINotificationFeedbackGenerator().notificationOccurred(deleteFailures == 0 ? .success : .warning)
    }
}

// MARK: - AdviceSourcesView

/// Settings › Help › Where the Advice Comes From: the research the coach's sentences rest on
/// (coach plan stage 4; wording H1 and H2 of its §5). The list is `AdviceSources`, written from
/// the research library by `Scripts/advice_sources.py`: each source the project read and that an
/// entry behind a sentence cites. Names and titles only: no logos, and nothing that says an
/// author or an organisation stands behind the app (licensing report §7.8).
struct AdviceSourcesView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("The advice is the app's own, written from the research listed here, in its own words.")
                    .font(.subheadline)
                    .foregroundStyle(Design.Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                if CoachPreview.audience == .owner {
                    Text("Not yet: this build shows advice before a golf coach has reviewed it.")
                        .font(.footnote)
                        .foregroundStyle(Design.Palette.top)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("adviceSources.preview")
                }
                DesignGroup {
                    ForEach(AdviceSources.all) { source in
                        row(source)
                    }
                }
            }
            .padding(.horizontal, Design.Space.margin)
            .padding(.vertical, 12)
        }
        .background(Design.Palette.ground)
        .navigationTitle("Where the Advice Comes From")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("adviceSources")
    }

    @ViewBuilder
    private func row(_ source: AdviceSources.Source) -> some View {
        let detail = "\(source.authors), \(source.year). \(source.venue)"
        if let link = source.link {
            Button { openURL(link) } label: {
                DesignRow(title: source.title, subtitle: detail) { DesignRowValue() }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens in your browser")
            .accessibilityIdentifier("adviceSources.\(source.id)")
        } else {
            DesignRow(title: source.title, subtitle: detail) { EmptyView() }
                .accessibilityIdentifier("adviceSources.\(source.id)")
        }
    }
}

// MARK: - LinesGuideView

/// Settings › Help › Reading the Lines: each line drawn on a swing, in its own style, with what it
/// means. Wording drafted 1 Dec 2026 and cut down the same day (the owner: "hard to understand"),
/// for the owner to approve. What it says of the lines follows Docs/PLANE_LINES_REVIEW_2026-12-01.md.
// MARK: - Golf Tips

/// The tips shown while a clip is analysed, one after another in a random order (the owner,
/// 7 Dec 2026): each stays for 3.5 seconds, then fades gently into the next, never the same one
/// twice running. With VoiceOver on they wait for a double tap instead, so none is cut off mid-sentence.
struct GolfTipsView: View {
    /// How long a tip stays once it has faded in
    static let hold: Duration = .seconds(3.5)
    /// How long one tip takes to fade into the next, in seconds
    static let fade = 0.8

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverOn
    @State private var shown = Int.random(in: WaitingThoughts.all.indices)

    var body: some View {
        ZStack(alignment: .leading) {
            Text(WaitingThoughts.all[shown].text)
                .font(Design.TextStyle.screenTitle)
                .foregroundStyle(Design.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(shown)
                .transition(.opacity)
        }
        .padding(.horizontal, Design.Space.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityHint(voiceOverOn ? "Double-tap for the next tip." : "")
        .accessibilityAction {
            advance()
            AccessibilityNotification.Announcement(WaitingThoughts.all[shown].text).post()
        }
        .accessibilityIdentifier("golfTips.tip")
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .background { TipsBackdrop() }
        .navigationTitle("Golf Tips")
        .navigationBarTitleDisplayMode(.inline)
        // The next tip after each hold and fade; none while VoiceOver is on
        .task(id: voiceOverOn) {
            guard !voiceOverOn else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: Self.hold + .seconds(Self.fade)) } catch { return }
                advance()
            }
        }
    }

    private func advance() {
        var generator = SystemRandomNumberGenerator()
        let next = WaitingThoughts.next(after: shown, using: &generator)
        withAnimation(.easeInOut(duration: Self.fade)) { shown = next }
    }
}

struct LinesGuideView: View {
    private enum Sample {
        case shaft, shoulders, body, path
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("From behind, two white lines start at the club head. Both are measured from your own set-up, so they suit any club. They're guides, not rules.")
                    .font(.subheadline)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
                row(.shaft, "Dashed: shaft at address", "The shaft's angle before you swing. The ring is where the club head sat.")
                row(.shoulders, "Dotted: shoulders", "From the club head through your trail shoulder. Coming down above it is over the top.")
                Text("Coming down between the lines, or under the dashed one, isn't a fault.")
                    .font(.subheadline)
                    .foregroundStyle(Design.Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                row(.body, "Solid white: your body", "As the camera saw it. Turn it off in Layers.")
                row(.path, "Coloured: the club head", "Blue is slow, orange is fast. A gap means it wasn't seen.")
                Text("The white lines need a video from behind, with the phone at hip height behind your hands.")
                    .font(Design.TextStyle.note)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Design.Space.margin)
            .padding(.vertical, 12)
        }
        .background(Design.Palette.ground)
        .navigationTitle("Reading the Lines")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("linesGuide")
    }

    private func row(_ sample: Sample, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Canvas { context, size in draw(sample, in: &context, size: size) }
                .frame(width: 64, height: 44)
                .background(Design.Palette.ground, in: RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Design.TextStyle.body.weight(.semibold))
                    .foregroundStyle(Design.Palette.text)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Each sample in the style the swing screen draws it (`AddressShaftLineView`, the skeleton,
    /// `ClubPathStyle`)
    private func draw(_ sample: Sample, in context: inout GraphicsContext, size: CGSize) {
        let from = CGPoint(x: 8, y: size.height - 8)
        let to = CGPoint(x: size.width - 8, y: 8)
        var line = Path()
        line.move(to: from)
        line.addLine(to: to)
        switch sample {
        case .shaft:
            context.stroke(line, with: .color(AddressShaftLineView.lineColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 6]))
            context.stroke(Path(ellipseIn: CGRect(x: from.x - 4, y: from.y - 4, width: 8, height: 8)), with: .color(AddressShaftLineView.lineColor), lineWidth: 1.5)
        case .shoulders:
            context.stroke(line, with: .color(AddressShaftLineView.lineColor.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 6]))
        case .body:
            var limbs = Path()
            limbs.move(to: CGPoint(x: 20, y: 8))
            limbs.addLine(to: CGPoint(x: 30, y: 22))
            limbs.addLine(to: CGPoint(x: 44, y: 30))
            context.stroke(limbs, with: .color(Design.Palette.text), lineWidth: 2.5)
            for point in [CGPoint(x: 20, y: 8), CGPoint(x: 30, y: 22), CGPoint(x: 44, y: 30)] {
                context.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)), with: .color(Design.Palette.text))
            }
        case .path:
            let steps = ClubPathStyle.speedSteps
            for index in 0 ..< steps.count - 1 {
                let a = Double(index) / Double(steps.count - 1)
                let b = Double(index + 1) / Double(steps.count - 1)
                var piece = Path()
                piece.move(to: CGPoint(x: from.x + (to.x - from.x) * a, y: from.y + (to.y - from.y) * a))
                piece.addLine(to: CGPoint(x: from.x + (to.x - from.x) * b, y: from.y + (to.y - from.y) * b))
                context.stroke(piece, with: .color(Color(cgColor: ClubPathStyle.speedCGColor(step: index))), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }
    }
}

// MARK: - VoiceSettingsView

/// The voice that speaks during a session: the best on the phone, or one the golfer picks, each
/// heard before choosing. Better voices are downloaded in the Settings app; an app can't open that
/// page, so the footer says where it is.
struct VoiceSettingsView: View {
    @AppStorage(PracticePreferences.voiceIdentifierKey) private var chosen = ""
    @State private var synthesizer = AVSpeechSynthesizer()

    private static let sample = "Swing seven. Tempo three to one. Good tempo."

    /// The phone's voices in its own language, best first
    static var voices: [AVSpeechSynthesisVoice] {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        // Not the novelty voices (Zarvox, Wobble…) nor the golfer's Personal Voice
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
            .sorted { $0.quality.rawValue != $1.quality.rawValue ? $0.quality.rawValue > $1.quality.rawValue : $0.name < $1.name }
    }

    /// What Settings shows beside "Voice"
    static var currentName: String {
        let id = UserDefaults.standard.string(forKey: PracticePreferences.voiceIdentifierKey) ?? ""
        return AVSpeechSynthesisVoice(identifier: id)?.name ?? "Automatic"
    }

    var body: some View {
        List {
            // First on the page (the owner, 7 Dec 2026). The path is iOS 27's: "Spoken Content" has
            // been "Read & Speak" since iOS 26 (read from the iOS 27.0 runtime's
            // AccessibilitySettings.bundle, ReadAndSpeakSettings.strings, 7 Dec 2026). No public
            // call opens that page: AXOpenSettingsFeature (AXSettings.h, iOS 27.2 SDK) lists six
            // others, and the "App-prefs:" addresses are private.
            Section {
            } footer: {
                Text("For a more natural voice, open the Settings app, then Accessibility › Read & Speak › Voices › English, and download a voice marked Premium or Enhanced. It appears here once it has downloaded.")
                    .accessibilityIdentifier("voice.note")
            }
            Section {
                row(title: "Automatic", detail: "The best voice on this iPhone", identifier: "")
            }
            ForEach([AVSpeechSynthesisVoiceQuality.premium, .enhanced, .default], id: \.rawValue) { quality in
                let group = Self.voices.filter { $0.quality == quality }
                if !group.isEmpty {
                    Section(Self.title(quality)) {
                        ForEach(group, id: \.identifier) { voice in
                            row(title: voice.name, detail: Self.accent(voice.language), identifier: voice.identifier)
                        }
                    }
                }
            }
        }
        .navigationTitle("Voice")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(Design.Palette.ground)
        .tint(Design.Palette.accent)
    }

    private func row(title: String, detail: String, identifier: String) -> some View {
        Button {
            chosen = identifier
            play(identifier)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(Design.Palette.text)
                    Text(detail)
                        .font(Design.TextStyle.note)
                        .foregroundStyle(Design.Palette.secondText)
                }
                Spacer()
                if chosen == identifier {
                    Image(symbol: .check)
                        .foregroundStyle(Design.Palette.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(chosen == identifier ? .isSelected : [])
        .accessibilityHint("Plays a sample")
        .accessibilityIdentifier("voice.\(identifier.isEmpty ? "automatic" : identifier)")
    }

    /// The sample in the voice picked, through the speaker as the session would
    private func play(_ identifier: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: Self.sample)
        utterance.voice = identifier.isEmpty ? PracticeVoice.bestVoice : AVSpeechSynthesisVoice(identifier: identifier)
        synthesizer.speak(utterance)
    }

    static func title(_ quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .premium: "Premium"
        case .enhanced: "Enhanced"
        default: "Standard"
        }
    }

    /// "en-GB" → "British English"
    static func accent(_ language: String) -> String {
        Locale.current.localizedString(forIdentifier: language) ?? language
    }
}
