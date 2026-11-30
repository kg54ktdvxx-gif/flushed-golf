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
                noted(job, note)
            }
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

    private func noted(_ job: SwingImporter.Job, _ note: String) -> some View {
        let parts = Self.parts(of: note)
        return VStack(alignment: .leading, spacing: Design.Space.gap) {
            HStack(alignment: .top, spacing: Design.Space.gap) {
                Image(symbol: .slowMotion)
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
            Button("Dismiss") { importer.dismiss(job) }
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

/// Something to read while a clip is analysed: the owner's own list (20 Nov 2026), one per clip
struct WaitingThought: Equatable {
    let text: String
    /// Who said it, or what it means
    var note: String?
}

enum WaitingThoughts {
    static let all: [WaitingThought] = [
        WaitingThought(text: "Golf is a game that is played on a five-inch course—the distance between your ears.", note: "Bobby Jones"),
        WaitingThought(text: "The most important shot in golf is the next one.", note: "Often attributed to Ben Hogan"),
        WaitingThought(text: "Golf is not a game of perfect.", note: "Dr. Bob Rotella"),
        WaitingThought(text: "You must play the shot you have, not the shot you wish you had."),
        WaitingThought(text: "Don't let one bad shot become two."),
        WaitingThought(text: "Stay in the present. The past is gone, and the future hasn't happened."),
        WaitingThought(text: "Confidence comes from preparation."),
        WaitingThought(text: "A smart golfer plays away from trouble."),
        WaitingThought(text: "Take your medicine.", note: "When in trouble, minimise damage rather than attempting a miracle shot."),
        WaitingThought(text: "Golf is a game of misses.", note: "The goal is to manage your bad shots, not eliminate them."),
        WaitingThought(text: "Aim for the fat part of the green."),
        WaitingThought(text: "Never follow a bad shot with a stupid shot."),
        WaitingThought(text: "Play within yourself.", note: "Choose shots you can execute consistently."),
        WaitingThought(text: "The safest shot is often the best shot."),
        WaitingThought(text: "Don't attack pins you cannot afford to miss."),
        WaitingThought(text: "Drive for show, putt for dough."),
        WaitingThought(text: "Your score is determined by your mistakes, not just your best shots."),
        WaitingThought(text: "A bogey is better than a double.", note: "Protect your score when things go wrong."),
        WaitingThought(text: "Commit to every shot, regardless of the outcome."),
        WaitingThought(text: "Good golf is patience rewarded."),
        WaitingThought(text: "Next shot. Next decision."),
        WaitingThought(text: "Don't compound mistakes."),
        WaitingThought(text: "Play to your strengths."),
        WaitingThought(text: "Accept the outcome; control the process."),
        WaitingThought(text: "When in doubt, take the conservative option."),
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
                    if let note = thought.note {
                        Text(note)
                            .font(Design.TextStyle.body)
                            .foregroundStyle(Design.Palette.secondText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
        .background { backdrop }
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

    /// The owner's photograph of a golfer walking down the course (Welcome's own), softly blurred
    /// and darkened so the thought reads over it (the owner, 24 Nov 2026: the screen was all black)
    private var backdrop: some View {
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
