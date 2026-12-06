// MARK: - TrainingRulesTests.swift

// FlushedGolf - A focus's reps are judged on measured figures only, and the next step comes from
// fixed rules (Docs/COACH_LOOP_PLAN_2026-12-01.md)

import Foundation
@testable import FlushedGolfCore
import Testing

struct TrainingRulesTests {
    private let day = Date(timeIntervalSince1970: 1_796_000_000)

    private func session(_ n: Int, met: Int, judged: Int, notJudged: Int = 0) -> SessionTally {
        SessionTally(start: day.addingTimeInterval(Double(n) * 86_400), met: met, judged: judged, notJudged: notJudged)
    }

    // MARK: Judging one swing

    @Test func tempoMeetsTheFocusOnlyInTheUsualBand() {
        #expect(TrainingRules.judge(.tempoQuick, RepMeasure(tempoRatio: 3.1)) == .met)
        #expect(TrainingRules.judge(.tempoQuick, RepMeasure(tempoRatio: 2.2)) == .missed)
        #expect(TrainingRules.judge(.tempoSlow, RepMeasure(tempoRatio: 4.4)) == .missed)
        // Judged on the figure as written: 2.3 is written 2½:1, which is in the band
        #expect(TrainingRules.judge(.tempoQuick, RepMeasure(tempoRatio: 2.3)) == .met)
    }

    @Test func aWedgeIsJudgedOnItsOwnBand() {
        #expect(TrainingRules.judge(.tempoQuick, RepMeasure(tempoRatio: 2.1, club: .wedges)) == .met)
        #expect(TrainingRules.judge(.tempoQuick, RepMeasure(tempoRatio: 2.1, club: .irons)) == .missed)
    }

    @Test func aSwingWithoutTheFigureIsNotJudgedNeverMissed() {
        #expect(TrainingRules.judge(.tempoQuick, RepMeasure()) == .notJudged)
        #expect(TrainingRules.judge(.overTheTop, RepMeasure(tempoRatio: 3)) == .notJudged)
        #expect(TrainingRules.judge(.fromInside, RepMeasure(planeChecked: true)) == .notJudged, "not a fault since 1 Dec 2026")
        #expect(TrainingRules.judge(.downAboveBack, RepMeasure(planeChecked: true)) == .notJudged)
        #expect(TrainingRules.judge(.keep, RepMeasure(tempoRatio: 3)) == .notJudged)
    }

    @Test func planeFocusesAreJudgedOnTheirOwnFault() {
        let over = RepMeasure(planeChecked: true, planeFault: .aboveShoulderLine)
        let inside = RepMeasure(planeChecked: true, planeFault: nil)
        let between = RepMeasure(planeChecked: true, planeFault: nil)
        #expect(TrainingRules.judge(.overTheTop, over) == .missed)
        #expect(TrainingRules.judge(.overTheTop, inside) == .met)
        #expect(TrainingRules.judge(.overTheTop, between) == .met)
        #expect(TrainingRules.judge(.downAboveBack, RepMeasure(track: .above)) == .missed)
        #expect(TrainingRules.judge(.downAboveBack, RepMeasure(track: .below)) == .met)
    }

    @Test func theMeasureIsTakenFromTheObservations() {
        var observations = SwingObservations()
        observations.tempo = .init(ratio: 3.2, backswing: 0.8, downswing: 0.25, club: .driver)
        let measure = RepMeasure(observations)
        #expect(measure.tempoRatio == 3.2)
        #expect(measure.club == .driver)
        #expect(!measure.planeChecked)
        #expect(measure.track == nil)
    }

    @Test func theMeasureSurvivesSavingAndReading() throws {
        let measure = RepMeasure(tempoRatio: 2.9, club: .wedges, planeChecked: true, planeFault: .belowShaftLine, track: .same)
        let read = try JSONDecoder().decode(RepMeasure.self, from: JSONEncoder().encode(measure))
        #expect(read == measure)
    }

    @Test func theVoiceSaysWhichWayATempoMissed() {
        #expect(TrainingRules.spokenOutcome(.tempoQuick, .missed, measure: RepMeasure(tempoRatio: 2.0)) == "Quick.")
        #expect(TrainingRules.spokenOutcome(.tempoQuick, .missed, measure: RepMeasure(tempoRatio: 4.6)) == "Slow.")
        #expect(TrainingRules.spokenOutcome(.overTheTop, .notJudged, measure: RepMeasure()) == "Not seen.")
    }

    @Test func onlyFocusesWithAFigureCanBeTrained() {
        #expect(CoachingNote.Focus.allCases.filter(TrainingRules.isTrainable) == [.overTheTop, .downAboveBack, .tempoQuick, .tempoSlow])
        for focus in CoachingNote.Focus.allCases where TrainingRules.isTrainable(focus) {
            #expect(!TrainingRules.criterion(focus).isEmpty)
            #expect(!SwingCoaching.drills(for: focus).isEmpty, "a trainable focus has a drill")
        }
    }

    @Test func everyDrillHasItsHarderAndEasierVersionsAndSafety() {
        for drill in SwingDrill.allCases {
            #expect(!drill.progression.isEmpty)
            #expect(!drill.regression.isEmpty)
            #expect(!drill.safety.isEmpty)
            #expect(!drill.addresses.isEmpty, "\(drill) is offered for something")
        }
    }

    // MARK: A session

    @Test func aSessionCountsOnlyWhatWasJudged() {
        let tally = SessionTally(start: day, outcomes: [.met, .missed, .notJudged, .met, .notJudged])
        #expect(tally.met == 2)
        #expect(tally.judged == 3)
        #expect(tally.notJudged == 2)
        #expect(SessionTally(start: day, outcomes: [.notJudged]).share == nil)
    }

    // MARK: Progress and the next step

    @Test func nothingIsClaimedUnderTwentyJudgedReps() {
        let progress = FocusProgress.make(baselineMet: 2, baselineJudged: 10, sessions: [
            session(1, met: 9, judged: 9), session(2, met: 9, judged: 9),
        ])
        #expect(progress.judgedSince == 18)
        #expect(progress.standing == .notEnough)
        #expect(progress.nextStep == .keepGoing)
    }

    @Test func threeStrongSessionsMoveOn() {
        let progress = FocusProgress.make(baselineMet: 4, baselineJudged: 10, sessions: [
            session(1, met: 8, judged: 10), session(2, met: 9, judged: 10), session(3, met: 8, judged: 10),
        ])
        #expect(progress.standing == .improving)
        #expect(progress.nextStep == .moveOn)
        #expect(progress.recentMet == 25)
        #expect(progress.recentJudged == 30)
    }

    @Test func threeWeakSessionsStepBack() {
        let progress = FocusProgress.make(baselineMet: 5, baselineJudged: 10, sessions: [
            session(1, met: 3, judged: 10), session(2, met: 2, judged: 10), session(3, met: 3, judged: 10),
        ])
        #expect(progress.standing == .worse)
        #expect(progress.nextStep == .stepBack)
    }

    @Test func fiveFlatSessionsAskForARethink() {
        let progress = FocusProgress.make(baselineMet: 5, baselineJudged: 10, sessions: (1 ... 5).map { session($0, met: 5, judged: 10) })
        #expect(progress.standing == .steady)
        #expect(progress.nextStep == .rethink)
    }

    @Test func aSmallSessionDoesNotCountTowardsAStep() {
        // Three strong sessions, but the middle one had only four judged reps
        let progress = FocusProgress.make(baselineMet: 4, baselineJudged: 10, sessions: [
            session(1, met: 9, judged: 10), session(2, met: 4, judged: 4), session(3, met: 9, judged: 10),
            session(4, met: 3, judged: 10),
        ])
        #expect(progress.counted.count == 3)
        #expect(progress.nextStep == .keepGoing)
    }

    @Test func withoutABaselineThereIsNoComparison() {
        let progress = FocusProgress.make(baselineMet: 1, baselineJudged: 2, sessions: [
            session(1, met: 7, judged: 10), session(2, met: 7, judged: 10), session(3, met: 6, judged: 10),
        ])
        #expect(progress.standing == .noBaseline)
        #expect(progress.baselineShare == 0.5)
    }

    @Test func theNextStepSentenceNamesTheDrillsOwnVersion() {
        #expect(TrainingRules.nextStepSentence(.moveOn, drill: .countIt).contains(SwingDrill.countIt.progression))
        #expect(TrainingRules.nextStepSentence(.stepBack, drill: .countIt).contains(SwingDrill.countIt.regression))
    }
}
