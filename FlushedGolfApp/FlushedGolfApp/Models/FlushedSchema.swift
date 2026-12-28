// MARK: - FlushedSchema.swift

// FlushedGolf - The versions of the stored data, and how a store moves from one to the next
//
// Stage 8 of Docs/LONG_TERM_PLAN_2026-11-18.md (18 Nov 2026). Until then the app opened its store
// with `.modelContainer(for:)` and six record types, five of them for features that are gone:
// fittings, range shots and their practice sessions, pro swings and pro golfers. Version 1 is that
// store exactly as it was, frozen below; version 2 keeps only the swings. Opening a version 1 store
// deletes the other five types' records (the owner agreed on 18 Nov 2026: "delete old data") and
// keeps every swing as it was. `SchemaMigrationTests` opens a store written by the app as it was
// before this change (`Fixtures/SchemaV1/default.store`).
//
// Version 3 (20 Nov 2026) adds one optional field to a swing, `feelCall`. Versions 1 and 2 share
// the swing as it was until then, frozen in `FlushedSchemaV2.RecordedSwing`. `SchemaMigrationTests`
// opens a store written by the app the hour before the field was added (`Fixtures/SchemaV2.store`).
//
// Version 4 (1 Dec 2026) adds a second type, `TrainingFocus` (Docs/COACH_LOOP_PLAN_2026-12-01.md),
// and leaves the swing as it is, so versions 3 and 4 share the live swing class. A lightweight
// stage adds the new table. `SchemaMigrationTests` opens a store written by the app before the
// change (`Fixtures/SchemaV3.store`).
//
// Version 5 (1 Dec 2026) adds one optional field to a swing, `analysisFailure` (audit A8: a failed
// analysis was forgotten at every launch and tried again). The swing of versions 3 and 4 is frozen
// in `FlushedSchemaV4.RecordedSwing`. `SchemaMigrationTests` opens a store written by the app
// before the change (`Fixtures/SchemaV4.store`).
//
// To change `RecordedSwing` again: copy its stored properties into a nested class of the version
// being left, as version 2 does, add a stage, and add a fixture and a test.

import Foundation
import SwiftData

// MARK: - Opening the store

extension ModelContainer {
    /// The app group whose folder holds the store (`FlushedGolf.entitlements`).
    ///
    /// SwiftData puts the store in an app group's folder whenever the app has one, so until
    /// 19 Nov 2026 the place depended on how a build was signed. The owner's phone builds were
    /// signed by hand with the profile's entitlements, which include this group, so the phone's
    /// store is in the group's folder. A build Xcode signed had no group and looked in the app's own
    /// folder: on the phone it found an old store there and stopped at launch. The group is now
    /// declared and named here, so every build opens the same store.
    static let appGroup = "group.com.flushedgolf.app"

    /// The app's store, at its current version. A store of an earlier version is moved to it.
    /// `url` nil is default.store in the app group's folder.
    static func flushedGolf(url: URL? = nil, inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: FlushedSchemaV5.self)
        let configuration = if let url {
            ModelConfiguration(schema: schema, url: url)
        } else {
            storeConfiguration(schema: schema, inMemory: inMemory)
        }
        return try ModelContainer(for: schema, migrationPlan: FlushedMigrationPlan.self, configurations: configuration)
    }

    /// The app's own store: in the app group's folder, and never synced (the owner's rule: no iCloud)
    static func storeConfiguration(schema: Schema, inMemory: Bool = false) -> ModelConfiguration {
        ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            groupContainer: inMemory ? .none : .identifier(appGroup),
            cloudKitDatabase: .none
        )
    }
}

// MARK: - LibraryInDeviceBackup

/// The library and the iPhone's own backup (iCloud Backup, or a backup to a computer): the store
/// and the swings' videos are in it unless a file or its folder is marked as left out. Settings
/// tells the golfer so, and `LibraryInDeviceBackupTests` keeps it true (audit A9; 8 Dec 2026).
enum LibraryInDeviceBackup {
    /// Under Settings › Swings
    static let note = "Your swings are part of this iPhone's own backup when iCloud Backup, or a backup to a computer, is switched on. Deleting the app removes them from this iPhone."

    /// Where the library is: the store's folder in the app group, the store, and the videos' folder
    static func places(fileManager: FileManager = .default) -> [URL] {
        var places = fileManager.urls(for: .documentDirectory, in: .userDomainMask)
        if let group = fileManager.containerURL(forSecurityApplicationGroupIdentifier: ModelContainer.appGroup) {
            let support = group.appendingPathComponent("Library/Application Support", isDirectory: true)
            places += [support, support.appendingPathComponent("default.store")]
        }
        return places
    }

    /// Those of `urls` that exist and are marked as left out of the iPhone's backup
    static func leftOut(of urls: [URL]) -> [URL] {
        urls.filter { (try? $0.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) == true }
    }
}

// MARK: - FlushedMigrationPlan

nonisolated enum FlushedMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [FlushedSchemaV1.self, FlushedSchemaV2.self, FlushedSchemaV3.self, FlushedSchemaV4.self, FlushedSchemaV5.self]
    }

    /// Version 2 only removes types, which a lightweight stage does: their tables go, the swings'
    /// table is left as it is. Version 3 adds one optional field to a swing, which a lightweight
    /// stage does too: every swing already saved has it empty. Version 4 adds a type, which a
    /// lightweight stage does: a new, empty table. Version 5 adds one optional field to a swing,
    /// which a lightweight stage does: every swing already saved has it empty.
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: FlushedSchemaV1.self, toVersion: FlushedSchemaV2.self),
            .lightweight(fromVersion: FlushedSchemaV2.self, toVersion: FlushedSchemaV3.self),
            .lightweight(fromVersion: FlushedSchemaV3.self, toVersion: FlushedSchemaV4.self),
            .lightweight(fromVersion: FlushedSchemaV4.self, toVersion: FlushedSchemaV5.self),
        ]
    }
}

// MARK: - Version 5 (since 1 Dec 2026)

/// The swing with `analysisFailure`, and the training focus: the live types
nonisolated enum FlushedSchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }
    static var models: [any PersistentModel.Type] { [RecordedSwing.self, TrainingFocus.self] }
}

// MARK: - Version 4 (1 Dec 2026)

/// The swing as in version 3, and the training focus (the live type still)
nonisolated enum FlushedSchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }
    static var models: [any PersistentModel.Type] { [RecordedSwing.self, TrainingFocus.self] }

    /// A swing's stored fields from 20 Nov to 1 Dec 2026 (versions 3 and 4), kept only so a store
    /// of either can be recognised and moved on. Don't change it.
    @Model
    final class RecordedSwing {
        var id: UUID
        var videoFileName: String = ""
        @Attribute(.externalStorage)
        var thumbnail: Data?
        var frameRate: Double
        var duration: TimeInterval
        var resolutionWidth: Double
        var resolutionHeight: Double
        var fileSize: Int64
        var codec: String
        @Attribute(.externalStorage)
        var poses: Data?
        @Attribute(.externalStorage)
        var clubs: Data?
        @Attribute(.externalStorage)
        var phases: Data?
        @Attribute(.externalStorage)
        var balls: Data?
        @Attribute(.externalStorage)
        var poses3D: Data?
        @Attribute(.externalStorage)
        var metrics: Data?
        @Attribute(.externalStorage)
        var analysisCache: Data?
        @Attribute(.externalStorage)
        var pipelineMetricsData: Data?
        var audioImpactTimeValue: Int64?
        var audioImpactTimeTimescale: Int32?
        var audioImpactConfidence: Float?
        @Attribute(.externalStorage)
        var fusedImpactData: Data?
        var recordedAt: Date
        var club: String?
        var location: String?
        var notes: String?
        var cameraAngle: String?
        var isFavorite: Bool = false
        var annotationsData: Data?
        var previewData: Data?
        var isSample: Bool = false
        var feelCall: String?

        init(id: UUID, frameRate: Double, duration: TimeInterval, recordedAt: Date) {
            self.id = id
            self.frameRate = frameRate
            self.duration = duration
            self.recordedAt = recordedAt
            self.resolutionWidth = 0
            self.resolutionHeight = 0
            self.fileSize = 0
            self.codec = ""
        }
    }
}

// MARK: - Version 3 (20 Nov to 1 Dec 2026)

/// The swing with `feelCall` (frozen in version 4); no training focus
nonisolated enum FlushedSchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }
    static var models: [any PersistentModel.Type] { [FlushedSchemaV4.RecordedSwing.self] }
}

// MARK: - Version 2 (18 to 20 Nov 2026)

nonisolated enum FlushedSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] { [RecordedSwing.self] }

    /// A swing's stored fields as they were until 20 Nov 2026, kept only so a store of version 1
    /// or 2 can be recognised and moved on. Don't change it.
    @Model
    final class RecordedSwing {
        var id: UUID
        var videoFileName: String = ""
        @Attribute(.externalStorage)
        var thumbnail: Data?
        var frameRate: Double
        var duration: TimeInterval
        var resolutionWidth: Double
        var resolutionHeight: Double
        var fileSize: Int64
        var codec: String
        @Attribute(.externalStorage)
        var poses: Data?
        @Attribute(.externalStorage)
        var clubs: Data?
        @Attribute(.externalStorage)
        var phases: Data?
        @Attribute(.externalStorage)
        var balls: Data?
        @Attribute(.externalStorage)
        var poses3D: Data?
        @Attribute(.externalStorage)
        var metrics: Data?
        @Attribute(.externalStorage)
        var analysisCache: Data?
        @Attribute(.externalStorage)
        var pipelineMetricsData: Data?
        var audioImpactTimeValue: Int64?
        var audioImpactTimeTimescale: Int32?
        var audioImpactConfidence: Float?
        @Attribute(.externalStorage)
        var fusedImpactData: Data?
        var recordedAt: Date
        var club: String?
        var location: String?
        var notes: String?
        var cameraAngle: String?
        var isFavorite: Bool = false
        var annotationsData: Data?
        var previewData: Data?
        var isSample: Bool = false

        init(id: UUID, frameRate: Double, duration: TimeInterval, recordedAt: Date) {
            self.id = id
            self.frameRate = frameRate
            self.duration = duration
            self.recordedAt = recordedAt
            self.resolutionWidth = 0
            self.resolutionHeight = 0
            self.fileSize = 0
            self.codec = ""
        }
    }
}

// MARK: - Version 1 (until 18 Nov 2026)

/// The store as the app wrote it until 18 Nov 2026. `RecordedSwing` is version 2's frozen copy
/// (a swing did not change between the two); the other five are their stored properties as they
/// were, kept only so a version 1 store can be recognised and moved on. Don't change them.
nonisolated enum FlushedSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [FlushedSchemaV2.RecordedSwing.self, ProSwing.self, ProGolfer.self, PracticeSession.self, RangeShot.self, FittingSession.self]
    }

    @Model
    final class ProGolfer {
        var id: UUID
        var name: String
        var bio: String?
        @Attribute(.externalStorage)
        var imageData: Data?
        @Relationship(deleteRule: .cascade, inverse: \ProSwing.golfer)
        var swings: [ProSwing] = []
        var createdAt: Date

        init(id: UUID, name: String, createdAt: Date) {
            self.id = id
            self.name = name
            self.createdAt = createdAt
        }
    }

    @Model
    final class ProSwing {
        var id: UUID
        var bundleId: String?
        var golfer: ProGolfer?
        var playerName: String
        var clubType: String
        var viewAngle: ViewAngle
        var frameCount: Int
        var fps: Double
        var durationSeconds: Double
        var phaseFrames: PhaseFrames?
        @Attribute(.externalStorage)
        var skeletonData: Data?
        @Attribute(.externalStorage)
        var thumbnailData: Data?
        var sourceVideo: String?
        var createdAt: Date

        enum ViewAngle: String, Codable {
            case faceOn = "face_on"
            case downTheLine = "dtl"
            case behind
        }

        init(id: UUID, playerName: String, clubType: String, viewAngle: ViewAngle, frameCount: Int, fps: Double,
             durationSeconds: Double, createdAt: Date) {
            self.id = id
            self.playerName = playerName
            self.clubType = clubType
            self.viewAngle = viewAngle
            self.frameCount = frameCount
            self.fps = fps
            self.durationSeconds = durationSeconds
            self.createdAt = createdAt
        }
    }

    struct PhaseFrames: Codable {
        var address: Int
        var takeaway: Int
        var midBackswing: Int
        var top: Int
        var transition: Int
        var midDownswing: Int
        var impact: Int
        var followThrough: Int
        var finish: Int
    }

    @Model
    final class PracticeSession {
        var startTime: Date
        var endTime: Date?
        var locationName: String?
        var latitude: Double?
        var longitude: Double?
        @Relationship(deleteRule: .cascade, inverse: \RangeShot.session)
        var shots: [RangeShot] = []

        init(startTime: Date) {
            self.startTime = startTime
        }
    }

    @Model
    final class RangeShot {
        var timestamp: Date
        var distanceMeters: Double
        var clubTypeRaw: String
        var pinId: String
        var pinLabel: String
        var session: PracticeSession?

        init(timestamp: Date, distanceMeters: Double, clubTypeRaw: String, pinId: String, pinLabel: String) {
            self.timestamp = timestamp
            self.distanceMeters = distanceMeters
            self.clubTypeRaw = clubTypeRaw
            self.pinId = pinId
            self.pinLabel = pinLabel
        }
    }

    @Model
    final class FittingSession {
        var id: UUID
        var createdAt: Date
        var completedAt: Date?
        var updatedAt: Date
        var currentPhase: Int
        var isComplete: Bool
        var profileData: Data?
        var measurementsData: Data?
        var swingProfileData: Data?
        var goalsData: Data?
        var recommendationData: Data?
        var skillLevelRaw: String?
        var playingStyleRaw: String?
        var fitScore: Int?
        var clubHeadSpeed: Float?
        var height: Float?

        init(id: UUID, createdAt: Date) {
            self.id = id
            self.createdAt = createdAt
            self.updatedAt = createdAt
            self.currentPhase = 1
            self.isComplete = false
        }
    }
}
