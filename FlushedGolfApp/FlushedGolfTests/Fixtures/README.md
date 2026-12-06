# Test fixtures

## SchemaV1.store

The app's SwiftData store as it was before the versioned schema (`Models/FlushedSchema.swift`, 18 Nov 2026). It's an unversioned store of six types: `RecordedSwing`, `ProSwing`, `ProGolfer`, `PracticeSession`, `RangeShot` and `FittingSession`. `SchemaMigrationTests` opens copies of it.

**How it was made:** on 18 Nov 2026, a one-off test used the app's own model classes as they were then. It ran `ModelContainer(for:)` with the six types, exactly as `FlushedGolfApp.swift` did, on the iOS 27 simulator. The test was deleted after use, because its classes no longer exist. The WAL was checkpointed, so the single `.store` file holds everything, and all blobs are inline (`_EXTERNAL_DATA` was empty).

**Contents:**
- **Swing `…000A`, `fixture_a.mov`:** every field set (240 fps, 10 s, 1920 × 1080, `hvc1`, starred, notes "first", a 2 KB analysis cache).
- **Swing `…000B`, `fixture_b.mov`:** the sample swing, face-on, 120 fps.
- **Swing `…000C`, `fixture_c.mov`:** the minimum.
- **One record of each removed type:** a pro golfer with one pro swing, a practice session with two range shots, and a fitting session.

**Don't regenerate it from today's code.** Its value is that it was written by the code before the change. When `RecordedSwing` changes in a later version, add a new fixture beside this one, written by the code before that change.

## SchemaV2.store

The store at version 2 (`FlushedSchemaV2`), written on 20 Nov 2026 by the app's own code in the hour before a swing gained `feelCall` (version 3). `SchemaMigrationTests` opens copies of it.

**How it was made:** a one-off test called `ModelContainer.flushedGolf(url:)`, as the app does, on the iOS 27 simulator, inserted three swings and saved. The test was removed after use. The WAL was checkpointed, so the single `.store` file holds everything, and all blobs are inline (`_EXTERNAL_DATA` was empty).

**Contents:**
- **Swing `…002A`, `v2_a.mov`:** every field set (240 fps, 10 s, 1920 × 1080, `hvc1`, starred, notes "kept", a 2 KB analysis cache, one byte in each of the older data fields).
- **Swing `…002B`, `v2_b.mov`:** face-on, 120 fps, `isSample` set.
- **Swing `…002C`, `v2_c.mov`:** the minimum.

**Don't regenerate it from today's code,** for the same reason as the first.


## SchemaV3.store

The store at version 3 (`FlushedSchemaV3`), written on 1 Dec 2026 by the app's own code before the training focus was added (version 4). `SchemaMigrationTests` opens copies of it.

**How it was made:** a one-off test called `ModelContainer.flushedGolf(url:)`, as the app does, on an iOS 27.0 simulator, inserted three swings and saved. The test was removed after use. The WAL was checkpointed, so the single `.store` file holds everything, and all blobs are inline.

**Contents:**
- **Swing `…003A`, `v3_a.mov`:** every field set (240 fps, 10 s, 1920 × 1080, `hvc1`, Driver, from behind, starred, notes "kept", a 2 KB analysis cache, called "good").
- **Swing `…003B`, `v3_b.mov`:** face-on, 120 fps, called "not".
- **Swing `…003C`, `v3_c.mov`:** the minimum.

**Don't regenerate it from today's code,** for the same reason as the first.

## SchemaV4.store

The store at version 4 (`FlushedSchemaV4`), written on 1 Dec 2026 by the app's own code before a swing kept why its analysis failed (version 5). `SchemaMigrationTests` opens copies of it.

**How it was made:** a one-off test called `ModelContainer.flushedGolf(url:)`, as the app does, on an iOS 27.0 simulator, inserted three swings and two training focuses and saved. The test was removed after use. Its own last step, folding the write-ahead log into the file, failed while the store was open, so that was done on the Mac with `sqlite3` on a copy; the file keeps the app's journal mode (WAL). All blobs are inline.

**Contents:**
- **Swing `…004A`, `v4_a.mov`:** every field set (240 fps, 10 s, 1920 × 1080, `hvc1`, Irons, from behind, starred, notes "kept", a 2 KB analysis cache, called "good").
- **Swing `…004B`, `v4_b.mov`:** face-on, 120 fps, called "not".
- **Swing `…004C`, `v4_c.mov`:** the minimum.
- **Focus "over the top":** ended, "replaced".
- **Focus "quick tempo":** active, baseline 4 of 10.

**Don't regenerate it from today's code,** for the same reason as the first.
