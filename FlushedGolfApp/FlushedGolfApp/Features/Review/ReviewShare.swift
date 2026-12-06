// MARK: - ReviewShare.swift

// FlushedGolf - Share a swing: the video with what the review shows drawn in, saved to Photos or
// sent through the iPhone's share sheet
//
// Stage 5 of Docs/LONG_TERM_PLAN_2026-11-18.md (18 Nov 2026). Replaces SocialShareSheet, the March
// 2026 design with Instagram, TikTok and WhatsApp buttons: Stories have needed a Meta app ID since
// January 2023, so that button could only fail, and the share sheet reaches all three. The owner
// chose Save to Photos plus the share sheet.
//
// Rebuilt on the design system in R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn in R3 ("Share"):
// a sheet with the one close, the swing as a tile, the three switches in one group, and one green
// button. While the video is made the buttons give way to its progress; once saved, Save to
// Photos gives way to saying so.

import AVFoundation
import FlushedGolfCore
import SwiftUI

// MARK: - ShareSwingSheet

struct ShareSwingSheet: View {
    let videoURL: URL
    let analysisResult: SwingAnalysisResult

    @Environment(\.dismiss) private var dismiss
    @State private var exportService = SwingExportService()
    @State private var config: SwingExportService.ExportConfig
    @State private var thumbnail: UIImage?
    @State private var working: Action?
    @State private var saved = false
    @State private var errorMessage: String?
    /// The last export and the settings it was made with, reused while they don't change
    @State private var exported: (url: URL, clubPath: Bool, body: Bool, name: Bool, plane: Bool, strobe: Bool)?
    /// Strobe Effect, offered only for swings filmed at 240 fps
    let strobe: ReviewStrobe?
    let frameRate: Double
    @State private var includesStrobe: Bool

    private enum Action { case save, share }

    /// - Parameters: the layers the review shows now, so the video carries the same ones
    init(
        videoURL: URL, analysisResult: SwingAnalysisResult, showsClubPath: Bool, showsBody: Bool, showsPlane: Bool = false,
        strobe: ReviewStrobe? = nil, frameRate: Double = 0
    ) {
        self.strobe = strobe
        self.frameRate = frameRate
        _includesStrobe = State(initialValue: strobe?.isOn ?? false)
        self.videoURL = videoURL
        self.analysisResult = analysisResult
        // Not narrowed by what the analysis holds now: opened while the review is still loading,
        // the analysis is empty and the path would stay off once it arrived (18 Nov 2026). The
        // exporter draws a layer only where there is something to draw.
        var config = SwingExportService.ExportConfig.default
        // The Strobe Effect or the club path, never both (the owner, 2 Dec 2026): the heads win
        // when the review shows them
        config.includeClubTrail = showsClubPath && !(strobe?.isOn ?? false)
        config.includeSkeleton = showsBody
        config.includeBallFlight = true
        config.includePhaseMarkers = false
        // The plane lines from behind, as the review shows them (29 Nov 2026)
        config.includePlaneLines = showsPlane
        config.isLeftHanded = UserPreferences.shared.handedness == .left
        _config = State(initialValue: config)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                preview
                layers
                actions
            }
            .padding(.horizontal, Design.Space.margin)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .alert("Couldn't make the video", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .designSheet(title: "Share") { dismiss() }
        // A different video can be saved too
        .onChange(of: [config.includeClubTrail, config.includeSkeleton, config.includeWatermark, config.includePlaneLines, includesStrobe]) { saved = false }
        .task { await makeThumbnail() }
        .onDisappear { exportService.cleanupExportedFiles() }
    }

    // MARK: - Pieces

    /// The swing as a tile: its frame at impact, with its tempo
    private var preview: some View {
        DesignSwingTile(footer: Self.tempo(analysisResult)) {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Design.Palette.raised
            }
        }
        .frame(width: 124)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The swing at impact")
    }

    /// What is drawn on the video
    private var layers: some View {
        let leftPicture = Self.clubLeftPicture(analysisResult)
        let hasPath = Self.hasClubPath(analysisResult) && !leftPicture
        let hasBody = Self.hasBody(analysisResult)
        let hasPlane = Self.hasPlane(analysisResult)
        return DesignGroup {
            row(
                "Club Path", detail: hasPath ? nil : leftPicture ? "The club left the picture" : "Not found in this swing",
                isOn: oneOf(shown($config.includeClubTrail, if: hasPath), turnsOff: $includesStrobe), enabled: hasPath
            )
            row("Body", detail: hasBody ? nil : "Not found in this swing", isOn: shown($config.includeSkeleton, if: hasBody), enabled: hasBody)
            row("Plane Lines", detail: hasPlane ? nil : "Measured from behind only", isOn: shown($config.includePlaneLines, if: hasPlane), enabled: hasPlane)
            // Not offered at all below 240 fps (the owner, 2 Dec 2026)
            if strobeAvailable {
                row("Strobe Effect", detail: "Each club head stays as the swing plays", isOn: oneOf($includesStrobe, turnsOff: $config.includeClubTrail), enabled: true)
            }
            row("Flushed Golf Logo", detail: "In the corner", isOn: $config.includeWatermark, enabled: true)
        }
        .disabled(working != nil)
    }

    /// Off while the swing has nothing for the layer, without changing the choice underneath
    private var strobeAvailable: Bool {
        strobe != nil && ReviewStrobe.isAvailable(frameRate: frameRate, hasSwing: analysisResult.clubSwing != nil)
    }

    private func shown(_ value: Binding<Bool>, if available: Bool) -> Binding<Bool> {
        Binding(get: { available && value.wrappedValue }, set: { value.wrappedValue = $0 })
    }

    /// The Strobe Effect and the club path are shared one at a time (the owner, 2 Dec 2026: "You
    /// can either share the stobe or the animation. You cant share both"): turning one on turns
    /// the other off
    private func oneOf(_ value: Binding<Bool>, turnsOff other: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue }, set: { on in
            value.wrappedValue = on
            if on { other.wrappedValue = false }
        })
    }

    private func row(_ title: String, detail: String?, isOn: Binding<Bool>, enabled: Bool) -> some View {
        DesignRow(title: title, subtitle: detail, tint: enabled ? Design.Palette.text : Design.Palette.secondText) {
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .tint(Design.Palette.accent)
                .disabled(!enabled)
        }
    }

    /// One thing at a time: the progress while a video is made; otherwise Save to Photos (or that
    /// it was saved) and Share
    @ViewBuilder
    private var actions: some View {
        if let working {
            VStack(alignment: .leading, spacing: Design.Space.gap) {
                Text(working == .save ? "Making the video for Photos" : "Making the video to share")
                    .font(Design.TextStyle.headline)
                    .foregroundStyle(Design.Palette.text)
                DesignProgressBar(fraction: exportService.exportProgress)
            }
            .designCard(raised: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("share.making")
        } else {
            VStack(spacing: 10) {
                if saved {
                    HStack(spacing: Design.Space.tight) {
                        Image(symbol: .check)
                            .font(Design.TextStyle.body.weight(.semibold))
                            .foregroundStyle(Design.Palette.accent)
                            .accessibilityHidden(true)
                        Text("Saved to Photos")
                            .font(Design.TextStyle.headline)
                            .foregroundStyle(Design.Palette.text)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("share.saved")
                } else {
                    Button {
                        run(.save)
                    } label: {
                        Text("Save to Photos")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(DesignCapsuleButtonStyle())
                    .accessibilityIdentifier("share.save")
                }

                Button {
                    run(.share)
                } label: {
                    Label("Share…", symbol: .share)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(DesignCapsuleButtonStyle(kind: .onSurface))
                .accessibilityIdentifier("share.share")

                Text("Messages, Instagram, WhatsApp and the rest of your apps")
                    .font(Design.TextStyle.note)
                    .foregroundStyle(Design.Palette.secondText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Actions

    private func run(_ action: Action) {
        working = action
        saved = false
        Task {
            defer { working = nil }
            do {
                let url = try await video()
                switch action {
                case .save:
                    try await exportService.saveToPhotos(url: url)
                    saved = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                case .share:
                    exportService.shareVideo(url: url, thumbnail: thumbnail, title: "My golf swing")
                }
            } catch {
                errorMessage = error.localizedDescription
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    /// The exported video for the current settings, made once
    private func video() async throws -> URL {
        let withStrobe = strobeAvailable && includesStrobe
        if let exported, exported.clubPath == config.includeClubTrail, exported.body == config.includeSkeleton,
           exported.name == config.includeWatermark, exported.plane == config.includePlaneLines, exported.strobe == withStrobe,
           FileManager.default.fileExists(atPath: exported.url.path) {
            return exported.url
        }
        // The switch for the path keeps its setting while the swing has no path to show. What is
        // drawn follows the swing: no path of a club that left the picture.
        var drawn = config
        if Self.clubLeftPicture(analysisResult) { drawn.includeClubTrail = false }
        if !Self.hasPlane(analysisResult) { drawn.includePlaneLines = false }
        if withStrobe, let strobe {
            drawn.strobe = await strobe.prepare(videoURL: videoURL, frameRate: frameRate, analysis: analysisResult)
        }
        let url = try await exportService.exportVideo(sourceURL: videoURL, analysisResult: analysisResult, config: drawn)
        exported = (url, config.includeClubTrail, config.includeSkeleton, config.includeWatermark, config.includePlaneLines, withStrobe)
        return url
    }

    /// The frame at impact when a swing was found; otherwise 40% of the way through
    private func makeThumbnail() async {
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        // The exact frame: by default the generator returns the nearest keyframe, which showed the
        // top of the backswing for impact (seen on the simulator, 18 Nov 2026)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let seconds: Double
        if let impact = analysisResult.clubSwing?.impact.time {
            seconds = impact
        } else {
            seconds = ((try? await asset.load(.duration).seconds) ?? 3) * 0.4
        }
        if let (image, _) = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) {
            thumbnail = UIImage(cgImage: image)
        }
    }

    /// "3.6:1", when the swing has a tempo
    private static func tempo(_ result: SwingAnalysisResult) -> String? {
        guard let ratio = result.metrics?.tempoRatio, ratio > 0, ratio.isFinite else { return nil }
        return SwingText.tempo(Double(ratio))
    }

    private static func hasClubPath(_ result: SwingAnalysisResult) -> Bool {
        result.frames.values.contains { $0.club?.clubHead != nil }
    }

    /// The club was cut off by the picture during the swing: the review draws no path, and
    /// neither does the video that is shared. (A head that went to the edge and came back has
    /// its path, with a gap, in both.)
    static func clubLeftPicture(_ result: SwingAnalysisResult) -> Bool {
        ClubInFrame.leaving(during: result.clubSwing, clubs: result.frames.values.compactMap(\.club))?.hasPath == false
    }

    /// The plane lines need the head and the hands at address (`AddressShaftLineView`)
    static func hasPlane(_ result: SwingAnalysisResult) -> Bool {
        result.clubSwing?.addressHands != nil
    }

    private static func hasBody(_ result: SwingAnalysisResult) -> Bool {
        result.frames.values.contains { $0.pose != nil }
    }
}
