@preconcurrency import AVFoundation
import FlushedGolfCore
import MetricKit
import SwiftData
import SwiftUI

@main
@available(iOS 26.0, *)
struct FlushedGolfApp: App {
    @State private var localizationManager = LocalizationManager.shared
    @AppStorage(UserPreferences.Keys.onboardingComplete) private var onboardingComplete = false
    @State private var navigation = AppNavigation()
    /// Development only (`--first-open`): shows first open whether or not it has been seen, so
    /// it can be looked at and tested without clearing the app's settings
    @State private var forcesFirstOpen = ProcessInfo.processInfo.arguments.contains("--first-open")

    private var showsFirstOpen: Bool {
        forcesFirstOpen || (!onboardingComplete && !ProcessInfo.processInfo.arguments.contains("--uitesting"))
    }

    /// Service container for dependency injection
    private let serviceContainer = LiveServiceContainer.shared

    /// Scene phase for lifecycle management
    @Environment(\.scenePhase) private var scenePhase

    /// The swings store, at its current version (`FlushedSchema.swift`). A store from before
    /// 18 Nov 2026 is moved to it on first launch. If it can't be opened the app stops here and
    /// the store is left as it is on disk, rather than starting empty over the golfer's swings.
    private let modelContainer: ModelContainer = {
        do {
            return try ModelContainer.flushedGolf()
        } catch {
            AppLog.storage.fault("The swings store could not be opened: \(String(describing: error), privacy: .public)")
            fatalError("The swings store could not be opened: \(error)")
        }
    }()

    init() {
        // Start file-based debug logging (captures print() to file for external tools)
        #if DEBUG
            DebugFileLog.shared.captureStdout()
        #endif

        // CRITICAL: Enable iOS 26 Observable support for AVPlayer
        // Must be set BEFORE creating any AVPlayer instances
        // This is a global setting that cannot be changed after player initialization
        if #available(iOS 26.0, *) {
            AVPlayer.isObservationEnabled = true
        }

        // Start MetricKit for crash/hang diagnostics
        Task { @MainActor in
            MetricsService.shared.start()
        }

        // Start thermal adaptation monitoring
        Task {
            await ThermalAdaptationService.shared.startMonitoring()
        }

        // Clean up old export files from previous sessions
        Task { @MainActor in
            SwingExportService().cleanupOldExports()
        }

        // Recordings judged "not a swing" are kept for a day: what is older goes
        Task.detached(priority: .utility) {
            let cleared = NotKeptRecordings.removeOld()
            if cleared.removed > 0 {
                FilmLog.note("not kept: \(cleared.removed) older than a day removed, \(cleared.staying) still kept")
            }
        }

        // Swing videos: encrypted, and available while the phone is locked once it has been
        // unlocked since it was switched on (`SwingFileProtection` says why)
        if let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            SwingFileProtection.apply(to: documentsURL)
        }
    }

    var body: some Scene {
        WindowGroup {
            // Home is there from the first frame, under first open's two screens, and is ready
            // the moment they go (redesign R5, 19 Nov 2026). UI tests launch with --uitesting and
            // skip first open.
            ZStack {
                ContentView(navigation: navigation)
                    .environment(\.services, serviceContainer)
                    .environment(localizationManager)
                    .accessibilityHidden(showsFirstOpen)
                if showsFirstOpen {
                    WelcomeView {
                        withAnimation(.easeOut(duration: 0.3)) {
                            onboardingComplete = true
                            forcesFirstOpen = false
                        }
                    }
                    // On iOS 26 hiding home from VoiceOver leaves its tab bar within reach (28 Dec 2026)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .transition(.opacity)
                    .zIndex(1)
                }
            }
            // A movie opened in Flushed Golf from another app (Files › Share › Flushed Golf, or
            // "Open in"): imported on Swings like one picked there (CFBundleDocumentTypes)
            .onOpenURL { url in
                guard url.isFileURL else { return }
                navigation.showSwings()
                navigation.filesToImport.append(url)
            }
            // Dark throughout since the Nov 2026 pro redesign: the review workspace is graphite, and
            // a light app around it read as two different apps (Docs/UX_REDESIGN_2026-11.md)
            .preferredColorScheme(.dark)
        }
        .modelContainer(modelContainer)
        .onChange(of: scenePhase) { oldPhase, newPhase in
            handleScenePhaseChange(from: oldPhase, to: newPhase)
        }
    }

    // MARK: - Lifecycle Management

    private func handleScenePhaseChange(from oldPhase: ScenePhase, to newPhase: ScenePhase) {
        Task { @MainActor in
            switch newPhase {
            case .active:
                // App became active - resume services
                await serviceContainer.managerRegistry.resumeAll()
                serviceContainer.timingService.resumeAll()

            case .inactive:
                // App becoming inactive - prepare for background
                break

            case .background:
                // App entered background - pause services
                await serviceContainer.managerRegistry.pauseAll()
                serviceContainer.timingService.pauseAll()

            @unknown default:
                break
            }
        }
    }
}
