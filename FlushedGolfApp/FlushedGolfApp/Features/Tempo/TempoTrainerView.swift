// MARK: - TempoTrainerView.swift

// FlushedGolf - Tempo Trainer: beats to swing in time with
//
// Rebuilt on the design system on 20 Nov 2026, as drawn in redesign R3: the swing as a ring (start
// and hit at the top, the top of the backswing part-way round), the three beats, the choices as
// rows, and one button. The backswing is drawn in the club path's backswing colour and the
// downswing in its downswing colour, as on a swing's own screen.

import FlushedGolfCore
import SwiftUI

// MARK: - TempoTrainerView

struct TempoTrainerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tempoEngine = TempoEngine()
    @State private var activeSheet: TempoSheet?

    private enum TempoSheet: Identifiable {
        case preset, speed
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, Design.Space.margin)
                .padding(.top, Design.Space.tight)
            ScrollView {
                VStack(spacing: Design.Space.margin) {
                    ring
                        .padding(.top, Design.Space.tight)
                    beats
                    choices
                }
                .padding(.horizontal, Design.Space.margin)
                .padding(.bottom, Design.Space.page)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            DesignBigPlayButton(isPlaying: tempoEngine.isPlaying, startLabel: "Start tempo", stopLabel: "Stop tempo") {
                tempoEngine.toggle()
            }
            .padding(.vertical, Design.Space.tight)
            .frame(maxWidth: .infinity)
            .background(Design.Palette.ground)
        }
        .background(Design.Palette.ground.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .preset: clubSheet
            case .speed: speedSheet
            }
        }
        .onDisappear {
            tempoEngine.cleanup()
        }
    }

    // MARK: - Top

    private var topBar: some View {
        HStack {
            PlainRoundButton(symbol: .close, label: "Close tempo trainer") {
                tempoEngine.stop()
                dismiss()
            }
            Spacer(minLength: 0)
            Text("Tempo Trainer")
                .font(Design.TextStyle.headline)
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            // Green while on; the label says which
            PlainRoundButton(
                symbol: .haptics,
                label: "Haptics \(tempoEngine.hapticsEnabled ? "on" : "off")",
                tint: tempoEngine.hapticsEnabled ? Design.Palette.accent : Design.Palette.secondText
            ) {
                tempoEngine.toggleHaptics()
            }
            PlainRoundButton(
                symbol: .sound,
                label: "Sound \(tempoEngine.audioEnabled ? "on" : "off")",
                tint: tempoEngine.audioEnabled ? Design.Palette.accent : Design.Palette.secondText
            ) {
                tempoEngine.toggleAudio()
            }
        }
    }

    // MARK: - The swing as a ring

    /// Where the top of the backswing falls on the ring: three quarters of the way round at 3:1
    private var topShare: Double {
        let total = tempoEngine.selectedPreset.totalSwingTime
        return total > 0 ? tempoEngine.selectedPreset.backswingTime / total : 0.75
    }

    private var ring: some View {
        let progress = tempoEngine.progress
        let top = topShare
        let line = StrokeStyle(lineWidth: 8, lineCap: .round)
        return ZStack {
            Circle()
                .stroke(Design.Palette.raised, lineWidth: 8)
            // The backswing, then the downswing, in the club path's colours. The engine moves the
            // progress itself, so nothing here is animated.
            Circle()
                .trim(from: 0, to: min(progress, top))
                .stroke(Design.Palette.pathBack, style: line)
                .rotationEffect(.degrees(-90))
            if progress > top {
                Circle()
                    .trim(from: top, to: progress)
                    .stroke(Design.Palette.pathDown, style: line)
                    .rotationEffect(.degrees(-90))
            }
            GeometryReader { geometry in
                let radius = min(geometry.size.width, geometry.size.height) / 2
                ZStack {
                    marker(at: 0, label: "Start and hit", color: Design.Palette.accent, radius: radius)
                    marker(at: top, label: "Top", color: Design.Palette.top, radius: radius)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            VStack(spacing: 4) {
                Text(TempoText.beat(tempoEngine.currentBeat))
                    .font(Design.TextStyle.number)
                    .foregroundStyle(beatColor(tempoEngine.currentBeat))
                    .contentTransition(.interpolate)
                if tempoEngine.isPlaying, tempoEngine.currentBeat == .none {
                    Text("Wait for the start…")
                        .font(Design.TextStyle.detail)
                        .foregroundStyle(Design.Palette.secondText)
                }
            }
        }
        .frame(width: 250, height: 250)
        // The ring stays its size, so the words inside it grow only so far; beyond that
        // "Top" ran into the beat's name
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The swing as a circle: start and hit at the top, the top of the backswing part-way round. Now: \(TempoText.beat(tempoEngine.currentBeat))")
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// A dot on the ring with its name just inside it
    private func marker(at share: Double, label: String, color: Color, radius: CGFloat) -> some View {
        let angle = (share * 360 - 90) * .pi / 180
        let labelRadius = radius - 30
        return ZStack {
            Circle()
                .fill(color)
                .frame(width: 16, height: 16)
                .offset(x: radius * cos(angle), y: radius * sin(angle))
            Text(label)
                .font(Design.TextStyle.note.weight(.semibold))
                .foregroundStyle(color)
                .fixedSize()
                .offset(x: labelRadius * cos(angle), y: labelRadius * sin(angle))
        }
    }

    /// Start in the accent, the top in gold, the hit in the impact colour
    private func beatColor(_ beat: TempoBeat) -> Color {
        switch beat {
        case .none: Design.Palette.text
        case .start: Design.Palette.accent
        case .top: Design.Palette.top
        case .impact: Design.Palette.impact
        }
    }

    // MARK: - The three beats

    private var beats: some View {
        VStack(spacing: Design.Space.gap) {
            HStack(spacing: 0) {
                ForEach([TempoBeat.start, .top, .impact], id: \.rawValue) { beat in
                    let isOn = tempoEngine.currentBeat == beat
                    VStack(spacing: 6) {
                        Circle()
                            .fill(isOn ? beatColor(beat) : Design.Palette.raised)
                            .frame(width: 28, height: 28)
                        Text(TempoText.beat(beat))
                            .font(Design.TextStyle.note)
                            .foregroundStyle(isOn ? Design.Palette.text : Design.Palette.secondText)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            Text(tempoEngine.isPlaying ? "Swing \(tempoEngine.swingCount + 1)" : "Swing your club in time with the beats")
                .font(Design.TextStyle.detail)
                .foregroundStyle(Design.Palette.secondText)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Choices

    private var choices: some View {
        DesignGroup {
            Button {
                activeSheet = .preset
            } label: {
                DesignRow(title: "Club") { DesignRowValue(text: tempoEngine.selectedPreset.name) }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tempo.club")
            Button {
                activeSheet = .speed
            } label: {
                DesignRow(title: "Speed") { DesignRowValue(text: tempoEngine.selectedPreset.speedLevel.displayName) }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tempo.speed")
            Menu {
                Picker("Pause Between Swings", selection: $tempoEngine.delayBetweenSwings) {
                    ForEach([2.0, 3.0, 4.0, 5.0], id: \.self) { seconds in
                        Text(TempoText.seconds(seconds)).tag(seconds)
                    }
                }
            } label: {
                DesignRow(title: "Pause Between Swings") { DesignRowValue(text: TempoText.seconds(tempoEngine.delayBetweenSwings)) }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tempo.pause")
            DesignRow(title: "Swing Time") {
                DesignRowValue(text: TempoText.swingTime(tempoEngine.selectedPreset.totalSwingTime), opens: false)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Sheets

    private var clubSheet: some View {
        ScrollView {
            DesignGroup {
                ForEach(TempoPreset.defaultPresets) { preset in
                    Button {
                        tempoEngine.selectPreset(preset)
                        activeSheet = nil
                    } label: {
                        DesignRow(title: preset.name, subtitle: TempoText.ratio(preset)) {
                            if preset.id == tempoEngine.selectedPreset.id {
                                Image(symbol: .check)
                                    .font(Design.TextStyle.body.weight(.semibold))
                                    .foregroundStyle(Design.Palette.accent)
                                    .accessibilityLabel("Chosen")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(Design.Space.margin)
        }
        .designSheet(title: "Club") { activeSheet = nil }
        .presentationDetents([.medium, .large])
    }

    private var speedSheet: some View {
        ScrollView {
            VStack(spacing: Design.Space.gap) {
                Text(TempoText.speedNote(tempoEngine.selectedPreset))
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.secondText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                DesignGroup {
                    ForEach(SpeedLevel.allCases, id: \.self) { speed in
                        Button {
                            tempoEngine.setSpeed(speed)
                            activeSheet = nil
                        } label: {
                            DesignRow(title: speed.displayName, subtitle: TempoText.speedDetail(speed, preset: tempoEngine.selectedPreset)) {
                                if speed == tempoEngine.selectedPreset.speedLevel {
                                    Image(symbol: .check)
                                        .font(Design.TextStyle.body.weight(.semibold))
                                        .foregroundStyle(Design.Palette.accent)
                                        .accessibilityLabel("Chosen")
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(Design.Space.margin)
        }
        .designSheet(title: "Speed") { activeSheet = nil }
        .presentationDetents([.large])
    }
}

// MARK: - TempoText

/// What the trainer says, worked out apart from the views
enum TempoText {
    static func beat(_ beat: TempoBeat) -> String {
        switch beat {
        case .none: "Ready"
        case .start: "Start"
        case .top: "Top"
        case .impact: "Hit"
        }
    }

    /// "3 s"
    static func seconds(_ seconds: Double) -> String {
        String(format: "%.0f s", seconds)
    }

    /// "0.93 s"
    static func swingTime(_ seconds: Double) -> String {
        String(format: "%.2f s", seconds)
    }

    /// "3:1"
    static func ratio(_ preset: TempoPreset) -> String {
        "Backswing to downswing \(preset.ratioDisplay)"
    }

    /// Under the speeds: every speed keeps the club's ratio
    static func speedNote(_ preset: TempoPreset) -> String {
        "Every speed is \(preset.ratioDisplay). Slower ones give you longer to make the swing."
    }

    /// "0.93 s, the tour average" for the chosen club at a speed
    static func speedDetail(_ speed: SpeedLevel, preset: TempoPreset) -> String {
        var atSpeed = preset
        atSpeed.speedLevel = speed
        let time = swingTime(atSpeed.totalSwingTime)
        return speed == .standard && preset.ratio == 3 ? time + ", the tour average" : time
    }
}

// MARK: - Preview

#Preview {
    TempoTrainerView()
}
