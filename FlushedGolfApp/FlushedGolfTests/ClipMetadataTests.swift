// MARK: - ClipMetadataTests.swift

// FlushedGolf - A clip's length and frame rate come from its picture, not from the whole file
//
// 22 Nov 2026: swings filmed that day were saved with their sound starting up to 16 s late. A
// file was then 23 s long for 4 s of picture, and the app stored 20 frames a second for a clip
// filmed at 118 (`MetadataExtractor`); the analysis was made on those figures. These write a
// small clip with its sound late and check what is read from it.

import AVFoundation
import CoreMedia
import CoreVideo
@testable import FlushedGolf
import FlushedGolfCore
import Foundation
import SwiftData
import Testing

@Suite("Clip metadata")
struct ClipMetadataTests {
    private static let side = 64

    private static func grey(_ level: UInt8) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, side, side, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), Int32(level), CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    /// A tenth of a second of silence at 44,100 samples a second
    private static func silence(at seconds: Double) throws -> CMSampleBuffer {
        let frames = 4_410
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
            mBitsPerChannel: 16, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
            magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        let length = frames * 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: length,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: try #require(block), offsetIntoDestination: 0, dataLength: length)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: try #require(block), formatDescription: try #require(format),
            sampleCount: frames, presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 44_100),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        return try #require(sample)
    }

    /// A clip of `frames` grey pictures at `frameRate`, with half a second of silence that starts
    /// `soundDelay` seconds in (nil: no sound)
    private static func clip(frames: Int, frameRate: Int32, soundDelay: Double?) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-metadata-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: side
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: picture, sourcePixelBufferAttributes: nil)
        writer.add(picture)
        var sound: AVAssetWriterInput?
        if soundDelay != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ])
            writer.add(input)
            sound = input
        }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for place in 0 ..< frames {
            while !picture.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            let level = UInt8(40 + (place * 3) % 160)
            guard try adaptor.append(grey(level), withPresentationTime: CMTime(value: CMTimeValue(place), timescale: frameRate)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        picture.markAsFinished()
        if let sound, let soundDelay {
            for part in 0 ..< 5 {
                while !sound.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
                guard try sound.append(silence(at: soundDelay + 0.1 * Double(part))) else {
                    throw writer.error ?? CocoaError(.fileWriteUnknown)
                }
            }
            sound.markAsFinished()
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return url
    }

    @Test("Sound that starts late does not stretch the clip or slow its frame rate")
    func lateSound() async throws {
        let url = try await Self.clip(frames: 48, frameRate: 240, soundDelay: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        // The whole file is three and a half seconds long…
        let whole = try await CMTimeGetSeconds(AVURLAsset(url: url).load(.duration))
        #expect(whole > 3, "\(whole)")
        // …and the swing in it is a fifth of a second at 240 frames a second. (Counted over the
        // whole file it would be 48 frames in 3.5 s: 14 a second.)
        let metadata = try await MetadataExtractor().extractMetadata(from: url)
        #expect(abs(metadata.frameRate - 240) < 2, "\(metadata.frameRate) frames a second")
        #expect(abs(metadata.duration - 0.2) < 0.02, "\(metadata.duration) s")
    }

    /// Swings saved before 22 Nov 2026 hold the whole file's length and the frame rate worked out
    /// from it. The repair reads both again from the picture, and only for swings that need it.
    @Test("A swing stored with the whole file's length is read again from its picture; a right one is left alone")
    @MainActor
    func storedFiguresAreRepaired() async throws {
        let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let late = try await Self.clip(frames: 48, frameRate: 240, soundDelay: 3)
        let sound = try await Self.clip(frames: 60, frameRate: 120, soundDelay: 0)
        let lateInPlace = documents.appendingPathComponent("repair-late-\(UUID().uuidString).mov")
        let soundInPlace = documents.appendingPathComponent("repair-sound-\(UUID().uuidString).mov")
        try FileManager.default.moveItem(at: late, to: lateInPlace)
        try FileManager.default.moveItem(at: sound, to: soundInPlace)
        defer {
            try? FileManager.default.removeItem(at: lateInPlace)
            try? FileManager.default.removeItem(at: soundInPlace)
        }

        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        // As stored on 22 Nov: the whole file's 3.5 s, and 48 frames over it
        let wrong = RecordedSwing(videoURL: lateInPlace, frameRate: 13.7, duration: 3.5)
        // Right already, to the stored precision
        let right = RecordedSwing(videoURL: soundInPlace, frameRate: 119.9, duration: 0.5)
        // Its video is gone: nothing to read
        let gone = RecordedSwing(videoURL: documents.appendingPathComponent("repair-gone-\(UUID().uuidString).mov"), frameRate: 20, duration: 22.7)
        for swing in [wrong, right, gone] { context.insert(swing) }
        try context.save()

        let repaired = await StoredClipFiguresRepair.rereadFigures(modelContext: context)
        #expect(repaired == 1)
        #expect(abs(wrong.frameRate - 240) < 2, "\(wrong.frameRate) frames a second")
        #expect(abs(wrong.duration - 0.2) < 0.02, "\(wrong.duration) s")
        #expect(right.frameRate == 119.9 && right.duration == 0.5, "a swing whose length matches its picture is not touched")
        #expect(gone.frameRate == 20 && gone.duration == 22.7)

        // A second pass finds nothing left to do
        #expect(await StoredClipFiguresRepair.rereadFigures(modelContext: context) == 0)
    }

    /// The player's view model is kept and handed out again for the same swing. One made before
    /// the swing's analysis had ended must read it when it is handed out again.
    @Test("A swing analysed after its player was made shows its analysis when opened again")
    @MainActor
    func aKeptPlayerReadsAnAnalysisThatEndedSince() async throws {
        let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let made = try await Self.clip(frames: 60, frameRate: 120, soundDelay: nil)
        let clip = documents.appendingPathComponent("reopen-\(UUID().uuidString).mov")
        try FileManager.default.moveItem(at: made, to: clip)
        defer { try? FileManager.default.removeItem(at: clip) }

        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let swing = RecordedSwing(videoURL: clip, frameRate: 120, duration: 0.5)
        swing.isProcessing = true
        context.insert(swing)
        try context.save()

        // A replay makes the player the moment the swing is saved: nothing to read yet
        let player = ViewModelStore.shared.getOrCreateViewModel(for: swing)
        defer { ViewModelStore.shared.removeViewModel(for: swing.id) }
        func wait(until condition: () -> Bool) async {
            for _ in 0 ..< 200 where !condition() { try? await Task.sleep(for: .milliseconds(25)) }
        }
        await wait { player.hasReadAnalysis }
        #expect(player.hasReadAnalysis)
        #expect(player.clubSwing == nil)

        // The analysis ends while no screen is showing the swing
        var analysis = SwingAnalysisResult(frames: [:])
        analysis.clubSwing = SwingFinder.Swing(
            address: CGPoint(x: 0.8, y: 0.7), takeaway: .init(frameIndex: 10, time: 0.08), top: .init(frameIndex: 30, time: 0.25),
            impact: .init(frameIndex: 50, time: 0.42), peakImageSpeed: 5
        )
        swing.analysisCache = try JSONEncoder().encode(analysis)
        swing.isProcessing = false
        try context.save()
        #expect(player.clubSwing == nil, "nothing told the kept player")

        // Opened again: the same player is handed out, and it reads the analysis
        let again = ViewModelStore.shared.getOrCreateViewModel(for: swing)
        #expect(again === player)
        await wait { player.clubSwing != nil }
        #expect(player.clubSwing?.impact.frameIndex == 50)
    }

    /// The review draws what its model holds. A swing whose club was cut off by the picture has
    /// no path there, and the model says which side it left by. One whose head went to the edge
    /// and came back has its path, up to the edge and from it.
    @Test("A swing whose club was cut off by the picture opens with no path; one that went to the edge, with a gap")
    @MainActor
    func aClubThatLeftThePictureHasNoPathInTheReview() async throws {
        let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        func wait(until condition: () -> Bool) async {
            for _ in 0 ..< 200 where !condition() { try? await Task.sleep(for: .milliseconds(25)) }
        }
        // 240 frames at 120 a second; the detector's box round the club at the picture's top on
        // `cutOff`; the head's mark on the picture's right border on `atEdge`
        func opened(clubCutOffOn cutOff: Range<Int>, headAtEdgeOn atEdge: Range<Int> = 0 ..< 0) async throws -> (model: VideoPlayerViewModel, remove: () -> Void) {
            let made = try await Self.clip(frames: 60, frameRate: 120, soundDelay: nil)
            let clip = documents.appendingPathComponent("left-picture-\(UUID().uuidString).mov")
            try FileManager.default.moveItem(at: made, to: clip)
            var frames: [Int: FrameData] = [:]
            for index in 0 ..< 240 {
                let time = Double(index) / 120
                var frame = FrameData(
                    frameIndex: index, timestamp: time, presentationTime: CMTime(value: Int64(index), timescale: 120),
                    pixelBuffer: nil, frameRate: 120
                )
                let box = cutOff.contains(index) ? CGRect(x: 0.2, y: 0, width: 0.4, height: 0.5)
                    : atEdge.contains(index) ? CGRect(x: 0.7, y: 0.1, width: 0.3, height: 0.4)
                    : CGRect(x: 0.25, y: 0.1, width: 0.3, height: 0.4)
                let headBox = CGRect(x: atEdge.contains(index) ? 0.986 : 0.29 + 0.001 * Double(index), y: 0.19, width: 0.02, height: 0.02)
                frame.club = ClubDetection(frameIndex: index, timestamp: time, components: [
                    ClubComponent(type: .clubHead, boundingBox: headBox, mask: nil, confidence: 0.7),
                    ClubComponent(type: .whole, boundingBox: box, mask: nil, confidence: 0.7)
                ])
                frames[index] = frame
            }
            var analysis = SwingAnalysisResult(version: 2, frames: frames, completionFrame: 200, cameraView: .downTheLine)
            analysis.clubSwing = SwingFinder.Swing(
                address: CGPoint(x: 0.8, y: 0.75), takeaway: .init(frameIndex: 40, time: 40.0 / 120), top: .init(frameIndex: 150, time: 150.0 / 120),
                impact: .init(frameIndex: 200, time: 200.0 / 120), peakImageSpeed: 5, addressHands: CGPoint(x: 0.5, y: 0.5)
            )
            let swing = RecordedSwing(videoURL: clip, frameRate: 120, duration: 2)
            swing.analysisCache = try JSONEncoder().encode(analysis)
            context.insert(swing)
            try context.save()
            let model = ViewModelStore.shared.getOrCreateViewModel(for: swing)
            let id = swing.id
            return (model, {
                ViewModelStore.shared.removeViewModel(for: id)
                try? FileManager.default.removeItem(at: clip)
            })
        }

        let left = try await opened(clubCutOffOn: 100 ..< 110)
        defer { left.remove() }
        await wait { left.model.hasReadAnalysis }
        #expect(left.model.clubSwing != nil)
        #expect(left.model.clubLeaving == .cutOff([.top]))
        #expect(left.model.fullSmoothedTrail.isEmpty, "no path of a head that was not in the picture")

        let stayed = try await opened(clubCutOffOn: 0 ..< 0)
        defer { stayed.remove() }
        await wait { stayed.model.hasReadAnalysis }
        #expect(stayed.model.clubLeaving == nil)
        #expect(stayed.model.fullSmoothedTrail.count > 10)
        let stayedHasAGap = stayed.model.fullSmoothedTrail.contains(where: \.afterGap)
        #expect(!stayedHasAGap)

        let toTheEdge = try await opened(clubCutOffOn: 0 ..< 0, headAtEdgeOn: 100 ..< 110)
        defer { toTheEdge.remove() }
        await wait { toTheEdge.model.hasReadAnalysis }
        #expect(toTheEdge.model.clubLeaving == .toTheEdge([.right]))
        let path = toTheEdge.model.fullSmoothedTrail
        #expect(path.count > 10, "the path is drawn where the head was seen")
        let drawnOnTheBorder = path.contains { ClubInFrame.isOnBorder($0.point) }
        #expect(!drawnOnTheBorder, "not where its mark was on the picture's border")
        let startsAgainAt = path.filter(\.afterGap).map(\.frameIndex)
        #expect(startsAgainAt == [110], "and nothing joins the two sides of that")
    }

    /// Jumping to a mark asks the player for a time. Rounded to 1/600 s, a frame's own time can
    /// come out before it, and the frame before is shown.
    @Test("The time asked for when jumping to a frame is never before that frame")
    func jumpsLandInsideTheFrame() {
        // Every frame of a second at 240 a second, as the app's clips now keep them (to 1/240,000 s)
        for frame in 0 ..< 240 {
            let frameTime = CMTime(value: CMTimeValue(frame * 1_000), timescale: 240_000)
            let asked = CMTime.showingFrame(at: frameTime.seconds)
            #expect(CMTimeCompare(asked, frameTime) >= 0, "frame \(frame)")
            #expect(asked.seconds - frameTime.seconds < 0.001, "and well inside it: frame \(frame)")
        }
        // A camera's times are not exactly on the tick: a few millionths early or late. Rounded
        // to 1/600 s, as the jumps were, the time asked for falls before the frame for the ones
        // that came early.
        var earlyTheOldWay = 0
        for frame in 0 ..< 240 {
            let seconds = Double(frame) / 240 + (frame.isMultiple(of: 2) ? 0.000_003 : -0.000_003)
            #expect(CMTime.showingFrame(at: seconds).seconds >= seconds, "frame \(frame)")
            if CMTime(seconds: seconds, preferredTimescale: 600).seconds < seconds - 0.000_1 { earlyTheOldWay += 1 }
        }
        #expect(earlyTheOldWay > 60, "\(earlyTheOldWay) of 240 frames were asked for early the old way")
    }

    @Test("A clip with its sound in step, or with none, reads as it was filmed")
    func soundInStep() async throws {
        for delay in [0.0, nil] as [Double?] {
            let url = try await Self.clip(frames: 60, frameRate: 120, soundDelay: delay)
            defer { try? FileManager.default.removeItem(at: url) }
            let metadata = try await MetadataExtractor().extractMetadata(from: url)
            #expect(abs(metadata.frameRate - 120) < 1, "\(metadata.frameRate) frames a second")
            #expect(abs(metadata.duration - 0.5) < 0.02, "\(metadata.duration) s")
            #expect(!metadata.isVariableFrameRate)
        }
    }
}
