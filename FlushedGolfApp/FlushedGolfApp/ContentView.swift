import PhotosUI
import SwiftUI

// MARK: - AppTab

enum AppTab: Hashable {
    case swings
    /// Not places: choosing one opens Import's choices or the camera, and the tab stays as it was
    case importVideo
    case film
}

// MARK: - AppNavigation

/// App-wide navigation state, shared through the environment instead of NotificationCenter.
@MainActor
@Observable
final class AppNavigation {
    var selectedTab: AppTab = .swings

    /// The camera is open, over everything, with no tab bar. It was the first tab until 17 Nov
    /// 2026; the app now opens on the golfer's swings, with Film and Import at the bottom.
    var isFilming = false

    /// Import was chosen in the tab bar: ask Photos or Files
    var isChoosingImport = false

    /// The pickers, opened from that choice or from + on Swings (`HomeActions` shows them)
    var isPickingPhotos = false
    var isPickingFiles = false

    /// The tab bar's choice. Swings and Progress are places; Import and Film act.
    var tabChoice: AppTab {
        get { selectedTab }
        set {
            switch newValue {
            case .swings: selectedTab = newValue
            case .importVideo: isChoosingImport = true
            case .film: startFilming()
            }
        }
    }

    /// A swing the Swings tab should open, set by Practice ("View swing") or after an import.
    var swingToOpen: UUID?

    /// The set-up guide, shown before the camera the first time and from the camera's menu
    var isShowingSetupGuide = false

    /// Videos picked from Import in the bottom row (on either tab), for the Swings tab to import
    var videosToImport: [PhotosPickerItem] = []

    /// Movies opened in Flushed Golf from another app (Files › Share › Flushed Golf), for the
    /// Swings tab to import
    var filesToImport: [URL] = []

    /// Film: the set-up guide first if the golfer hasn't seen it, then the camera
    func startFilming() {
        // UI tests (`--uitesting`) skip the guide, as they skip first open
        if UserDefaults.standard.bool(forKey: SetupGuide.seenKey) || ProcessInfo.processInfo.arguments.contains("--uitesting") {
            isFilming = true
        } else {
            isShowingSetupGuide = true
        }
    }

    func openSwing(_ id: UUID) {
        swingToOpen = id
        showSwings()
    }

    /// Back to the swings, closing the camera if it is open
    func showSwings() {
        isFilming = false
        selectedTab = .swings
    }
}

// MARK: - ContentView

/// One place, Swings (home, where the app opens), with Film and Import beside it in the tab bar. The camera (`PracticeView`)
/// is a full-screen cover opened from Film in the bottom row. Settings is a sheet from each tab.
/// The tabs are iPhone's own tab bar. Film and Import are buttons in each tab's top bar
/// (`HomeActions`): a tab bar is for moving between sections, not for actions.
struct ContentView: View {
    /// Owned by the app, so first open can hand over the golfer's choice
    @Bindable var navigation: AppNavigation
    @Environment(\.modelContext) private var modelContext
    @Environment(\.services) private var services
    @Environment(\.scenePhase) private var scenePhase
    /// Still read by the swing player (`hideTabBar`); kept until the player stops using it.
    @State private var router = NavigationRouter()

    var body: some View {
        TabView(selection: $navigation.tabChoice) {
            Tab("Swings", systemImage: Design.Symbol.swings.systemName, value: AppTab.swings) {
                SwingsView()
            }
            // In the centre. It was red for a morning (19 and 20 Nov 2026); the owner put it back
            // to the bar's own colour
            Tab("Film", systemImage: Design.Symbol.film.systemName, value: AppTab.film) {
                EmptyView()
            }
            Tab("Import", systemImage: Design.Symbol.importVideo.systemName, value: AppTab.importVideo) {
                EmptyView()
            }
        }
        // One green (stage 8, 18 Nov 2026): the accent, also for system controls
        .tint(Design.Palette.accent)
        .modifier(HomeActions())
        .fullScreenCover(isPresented: $navigation.isFilming) {
            PracticeView()
                .environment(navigation)
                .environment(router)
        }
        .fullScreenCover(isPresented: $navigation.isShowingSetupGuide) {
            SetupGuideView(mode: .beforeFirstFilm) {
                UserDefaults.standard.set(true, forKey: SetupGuide.seenKey)
                navigation.isShowingSetupGuide = false
                // After the cover has gone; one full-screen cover can't present over another here
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    navigation.isFilming = true
                }
            } onCancel: {
                navigation.isShowingSetupGuide = false
            }
        }
        .environment(navigation)
        .environment(router)
        .task {
            await StoredAnalysisRepair.runIfNeeded(modelContext: modelContext)
            await StoredClipFiguresRepair.runIfNeeded(modelContext: modelContext)
            // Analyses stopped part way (the app closed, the phone restarted) are finished now
            await AnalysisResume.runAtLaunch(modelContext: modelContext, processor: services.videoProcessor)
        }
        // Analyses stopped while they waited for a session's end (the app went to the background)
        // run when the app is back in front, not only at the next launch
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await AnalysisPacing.shared.resumeAbandoned(modelContext: modelContext, processor: services.videoProcessor) }
        }
    }
}
