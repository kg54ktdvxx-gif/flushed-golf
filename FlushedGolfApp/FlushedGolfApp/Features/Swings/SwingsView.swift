// MARK: - SwingsView.swift

// FlushedGolf - Swings: home
//
// Every recorded or imported swing, newest first, as practice sessions: a card per session (the
// day, the time, "6 swings · Irons · Tempo 3.4:1") holding three swing tiles across, each with its
// club path drawn. Touch and hold a tile to star it, change its club or view, or delete it.
//
// Rebuilt on the design system in R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn in R3 ("Home
// and import"): one bottom row (Shared/Navigation/HomeBar.swift) in place of the tab bar with a
// row of buttons above it, Tempo Trainer as a row here in place of the Tools menu, and every state
// designed: no swings, sessions, selecting, a chip or search with nothing to show, importing, an
// import that failed, an import with a note.
//
// Its parts: SwingSessions.swift (grouping and wording), SwingTiles.swift (cards and tiles),
// ImportViews.swift (the import cards and the club question), SwingImporter.swift (importing).

import FlushedGolfCore
import PhotosUI
import SwiftData
import SwiftUI

// MARK: - SwingsView

struct SwingsView: View {
    @Query(sort: \RecordedSwing.recordedAt, order: .reverse)
    private var swings: [RecordedSwing]

    @Environment(\.modelContext) private var modelContext
    @Environment(\.services) private var services
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppNavigation.self) private var navigation
    @Environment(NavigationRouter.self) private var router

    @State private var path: [RecordedSwing] = []
    @State private var searchText = ""
    @State private var filter: SwingFilter = .all
    @State private var swingToDelete: RecordedSwing?
    @State private var importer = SwingImporter()
    @State private var previews = SwingPreviewStore()
    @State private var showSettings = false
    @State private var showReport = false
    /// One swing to a row with what it showed, or three tiles across (the owner chose rows, 20 Nov 2026)
    @AppStorage("library.showsRows") private var showsRows = true
    /// The golfer put the waiting screen away for the clips being imported now
    @State private var hidWaiting = false
    /// Select mode: tiles are picked instead of opened, and the bottom row gives way to what can
    /// be done with them
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var confirmDeleteSelection = false
    @State private var comparePair: ComparePair?
    #if DEBUG
        @State private var showTVPreview = false
    #endif

    @Namespace private var transitionNamespace

    var body: some View {
        NavigationStack(path: $path) {
            list
                .background(Design.Palette.ground)
                // While selecting, the actions on the picked swings stand where the tab bar was
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    if isSelecting { selectionBar }
                }
                .overlay {
                    if swings.isEmpty, importer.jobs.isEmpty { emptyLibrary }
                }
                .navigationTitle(isSelecting ? selectionTitle : "Swings")
                .navigationBarTitleDisplayMode(.large)
                // No tab bar while selecting (its actions stand there) or with a swing open (a swing
                // takes the whole screen). Hidden from here, not by the swing's screen: hidden from
                // there, the screen was still laid out as if the bar stood (19 Nov 2026).
                .toolbar(isSelecting || !path.isEmpty ? .hidden : .visible, for: .tabBar)
                .toolbar { toolbar }
                .sheet(isPresented: $showSettings) { SettingsSheet() }
                .fullScreenCover(isPresented: $showReport) {
                    ProgressTabView()
                        .environment(navigation)
                        .environment(router)
                }
                // The whole screen while a clip is analysed, with something to read (20 Nov 2026).
                // It goes by itself when the clips are done, or when the golfer puts it away.
                .fullScreenCover(isPresented: Binding(
                    get: { !hidWaiting && importer.jobs.contains(where: \.isActive) },
                    set: { if !$0 { hidWaiting = true } }
                )) {
                    ImportWaitingView(importer: importer) { hidWaiting = true }
                }
                .onChange(of: importer.jobs.contains(where: \.isActive)) { _, isImporting in
                    if !isImporting { hidWaiting = false }
                }
                .fullScreenCover(item: $comparePair) { pair in
                    CompareView(primary: pair.primary, secondary: pair.secondary)
                }
                .navigationDestination(for: RecordedSwing.self) { swing in
                    SwingReviewDestination(swing: swing, order: reviewOrder, namespace: transitionNamespace)
                        .id(swing.id)
                        .environment(router)
                }
                .modifier(arrivals)
                .modifier(deleteQuestions)
                .sheet(isPresented: $importer.isAskingClub, onDismiss: {
                    // Swiped away: the batch is dropped, as with the close button
                    if !importer.pendingBatch.isEmpty { importer.cancelPending() }
                }) {
                    ImportClubSheet(importer: importer)
                        .presentationDetents([.height(330), .large])
                }
            #if DEBUG
                .task { launchForDevelopment() }
                .fullScreenCover(isPresented: $showTVPreview) { TVPreviewDebugView() }
            #endif
        }
    }

    // MARK: - Search, layout and Select

    /// The search field with the layout switch and Select beside it. At the accessibility text
    /// sizes they go under it: side by side, "Select" broke across two lines and the field
    /// shrank to a few letters (found 21 Nov 2026).
    @ViewBuilder
    private var searchRow: some View {
        let field = DesignSearchField(text: $searchText, prompt: "Club, date or note")
            .accessibilityIdentifier("library.search")
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                field
                if !isSelecting {
                    HStack(spacing: Design.Space.tight) { searchRowButtons }
                }
            }
        } else {
            HStack(spacing: Design.Space.tight) {
                field
                if !isSelecting { searchRowButtons }
            }
        }
    }

    @ViewBuilder
    private var searchRowButtons: some View {
        Button {
            showsRows.toggle()
        } label: {
            Image(symbol: showsRows ? .grid : .rows)
                .frame(minWidth: 20)
        }
        .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
        .accessibilityLabel(showsRows ? "Show as a grid" : "Show as rows")
        .accessibilityIdentifier("library.layout")
        Button {
            isSelecting = true
            selection = []
        } label: {
            Text("Select")
                .lineLimit(1)
                .fixedSize()
        }
        .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
        .accessibilityIdentifier("library.select")
    }

    // MARK: - The list

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ImportCards(importer: importer)
                    .padding(.horizontal, Design.Space.margin)
                if !swings.isEmpty {
                    // These stay while selecting, so the tiles don't move under the finger
                    searchRow
                        .padding(.horizontal, Design.Space.margin)
                    filterBar
                    if isShowingEverything {
                        FocusRow(refresh: focusRefresh)
                            .padding(.horizontal, Design.Space.margin)
                        reportRow
                    }
                    ForEach(sessions) { session in
                        SessionCard(
                            session: session, starredOnly: filter == .starred, asRows: showsRows,
                            selectAll: isSelecting ? selectAll(of: session.tiles.map(\.swing.id)) : nil
                        ) { tile in
                            tileView(tile)
                        }
                        .padding(.horizontal, Design.Space.margin)
                    }
                    if sessions.isEmpty { nothingMatches }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    /// No chip and no search: everything the golfer has is on the screen
    private var isShowingEverything: Bool {
        filter == .all && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ToolbarContentBuilder
    /// Settings at the top right (Done takes its place while selecting), and + to import at the left
    /// (Select All while selecting)
    private var toolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                let everything = selectAll(of: sessions.flatMap { $0.tiles.map(\.swing.id) })
                Button(everything.allPicked ? "Deselect All" : "Select All", action: everything.toggle)
                    .tint(Design.Palette.text)
                    .accessibilityIdentifier("library.selectAll")
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    navigation.isChoosingImport = true
                } label: {
                    Label("Import a video", symbol: .add)
                }
                .tint(Design.Palette.text)
                .accessibilityIdentifier("library.add")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if isSelecting {
                Button("Done") {
                    isSelecting = false
                    selection = []
                }
                .tint(Design.Palette.text)
                .accessibilityIdentifier("library.select")
            } else {
                Button {
                    showSettings = true
                } label: {
                    Label("Settings", symbol: .settings)
                }
                .tint(Design.Palette.text)
            }
        }
    }

    // MARK: - Tiles

    /// A tile: opens the swing, or in Select mode picks it
    @ViewBuilder
    private func tileView(_ tile: SwingSession.Tile) -> some View {
        if isSelecting {
            let isPicked = selection.contains(tile.swing.id)
            Button {
                if isPicked {
                    selection.remove(tile.swing.id)
                } else {
                    selection.insert(tile.swing.id)
                }
            } label: {
                SwingTile(swing: tile.swing, number: tile.number, previews: previews, isPicked: isPicked, asRow: showsRows)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
        } else {
            NavigationLink(value: tile.swing) {
                SwingTile(swing: tile.swing, number: tile.number, previews: previews, asRow: showsRows)
            }
            .buttonStyle(.plain)
            .matchedTransitionSource(id: tile.swing.id, in: transitionNamespace)
            .contextMenu { tileMenu(tile.swing) }
        }
    }

    @ViewBuilder
    private func tileMenu(_ swing: RecordedSwing) -> some View {
        Button {
            swing.isFavorite.toggle()
        } label: {
            Label(swing.isFavorite ? "Unstar" : "Star", symbol: swing.isFavorite ? .starOff : .star)
        }
        Menu {
            Picker("Club", selection: Binding(
                get: { swing.clubCategory },
                set: { picked in
                    guard let picked else { return }
                    swing.clubCategory = picked
                    try? modelContext.save()
                }
            )) {
                ForEach(SimplifiedClubCategory.allCases, id: \.self) { category in
                    Text(category.displayName).tag(Optional(category))
                }
            }
        } label: {
            Label("Club", symbol: .golfer)
        }
        Menu {
            Picker("View", selection: Binding(
                get: { DetectedCameraView(rawValue: swing.cameraAngle ?? "") ?? .unknown },
                set: { changeView(of: swing, to: $0) }
            )) {
                Text("From behind").tag(DetectedCameraView.downTheLine)
                Text("Face on").tag(DetectedCameraView.faceOn)
            }
        } label: {
            Label("View", symbol: .framing)
        }
        .disabled(swing.isProcessing)
        Button(role: .destructive) {
            swingToDelete = swing
        } label: {
            Label("Delete", symbol: .delete)
        }
    }

    // MARK: - Above the sessions

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Design.Space.tight) {
                ForEach(SwingFilter.allCases) { option in
                    DesignChip(title: option.title, isSelected: filter == option) {
                        filter = option
                    }
                    .accessibilityIdentifier("library.filter.\(option.rawValue)")
                }
            }
            .padding(.horizontal, Design.Space.margin)
        }
    }

    /// Changes when a swing is added, removed or finishes its analysis, so the focus row's
    /// figures are worked out again
    private var focusRefresh: Int {
        swings.count &* 31 &+ swings.filter(\.isProcessing).count &* 7 &+ swings.filter { $0.previewData != nil }.count
    }

    /// The golfer's week and tempo, one tap from home. It was the Progress tab until 20 Nov 2026.
    private var reportRow: some View {
        Button {
            showReport = true
        } label: {
            DesignGroup(raised: false) {
                DesignRow(title: "Report Card", subtitle: "Your week and your tempo", symbol: .progress) {
                    DesignRowValue()
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Design.Space.margin)
        .accessibilityIdentifier("library.report")
    }

    // MARK: - Sessions

    private var visibleSwings: [RecordedSwing] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return swings.filter { swing in
            guard filter.matches(swing) else { return false }
            guard !query.isEmpty else { return true }
            let haystack = [
                swing.club ?? "",
                swing.notes ?? "",
                SwingText.viewName(swing.cameraAngle) ?? "",
                swing.recordedAt.formatted(date: .complete, time: .omitted),
            ].joined(separator: " ")
            return haystack.localizedCaseInsensitiveContains(query)
        }
    }

    /// Sessions, newest first. Swing numbers count up within a day in recording order, so "Swing 1" is
    /// the first swing of the day even after filtering.
    private var sessions: [SwingSession] {
        SwingSession.sessions(visible: visibleSwings, all: swings)
    }

    /// The swings as this list shows them, top to bottom, for swiping between them in the review
    private var reviewOrder: [UUID] {
        SwingSession.reviewOrder(of: sessions)
    }

    // MARK: - Nothing to show

    /// No swings at all: what to do, and what this screen is for. Film and Import are in the
    /// bottom row, once. Until 19 Nov 2026 it also offered a sample swing, a real video shipped in
    /// the app; the owner had it taken out.
    private var emptyLibrary: some View {
        DesignEmptyState(
            symbol: .film,
            title: "No Swings Yet",
            message: "Film your first swing, or bring in a video you already have. Every swing you film is saved here on its own, with its club path drawn."
        )
        .padding(.horizontal, Design.Space.margin)
        .accessibilityIdentifier("library.empty")
    }

    /// A chip or a search that no swing matches
    private var nothingMatches: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return DesignEmptyState(
            symbol: query.isEmpty && filter == .starred ? .starOff : .search,
            title: "No Swings Found",
            message: !query.isEmpty ? "Nothing matches “\(query)”."
                : filter == .starred ? "Touch and hold a swing to star it."
                : "None of your swings used this club."
        )
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
        .padding(.horizontal, Design.Space.margin)
    }

    // MARK: - Select

    private var selectionTitle: String {
        selection.isEmpty ? "Select Swings" : "\(selection.count) Selected"
    }

    /// Picks all of `ids`, or unpicks them when every one is picked already (users' request,
    /// 5 Dec 2026: deleting a group of swings should be easier). Only the swings shown: with a
    /// chip or a search on, the rest stay as they were.
    private func selectAll(of ids: [UUID]) -> (allPicked: Bool, toggle: () -> Void) {
        let allPicked = !ids.isEmpty && ids.allSatisfy(selection.contains)
        return (allPicked, {
            if allPicked {
                selection.subtract(ids)
            } else {
                selection.formUnion(ids)
            }
            UISelectionFeedbackGenerator().selectionChanged()
        })
    }

    private var picked: [RecordedSwing] {
        swings.filter { selection.contains($0.id) }
    }

    /// Compare (two swings), Star and Delete. Compare from here since stage 5 (18 Nov 2026).
    private var selectionBar: some View {
        let allStarred = !picked.isEmpty && picked.allSatisfy(\.isFavorite)
        return DesignActionBar(actions: [
            DesignBarAction(
                id: "library.compareSelected", title: "Compare", symbol: .compare,
                isEnabled: selection.count == 2,
                hint: selection.count == 2 ? "Shows the two swings side by side" : "Select two swings to compare",
                action: compareSelection
            ),
            DesignBarAction(
                id: "library.starSelected", title: allStarred ? "Unstar" : "Star", symbol: allStarred ? .starOff : .star,
                isEnabled: !selection.isEmpty
            ) { starSelection(!allStarred) },
            DesignBarAction(
                id: "library.deleteSelected", title: "Delete", symbol: .delete, tint: Design.Palette.danger,
                isEnabled: !selection.isEmpty
            ) { confirmDeleteSelection = true },
        ])
    }

    /// The newer of the two is "this swing" (yellow), the older the other (blue)
    private func compareSelection() {
        let pair = picked
        guard pair.count == 2 else { return }
        comparePair = ComparePair(primary: pair[0], secondary: pair[1])
        selection = []
        isSelecting = false
    }

    /// Stars every selected swing, or takes the star off when all of them have one. The selection
    /// stays, so the golfer sees what changed.
    private func starSelection(_ starred: Bool) {
        for swing in picked {
            swing.isFavorite = starred
        }
        try? modelContext.save()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func deleteSelection() {
        // One tap, one answer: not a buzz for every swing
        let results = picked.map { delete($0, feedback: false) }
        if !results.isEmpty {
            UINotificationFeedbackGenerator().notificationOccurred(results.allSatisfy { $0 } ? .success : .error)
        }
        selection = []
        isSelecting = false
    }

    // MARK: - Actions

    @discardableResult
    private func delete(_ swing: RecordedSwing, feedback: Bool = true) -> Bool {
        if path.contains(where: { $0.id == swing.id }) { path.removeAll() }
        ViewModelStore.shared.removeViewModel(for: swing.id)
        var deleted = false
        withAnimation {
            deleted = SwingDeletion.delete(swing, in: modelContext)
        }
        if feedback { UINotificationFeedbackGenerator().notificationOccurred(deleted ? .success : .error) }
        return deleted
    }

    /// The view decides the plane line and the face-on measurements, so changing it analyses the
    /// swing again, in the background; the tile shows its progress. On failure the old view and
    /// analysis stay.
    private func changeView(of swing: RecordedSwing, to view: DetectedCameraView) {
        guard view != .unknown, swing.cameraAngle != view.rawValue, !swing.isProcessing else { return }
        let previous = swing.cameraAngle
        swing.cameraAngle = view.rawValue
        ViewModelStore.shared.removeViewModel(for: swing.id)
        let processor = services.videoProcessor
        Task {
            if await SwingReanalysis.run(swing, modelContext: modelContext, processor: processor) == .failed {
                swing.cameraAngle = previous
                try? modelContext.save()
            }
        }
    }

    private func openRequestedSwing(_ id: UUID?) {
        guard let id else { return }
        navigation.swingToOpen = nil
        if let swing = swings.first(where: { $0.id == id }) {
            path = [swing]
        }
    }

    // MARK: - What arrives from elsewhere

    /// Videos to import and swings to open, handed over through `AppNavigation`: from the bottom
    /// row's Import (on either tab), from Files › Share, and from filming
    private var arrivals: Arrivals {
        Arrivals(
            navigation: navigation,
            importer: importer,
            modelContext: modelContext,
            onOpen: openRequestedSwing,
            onFinished: { path = [$0] }
        )
    }

    private struct Arrivals: ViewModifier {
        let navigation: AppNavigation
        let importer: SwingImporter
        let modelContext: ModelContext
        let onOpen: (UUID?) -> Void
        let onFinished: (RecordedSwing) -> Void

        func body(content: Content) -> some View {
            content
                .onChange(of: importer.finishedSwing) { _, swing in
                    guard let swing else { return }
                    importer.finishedSwing = nil
                    onFinished(swing)
                }
                .onChange(of: navigation.swingToOpen, initial: true) { _, id in
                    onOpen(id)
                }
                .onChange(of: navigation.videosToImport, initial: true) { _, items in
                    guard !items.isEmpty else { return }
                    navigation.videosToImport = []
                    importer.start(items.map { .photos($0) }, modelContext: modelContext)
                }
                .onChange(of: navigation.filesToImport, initial: true) { _, urls in
                    guard !urls.isEmpty else { return }
                    navigation.filesToImport = []
                    importer.start(urls.map { .file($0) }, modelContext: modelContext)
                }
        }
    }

    // MARK: - Deleting

    private var deleteQuestions: DeleteQuestions {
        DeleteQuestions(
            count: selection.count,
            confirmSelection: $confirmDeleteSelection,
            swingToDelete: $swingToDelete,
            onDeleteSelection: deleteSelection,
            onDelete: { delete($0) }
        )
    }

    private struct DeleteQuestions: ViewModifier {
        let count: Int
        @Binding var confirmSelection: Bool
        @Binding var swingToDelete: RecordedSwing?
        let onDeleteSelection: () -> Void
        let onDelete: (RecordedSwing) -> Void

        func body(content: Content) -> some View {
            content
                .confirmationDialog(
                    count == 1 ? "Delete this swing?" : "Delete \(count) swings?",
                    isPresented: $confirmSelection,
                    titleVisibility: .visible
                ) {
                    Button(count == 1 ? "Delete swing" : "Delete \(count) swings", role: .destructive, action: onDeleteSelection)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("The videos and their analysis are removed from this iPhone.")
                }
                .confirmationDialog(
                    "Delete this swing?",
                    isPresented: Binding(
                        get: { swingToDelete != nil },
                        set: { if !$0 { swingToDelete = nil } }
                    ),
                    titleVisibility: .visible,
                    presenting: swingToDelete
                ) { swing in
                    Button("Delete swing", role: .destructive) { onDelete(swing) }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("The video and its analysis are removed from this iPhone.")
                }
        }
    }

    // MARK: - Development

    #if DEBUG
        /// Launch options act once. This screen appears again each time a swing is closed, and
        /// `--import-video` then imported the same video again (seen 19 Nov 2026).
        private static var didLaunchForDevelopment = false

        private func launchForDevelopment() {
            guard !Self.didLaunchForDevelopment else { return }
            Self.didLaunchForDevelopment = true
            if let url = SwingImporter.launchImportURL {
                importer.start(fileURL: url, modelContext: modelContext)
            } else if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--open-swing"),
                      index + 1 < ProcessInfo.processInfo.arguments.count {
                // Development only: straight to the swing filmed or imported as this file (App
                // Store screenshots, 26 Nov 2026)
                let file = ProcessInfo.processInfo.arguments[index + 1]
                let named = FetchDescriptor<RecordedSwing>(predicate: #Predicate { $0.videoFileName == file })
                if let swing = try? modelContext.fetch(named).first {
                    navigation.openSwing(swing.id)
                }
            } else if ProcessInfo.processInfo.arguments.contains("--open-latest-swing") {
                // Development only: straight to the newest swing's player
                var newest = FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.recordedAt, order: .reverse)])
                newest.fetchLimit = 1
                if let swing = try? modelContext.fetch(newest).first {
                    navigation.openSwing(swing.id)
                }
            } else if ProcessInfo.processInfo.arguments.contains("--tv-preview") {
                showTVPreview = true
            }
        }
    #endif
}

// MARK: - SwingReviewDestination

/// The review screen a swing opens. The redesigned screen has been the only one since R5 of the
/// redesign (19 Nov 2026), when the owner had accepted it on the phone and Draw had joined it.
///
/// A sideways swipe on the video opens the swing beside it in the Swings list (users' feedback,
/// 28 Nov 2026). The swing is swapped in place, so Back still returns to Swings at once. The
/// screen is made afresh for each swing (`.id`): nothing of the last swing's analysis, drawings,
/// notes or sheet can stay on show, whether the new one is analysed, still analysing or failed.
struct SwingReviewDestination: View {
    let swing: RecordedSwing
    var order: [UUID] = []
    var namespace: Namespace.ID?

    /// The swing swiped to; nil: the one opened. Looked up once, when the swipe lands.
    @State private var swipedTo: RecordedSwing?
    @State private var cameFrom: ReviewSwipe = .next
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = swipedTo ?? swing
        ReviewScreen(swing: current, namespace: namespace, order: order) { target, swipe in
            let wanted = FetchDescriptor<RecordedSwing>(predicate: #Predicate { $0.id == target })
            guard let found = try? modelContext.fetch(wanted).first else { return }
            cameFrom = swipe
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { swipedTo = found }
        }
        .id(current.id)
        .transition(reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: cameFrom == .next ? .trailing : .leading),
            removal: .move(edge: cameFrom == .next ? .leading : .trailing)
        ))
        // Back zooms into the tile of the swing on show, not the one first opened
        .modifier(ZoomBack(sourceID: current.id, namespace: namespace))
    }
}

/// The zoom back into a swing's tile, where there is a namespace to find it in
struct ZoomBack: ViewModifier {
    let sourceID: UUID
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}
