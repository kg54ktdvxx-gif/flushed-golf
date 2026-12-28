// MARK: - PracticeReplayOverlay.swift

// FlushedGolf - Instant replay between swings
//
// The swing just saved, looping in slow motion across the whole screen, with its tempo and a way
// to delete it. It closes itself after a few seconds, or as soon as the next swing starts
// recording, or at a tap on the picture, so the golfer never has to walk back to the phone.
//
// Rebuilt on the design system in R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn in R3 ("Film,
// the swing just saved"): the picture full screen and a panel at the foot. Keeping is what
// happens when nothing is touched, so there is no Keep button and no countdown.

import AVFoundation
import SwiftData
import SwiftUI

// MARK: - PracticeReplayOverlay

struct PracticeReplayOverlay: View {
    let swing: RecordedSwing
    /// The replay is over: the swing is kept
    let onKeep: () -> Void
    let onDelete: () -> Void

    /// Seconds before the replay closes itself.
    private static let autoCloseSeconds = 8
    /// Half speed: a 240 fps swing at half speed is slow enough to follow and over in a few seconds
    private nonisolated static let rate: Float = 0.5

    @Environment(\.modelContext) private var modelContext

    @State private var player: AVPlayer?
    @State private var number: Int?
    @State private var loopObserver: NSObjectProtocol?
    /// Delete asks first; the replay stops counting down while it does
    @State private var confirmDelete = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Design.Palette.ground.ignoresSafeArea()
            if let player {
                LoopingPlayerLayer(player: player)
                    .ignoresSafeArea()
            }
            // A tap on the picture puts the replay away; the swing is kept
            Design.Palette.ground.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture(perform: onKeep)
                .accessibilityElement()
                .accessibilityLabel("Close the replay")
                .accessibilityHint("The swing is kept")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("practice.replay.close")

            VStack(spacing: 0) {
                HStack {
                    GlassChip(text: PracticeReplayText.chip(number: number))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Design.Space.margin)
                .padding(.top, Design.Space.tight)
                Spacer(minLength: 0)
                panel
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
        .task(id: swing.id) {
            number = PracticeSessionController.numberToday(of: swing, modelContext: modelContext)
            startPlayback()
            var secondsLeft = Self.autoCloseSeconds
            while secondsLeft > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                // Paused while Delete asks
                if !confirmDelete { secondsLeft -= 1 }
            }
            onKeep()
        }
        .onDisappear(perform: stopPlayback)
        .accessibilityAction(named: "Delete swing") { confirmDelete = true }
    }

    /// The tempo once the swing has been analysed, that it was saved, and the way to delete it
    private var panel: some View {
        DesignPanel(spacing: 16) {
            HStack(alignment: .bottom, spacing: 20) {
                if let tempo = PracticeText.lastTempo([swing]) {
                    DesignBigNumber(value: tempo, label: "tempo")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(PracticeReplayText.saved(number: number))
                        .font(Design.TextStyle.sectionTitle)
                        .foregroundStyle(Design.Palette.text)
                        .accessibilityIdentifier("practice.replay.saved")
                    Text(swing.isProcessing ? "Analysing club path and tempo…" : "Open it in Swings for the club path")
                        .font(Design.TextStyle.detail)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 6)
            }
            Button {
                confirmDelete = true
            } label: {
                Text("Delete This Swing")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(DesignCapsuleButtonStyle(kind: .danger))
            .accessibilityIdentifier("practice.replay.delete")
            // Asked of the button, and by the swing's number: asked of the whole screen, the
            // question floated over the middle of the replay (found 8 Dec 2026)
            .confirmationDialog(
                number.map { "Delete Swing \($0)?" } ?? "Delete this swing?",
                isPresented: $confirmDelete,
                titleVisibility: .visible
            ) {
                Button("Delete swing", role: .destructive, action: onDelete)
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("The video is removed from this iPhone.")
            }
        }
    }

    private func startPlayback() {
        stopPlayback()
        let item = AVPlayerItem(url: swing.videoURL)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .none
        loopObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak player] _ in
            player?.seek(to: .zero)
            player?.rate = Self.rate
        }
        self.player = player
        player.rate = Self.rate
    }

    private func stopPlayback() {
        player?.pause()
        if let loopObserver {
            NotificationCenter.default.removeObserver(loopObserver)
        }
        loopObserver = nil
        player = nil
    }
}

// MARK: - PracticeReplayText

/// What the replay says, worked out apart from the view
enum PracticeReplayText {
    /// On the picture: which swing, and how slowly it is playing
    static func chip(number: Int?) -> String {
        (number.map { "Swing \($0)" } ?? "Swing") + " · ½×"
    }

    static func saved(number: Int?) -> String {
        number.map { "Swing \($0) saved." } ?? "Swing saved."
    }
}

// MARK: - LoopingPlayerLayer

/// AVPlayerLayer without system controls; aspect-fit so the whole swing is visible.
struct LoopingPlayerLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        // swiftlint:disable:next force_cast
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

// MARK: - CallItFirstOverlay

/// "Call it first": the question on the phone while the replay is held. The golfer answers with
/// the volume buttons from the mat, or here; with no answer the replay plays when the time is up.
struct CallItFirstOverlay: View {
    let number: Int
    /// Say which button means what (the hands-free buttons are on)
    let showsButtonHint: Bool
    let onCall: (PracticeSessionController.FeelCall) -> Void

    @State private var elapsed = false

    var body: some View {
        ZStack {
            Design.Palette.ground.ignoresSafeArea()
            VStack(spacing: Design.Space.gap) {
                Text("Swing \(number)")
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.secondText)
                Text(PracticeSessionController.CallItFirst.question)
                    .font(Design.TextStyle.screenTitle)
                    .foregroundStyle(Design.Palette.text)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Design.Space.gap) {
                    Button("Yes") { onCall(.good) }
                        .buttonStyle(DesignCapsuleButtonStyle())
                        .accessibilityIdentifier("practice.call.good")
                    Button("No") { onCall(.not) }
                        .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary))
                        .accessibilityIdentifier("practice.call.not")
                }
                .padding(.top, Design.Space.tight)
                DesignProgressBar(fraction: elapsed ? 1 : 0)
                    .frame(maxWidth: 220)
                    .animation(.linear(duration: PracticeSessionController.CallItFirst.seconds), value: elapsed)
                    .accessibilityHidden(true)
                if showsButtonHint {
                    Text(PracticeSessionController.CallItFirst.hint)
                        .font(Design.TextStyle.note)
                        .foregroundStyle(Design.Palette.secondText)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(Design.Space.page)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .onAppear { elapsed = true }
    }
}

