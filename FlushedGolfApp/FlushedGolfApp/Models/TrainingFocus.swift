// MARK: - TrainingFocus.swift

// FlushedGolf - The one thing the golfer is working on, kept until they change it
//
// Docs/COACH_LOOP_PLAN_2026-12-01.md, change A (the owner: "Yes", 1 Dec 2026). Stored in the swing
// library (schema version 4, `FlushedSchema.swift`), on the phone only. One focus is active at a
// time; an ended one is kept, with when and why it ended. The reps are never stored: they are
// judged from each swing's own measurements (`SwingPreview.measure`), so a swing analysed again is
// judged again, and a deleted swing drops out.

import FlushedGolfCore
import Foundation
import SwiftData
import UIKit

// MARK: - TrainingFocus

@Model
final class TrainingFocus {
    var id: UUID
    /// `CoachingNote.Focus` raw value
    var focusRaw: String
    var setAt: Date
    /// Nil while it is the focus
    var endedAt: Date?
    /// Why it ended: "replaced" or "stopped"
    var endReason: String?
    /// `SwingDrill` raw value: the drill chosen with it
    var drillRaw: String?
    /// The golfer's swings in the `baselineWindow` before it was set, judged as reps
    var baselineMet: Int
    var baselineJudged: Int

    init(focus: CoachingNote.Focus, drill: SwingDrill?, setAt: Date, baselineMet: Int, baselineJudged: Int) {
        id = UUID()
        focusRaw = focus.rawValue
        self.setAt = setAt
        drillRaw = drill?.rawValue
        self.baselineMet = baselineMet
        self.baselineJudged = baselineJudged
    }

    var focus: CoachingNote.Focus? { CoachingNote.Focus(rawValue: focusRaw) }
    var drill: SwingDrill? { drillRaw.flatMap(SwingDrill.init(rawValue:)) }
    var isActive: Bool { endedAt == nil }
}

// MARK: - TrainingFocusStore

/// Setting, ending and reading the focus, and judging the golfer's swings against it
@MainActor
enum TrainingFocusStore {
    /// How far back the baseline looks when a focus is set
    static let baselineWindow: TimeInterval = 30 * 86_400

    static func active(in context: ModelContext) -> TrainingFocus? {
        var descriptor = FetchDescriptor<TrainingFocus>(
            predicate: #Predicate { $0.endedAt == nil },
            sortBy: [SortDescriptor(\.setAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Makes `focus` the one thing to work on: any other is ended as replaced, and the baseline is
    /// the golfer's swings of the last 30 days, judged as reps
    @discardableResult
    static func set(_ focus: CoachingNote.Focus, drill: SwingDrill?, now: Date = .now, in context: ModelContext) async -> TrainingFocus? {
        guard TrainingRules.isTrainable(focus) else { return nil }
        let since = now.addingTimeInterval(-baselineWindow)
        let descriptor = FetchDescriptor<RecordedSwing>(predicate: #Predicate { $0.recordedAt >= since && $0.recordedAt <= now })
        let swings = ((try? context.fetch(descriptor)) ?? []).filter { !$0.isSample }
        let measures = await RepMeasures.load(swings, in: context)
        let outcomes = swings.compactMap { measures[$0.id] }.map { TrainingRules.judge(focus, $0) }
        let tally = SessionTally(start: since, outcomes: outcomes)

        for old in activeAll(in: context) {
            old.endedAt = now
            old.endReason = "replaced"
        }
        let new = TrainingFocus(focus: focus, drill: drill, setAt: now, baselineMet: tally.met, baselineJudged: tally.judged)
        context.insert(new)
        try? context.save()
        return new
    }

    static func stop(in context: ModelContext, now: Date = .now) {
        for focus in activeAll(in: context) {
            focus.endedAt = now
            focus.endReason = "stopped"
        }
        try? context.save()
    }

    private static func activeAll(in context: ModelContext) -> [TrainingFocus] {
        (try? context.fetch(FetchDescriptor<TrainingFocus>(predicate: #Predicate { $0.endedAt == nil }))) ?? []
    }

    /// The practice sessions since the focus was set, each with its reps judged
    static func sessions(for focus: TrainingFocus, swings: [RecordedSwing], measures: [UUID: RepMeasure]) -> [SessionTally] {
        guard let kind = focus.focus else { return [] }
        let since = swings.filter { $0.recordedAt >= focus.setAt && !$0.isSample }
        // The same sessions as Swings shows: a new one after half an hour or on a new day
        return SwingSession.sessions(visible: since, all: since).reversed().map { session in
            SessionTally(
                start: session.start,
                outcomes: session.tiles.map { tile in measures[tile.swing.id].map { TrainingRules.judge(kind, $0) } ?? .notJudged }
            )
        }
    }
}

// MARK: - RepMeasures

/// Each swing's measured figures for judging reps: from its saved preview when that is current,
/// otherwise worked out from its analysis off the main actor, and the preview saved for the tiles
@MainActor
enum RepMeasures {
    static func load(_ swings: [RecordedSwing], in context: ModelContext) async -> [UUID: RepMeasure] {
        var result: [UUID: RepMeasure] = [:]
        var toBuild: [RecordedSwing] = []
        for swing in swings where !swing.isProcessing {
            if let preview = current(swing) {
                if let measure = preview.measure { result[swing.id] = measure }
            } else if swing.analysisCache != nil || swing.clubs != nil {
                toBuild.append(swing)
            }
        }
        let isLeftHanded = UserPreferences.shared.handedness == .left
        for swing in toBuild {
            let analysisCache = swing.analysisCache
            let clubs = swing.clubs
            let fps = swing.frameRate
            let club = swing.club
            let aspect = aspect(of: swing)
            let preview = await Task.detached(priority: .userInitiated) {
                SwingPreview.build(analysisCache: analysisCache, clubs: clubs, fps: fps, aspect: aspect, isLeftHanded: isLeftHanded, club: club)
            }.value
            guard swing.modelContext != nil, !swing.isDeleted else { continue }
            swing.previewData = try? JSONEncoder().encode(preview)
            if let measure = preview.measure { result[swing.id] = measure }
        }
        if !toBuild.isEmpty { try? context.save() }
        return result
    }

    /// The picture's shape as shown, width over height: the saved picture's, as the tiles use it
    /// (the checks from behind are measured in the picture's own proportions), or the video's
    static func aspect(of swing: RecordedSwing) -> CGFloat {
        if let data = swing.thumbnail, let image = UIImage(data: data), image.size.height > 0 {
            return image.size.width / image.size.height
        }
        return SwingTile.fallbackAspect(swing)
    }

    /// The swing's saved preview, if it is of this version and for its club
    static func current(_ swing: RecordedSwing) -> SwingPreview? {
        guard let data = swing.previewData,
              let preview = try? JSONDecoder().decode(SwingPreview.self, from: data),
              preview.version == SwingPreview.currentVersion,
              preview.club == swing.club
        else { return nil }
        return preview
    }
}
