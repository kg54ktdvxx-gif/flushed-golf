// MARK: - ImportViews.swift

// FlushedGolf - What the golfer sees of an import: the club question, the card while videos come
// in, and a card for each one that failed or has something to say
//
// R5 of Docs/REDESIGN_PLAN_2026-11-19.md (home), as drawn in R3 ("Home and import"). The importing
// itself is SwingImporter.swift.

import FlushedGolfCore
import SwiftUI

// MARK: - ImportClubSheet

/// The club, asked once for a batch: pick it, then Import
struct ImportClubSheet: View {
    let importer: SwingImporter

    /// The club last imported, offered again: a range session is usually one club
    @AppStorage("import.lastClub") private var lastClub = SimplifiedClubCategory.irons.rawValue
    @State private var club: SimplifiedClubCategory?

    private var chosen: SimplifiedClubCategory {
        club ?? SimplifiedClubCategory(rawValue: lastClub) ?? .irons
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text(importer.pendingBatch.count == 1 ? "For the video you picked" : "For all \(importer.pendingBatch.count) videos you picked")
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.secondText)
                DesignGroup {
                    ForEach(SimplifiedClubCategory.allCases, id: \.self) { category in
                        Button {
                            club = category
                        } label: {
                            DesignRow(title: category.displayName) {
                                if category == chosen {
                                    Image(symbol: .check)
                                        .font(Design.TextStyle.body.weight(.semibold))
                                        .foregroundStyle(Design.Palette.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(category == chosen ? .isSelected : [])
                        .accessibilityIdentifier("import.club.\(category.rawValue)")
                    }
                }
            }
            .padding(.horizontal, Design.Space.margin)
            .padding(.top, 4)
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Import") {
                    lastClub = chosen.rawValue
                    importer.choose(club: chosen)
                }
                .accessibilityIdentifier("import.confirm")
            }
        }
        .designSheet(title: "Which Club?") { importer.cancelPending() }
    }
}

// MARK: - ImportCards

/// At the top of Swings: one card for the videos coming in, then one for each that failed or was
/// imported with something the golfer should know
struct ImportCards: View {
    let importer: SwingImporter

    var body: some View {
        let active = importer.jobs.filter(\.isActive)
        if let current = active.first(where: { $0.state != .waiting }) ?? active.first {
            progress(current, count: active.count)
        }
        ForEach(importer.jobs.filter { !$0.isActive }) { job in
            if case let .failed(message) = job.state {
                failed(job, message)
            } else if let note = job.note {
                noted(note, symbol: .slowMotion) { importer.dismiss(job) }
            }
        }
        if !importer.isBusy, let filed = ImportText.filed(importer.filedEarlier) {
            noted(filed, symbol: .info) { importer.dismissFiled() }
                .accessibilityIdentifier("import.filed")
        }
    }

    // MARK: Coming in

    private func progress(_ job: SwingImporter.Job, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title(job, count: count)
                    Spacer(minLength: Design.Space.gap)
                    place(job)
                }
                VStack(alignment: .leading, spacing: 2) {
                    title(job, count: count)
                    place(job)
                }
            }
            DesignProgressBar(fraction: Self.fraction(job.state))
            Text(Self.stage(job.state))
                .font(Design.TextStyle.detail)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .designCard(raised: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("import.progress")
    }

    private func title(_ job: SwingImporter.Job, count: Int) -> some View {
        Text(job.swingCount.map { "Importing \($0) Swings" } ?? Self.title(count: count))
            .font(Design.TextStyle.headline)
            .foregroundStyle(Design.Palette.text)
    }

    /// "Video 1 of 2"; nothing for a video on its own
    @ViewBuilder
    private func place(_ job: SwingImporter.Job) -> some View {
        if job.title.contains(" of ") {
            Text(job.title)
                .font(Design.TextStyle.note)
                .foregroundStyle(Design.Palette.secondText)
        }
    }

    static func title(count: Int) -> String {
        count == 1 ? "Importing a Video" : "Importing \(count) Videos"
    }

    /// The heading while `jobs` are imported. One long recording whose swings have been found
    /// says how many: "Importing 7 Swings".
    static func title(for jobs: [SwingImporter.Job]) -> String {
        let active = jobs.filter(\.isActive)
        if active.count == 1, let swings = active.first?.swingCount { return "Importing \(swings) Swings" }
        return title(count: active.count)
    }

    static func fraction(_ state: SwingImporter.Job.State) -> Double {
        switch state {
        case let .analysing(progress, _), let .finding(progress, _): return progress
        default: return 0
        }
    }

    /// What a job is doing, with which swing of a long recording it is on: "Swing 3 of 13 · Analysing…"
    static func line(_ job: SwingImporter.Job) -> String {
        let doing = stage(job.state)
        return job.title.hasPrefix("Swing ") ? job.title + " · " + doing : doing
    }

    static func stage(_ state: SwingImporter.Job.State) -> String {
        switch state {
        case .waiting: "Waiting"
        case .loading: "Opening the video…"
        case let .finding(_, found): ImportText.finding(found: found)
        case let .analysing(_, stage): stage ?? "Analysing…"
        case .done: "Imported"
        case let .failed(message): message
        }
    }

    // MARK: Failed

    private func failed(_ job: SwingImporter.Job, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.gap) {
            HStack(alignment: .top, spacing: Design.Space.gap) {
                Image(symbol: .warning)
                    .font(.title3)
                    .foregroundStyle(Design.Palette.impact)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if job.title.contains(" of ") {
                        Text(job.title)
                            .font(Design.TextStyle.note)
                            .foregroundStyle(Design.Palette.secondText)
                    }
                    Text(message)
                        .font(Design.TextStyle.headline)
                        .foregroundStyle(Design.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: Design.Space.tight) {
                Button("Try Again") { importer.retry(job) }
                    .accessibilityIdentifier("import.retry")
                Button("Dismiss") { importer.dismiss(job) }
            }
            .buttonStyle(DesignCapsuleButtonStyle(kind: .onSurface, compact: true))
        }
        .designCard(raised: false)
    }

    // MARK: Imported, with a note

    private func noted(_ note: String, symbol: Design.Symbol, dismiss: @escaping () -> Void) -> some View {
        let parts = Self.parts(of: note)
        return VStack(alignment: .leading, spacing: Design.Space.gap) {
            HStack(alignment: .top, spacing: Design.Space.gap) {
                Image(symbol: symbol)
                    .font(.title3)
                    .foregroundStyle(Design.Palette.top)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(parts.main)
                        .font(Design.TextStyle.detail)
                        .foregroundStyle(Design.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let tip = parts.tip {
                        Text(tip)
                            .font(Design.TextStyle.detail)
                            .foregroundStyle(Design.Palette.secondText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Dismiss", action: dismiss)
                .buttonStyle(DesignCapsuleButtonStyle(kind: .onSurface, compact: true))
        }
        .designCard(raised: false)
    }

    /// A note's last sentence is what to do about it: "… are less exact." and "Use Slo-mo in the
    /// Camera app."
    static func parts(of note: String) -> (main: String, tip: String?) {
        let trimmed = note.trimmingCharacters(in: .whitespaces)
        guard let boundary = trimmed.dropLast().range(of: ". ", options: .backwards) else { return (trimmed, nil) }
        return (String(trimmed[..<boundary.lowerBound]) + ".", String(trimmed[boundary.upperBound...]))
    }
}

// MARK: - WaitingThoughts

/// Something to read while a clip is analysed, and in Settings, Golf Tips: the owner's own list
/// (50 tips, 7 Dec 2026; it replaced the 25 of 20 Nov 2026), one per clip
struct WaitingThought: Equatable {
    let text: String
}

enum WaitingThoughts {
    static let all: [WaitingThought] = [
        WaitingThought(text: "Don't just hit balls. Give every ball a purpose."),
        WaitingThought(text: "Quality of practice will always matter more than quantity."),
        WaitingThought(text: "Every swing should teach you something."),
        WaitingThought(text: "Practise with intention, not just repetition."),
        WaitingThought(text: "The range is where you build the habits you take to the course."),
        WaitingThought(text: "Improvement is rarely a straight line. Trust the process."),
        WaitingThought(text: "Don't expect a different result from repeating the same mistake."),
        WaitingThought(text: "Small improvements, repeated consistently, create lasting change."),
        WaitingThought(text: "Be patient with your progress and demanding of your effort."),
        WaitingThought(text: "You don't have to master everything today. Just improve one thing."),
        WaitingThought(text: "Be present with this swing. Forget the last one."),
        WaitingThought(text: "Slow your mind down before you speed your swing up."),
        WaitingThought(text: "Feel the movement. Notice the contact. Learn from the result."),
        WaitingThought(text: "A clear mind creates space for a natural swing."),
        WaitingThought(text: "Don't let frustration become your next swing."),
        WaitingThought(text: "Confidence comes from preparation, not perfection."),
        WaitingThought(text: "Trust what you have practised."),
        WaitingThought(text: "Your best swing is still ahead of you."),
        WaitingThought(text: "Don't judge your ability by your worst shot."),
        WaitingThought(text: "Believe in the swing you're building, not just the swing you have today."),
        WaitingThought(text: "A poor shot is feedback, not failure."),
        WaitingThought(text: "Every miss has information. Learn to listen."),
        WaitingThought(text: "Don't hit another ball until you understand what the last one taught you."),
        WaitingThought(text: "Replace criticism with curiosity."),
        WaitingThought(text: "The best learners are not afraid of getting things wrong."),
        WaitingThought(text: "Don't chase a perfect swing. Build a repeatable one."),
        WaitingThought(text: "Sometimes less effort produces better results."),
        WaitingThought(text: "Find your rhythm before searching for more power."),
        WaitingThought(text: "Good contact starts with balance and awareness."),
        WaitingThought(text: "Develop a swing that works for your body, not someone else's."),
        WaitingThought(text: "Your golf swing should evolve as you do."),
        WaitingThought(text: "Distance isn't everything. Control, balance and consistency count."),
        WaitingThought(text: "Getting older doesn't mean getting worse at golf. It means learning to adapt."),
        WaitingThought(text: "Work with your body, not against it."),
        WaitingThought(text: "There is always another level of understanding to discover."),
        WaitingThought(text: "Ten purposeful swings are worth more than fifty careless ones."),
        WaitingThought(text: "Build good habits when nobody is keeping score."),
        WaitingThought(text: "Consistency is built through repetition with awareness."),
        WaitingThought(text: "Know what you're practising before you start."),
        WaitingThought(text: "Finish your session knowing what you learned, not just how many balls you hit."),
        WaitingThought(text: "Never lose the enjoyment of hitting a really good golf shot."),
        WaitingThought(text: "Golf is a journey, not a destination."),
        WaitingThought(text: "Celebrate progress, however small."),
        WaitingThought(text: "The range is your laboratory. Experiment, learn and enjoy."),
        WaitingThought(text: "You don't need to be a great golfer to enjoy becoming a better one."),
        WaitingThought(text: "Your mind is part of your golf equipment. Train it too."),
        WaitingThought(text: "Relaxation is not the absence of effort. It's the absence of unnecessary tension."),
        WaitingThought(text: "Don't let one bad swing define your practice session."),
        WaitingThought(text: "Play the shot in your imagination before you play it with your club."),
        WaitingThought(text: "The greatest improvement happens when your body, mind and intentions work together."),
    ]

    /// A thought for the next clip: any but the one shown last
    static func next(after last: Int?, count: Int = all.count, using generator: inout some RandomNumberGenerator) -> Int {
        guard count > 1 else { return 0 }
        guard let last, (0 ..< count).contains(last) else { return Int.random(in: 0 ..< count, using: &generator) }
        // One of the others, each as likely as the next
        let pick = Int.random(in: 0 ..< count - 1, using: &generator)
        return pick >= last ? pick + 1 : pick
    }
}

// MARK: - ImportWaitingView

/// The whole screen while a clip is analysed: one thought, faded in and left for as long as the
/// clip takes, with the progress under it. A new clip brings another thought. The golfer can put
/// it away and keep browsing; the cards on Swings carry on showing the progress.
struct ImportWaitingView: View {
    let importer: SwingImporter
    let onHide: () -> Void

    @AppStorage("import.lastThought") private var lastThought = -1
    @State private var shown: Int?
    @State private var isVisible = false

    private var job: SwingImporter.Job? { importer.jobs.first(where: \.isActive) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PlainRoundButton(symbol: .close, label: "Keep browsing", action: onHide)
                    .accessibilityIdentifier("waiting.hide")
                Spacer()
            }
            .padding(.horizontal, Design.Space.margin)
            .padding(.top, Design.Space.tight)

            Spacer(minLength: Design.Space.page)

            if let shown, WaitingThoughts.all.indices.contains(shown) {
                let thought = WaitingThoughts.all[shown]
                VStack(alignment: .leading, spacing: Design.Space.gap) {
                    Text("Golf Tips")
                        .font(Design.TextStyle.sectionTitle)
                        .foregroundStyle(Design.Palette.accent)
                        .accessibilityAddTraits(.isHeader)
                    Text(thought.text)
                        .font(Design.TextStyle.screenTitle)
                        .foregroundStyle(Design.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Design.Space.page)
                .opacity(isVisible ? 1 : 0)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("waiting.thought")
            }

            Spacer(minLength: Design.Space.page)

            DesignPanel(spacing: Design.Space.tight) {
                Text(ImportCards.title(for: importer.jobs))
                    .font(Design.TextStyle.headline)
                    .foregroundStyle(Design.Palette.text)
                DesignProgressBar(fraction: job.map { ImportCards.fraction($0.state) } ?? 1)
                Text(job.map(ImportCards.line) ?? "Imported")
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.secondText)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("waiting.progress")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .background { TipsBackdrop() }
        .environment(\.colorScheme, .dark)
        // A thought for each clip: the first when the screen comes up, another when the next clip starts
        .task(id: job?.id) {
            guard job != nil || shown == nil else { return }
            isVisible = false
            var generator = SystemRandomNumberGenerator()
            let pick = WaitingThoughts.next(after: lastThought >= 0 ? lastThought : nil, using: &generator)
            lastThought = pick
            shown = pick
            withAnimation(.easeIn(duration: 0.9)) { isVisible = true }
        }
    }
}

// MARK: - TipsBackdrop

/// Behind a tip, on the waiting screen and Golf Tips in Settings
struct TipsBackdrop: View {
    /// The owner's photograph of a golfer walking down the course (Welcome's own), softly blurred
    /// and darkened so the thought reads over it (the owner, 24 Nov 2026: the screen was all black)
    var body: some View {
        ZStack {
            Design.Palette.ground
            // Filled into the screen's own size, never widening it
            Color.clear
                .overlay {
                    Image("welcome-walk")
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 5, opaque: true)
                        .opacity(0.65)
                }
                .clipped()
            LinearGradient(
                colors: [Design.Palette.ground.opacity(0.35), Design.Palette.ground.opacity(0.85)],
                startPoint: .top, endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
