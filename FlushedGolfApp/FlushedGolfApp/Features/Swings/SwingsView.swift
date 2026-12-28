// MARK: - SwingsView.swift

// FlushedGolf - Swings: home
//
// Every recorded or imported swing, newest first, as practice sessions: a card per session (the
// day, the time, "6 swings · Irons · Average tempo 3½:1") holding three swing tiles across, each with its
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
import StoreKit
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
    @Environment(\.requestReview) private var requestReview

    @State private var path: [RecordedSwing] = []
    @State private var searchText = ""
    @State private var filter: SwingFilter = .all
    @State private var swingToDelete: RecordedSwing?
    @State private var importer = SwingImporter()
    @State private var previews = SwingPreviewStore()
    @State private var readout: SwingSession?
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
                .sheet(item: $readout) { session in
                    SessionReadoutSheet(
                        swings: session.tiles.map(\.swing), when: "\(session.dayTitle) · \(session.timeRange)", previews: previews
                    )
                }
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
                // Back on the list after a review: the moment to ask for a rating, if enough has
                // been seen (`ReviewRequest`); never during UI tests or while clips are imported
                .onChange(of: path.isEmpty) { _, backOnList in
                    guard backOnList, Self.mayAskForRating else { return }
                    Task { @MainActor in
                        // Decided once the review has closed: the review counts its own swing as it
                        // goes, after the list is already showing (asking straight away missed the
                        // third swing, 8 Dec 2026)
                        try? await Task.sleep(for: .seconds(1))
                        let reviewRequest = ReviewRequest()
                        guard reviewRequest.shouldAsk else { return }
                        guard path.isEmpty, !importer.jobs.contains(where: \.isActive) else {
                            AppLog.ui.notice("Rating: not asked, a swing reopened or clips are importing")
                            return
                        }
                        reviewRequest.markAsked()
                        AppLog.ui.notice("Rating: asked iOS for the review prompt")
                        requestReview()
                    }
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

    /// No rating prompt during UI tests. Development only: `--allow-review-prompt` lets the verify
    /// skill check it under `--uitesting` (8 Dec 2026)
    private static var mayAskForRating: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        #if DEBUG
            if arguments.contains("--allow-review-prompt") { return true }
        #endif
        return !arguments.contains("--uitesting")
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
        // Once for the whole list, not once for each row
        let ownTempos = showsRows ? OwnTempos(swings) : OwnTempos()
        return ScrollView {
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
                            selectAll: isSelecting ? selectAll(of: session.tiles.map(\.swing.id)) : nil,
                            onReadout: isSelecting || session.tiles.count != session.total ? nil : { readout = session }
                        ) { tile in
                            tileView(tile, ownTempos: ownTempos)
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
                Menu {
                    ForEach(ImportSource.allCases) { source in
                        Button { navigation.pick(from: source) } label: { Label(source.title, symbol: source.symbol) }
                    }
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
    private func tileView(_ tile: SwingSession.Tile, ownTempos: OwnTempos) -> some View {
        if isSelecting {
            let isPicked = selection.contains(tile.swing.id)
            Button {
                if isPicked {
                    selection.remove(tile.swing.id)
                } else {
                    selection.insert(tile.swing.id)
                }
            } label: {
                SwingTile(swing: tile.swing, number: tile.number, previews: previews, isPicked: isPicked, asRow: showsRows, ownTempos: ownTempos)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
        } else {
            NavigationLink(value: tile.swing) {
                SwingTile(swing: tile.swing, number: tile.number, previews: previews, asRow: showsRows, ownTempos: ownTempos)
            }
            .buttonStyle(.plain)
            .matchedTransitionSource(id: tile.swing.id, in: transitionNamespace)
            .contextMenu { tileMenu(tile.swing) }
            // Asked of this swing's own tile, and by its number: asked of the whole screen, the
            // question came up at the top, pointing at another swing (found 8 Dec 2026)
            .confirmationDialog(
                "Delete Swing \(tile.number)?",
                isPresented: Binding(
                    get: { swingToDelete?.id == tile.swing.id },
                    set: { if !$0, swingToDelete?.id == tile.swing.id { swingToDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete swing", role: .destructive) { delete(tile.swing) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The video and its analysis are removed from this iPhone.")
            }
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
                isEnabled: !selection.isEmpty,
                question: DesignBarQuestion(
                    title: selection.count == 1 ? "Delete this swing?" : "Delete \(selection.count) swings?",
                    message: selection.count == 1
                        ? "The video and its analysis are removed from this iPhone."
                        : "The videos and their analysis are removed from this iPhone.",
                    confirm: selection.count == 1 ? "Delete swing" : "Delete \(selection.count) swings",
                    isPresented: $confirmDeleteSelection,
                    onConfirm: deleteSelection
                )
            ) { confirmDeleteSelection = true },
        ])
    }

    /// The newer of the two is "this swing" (blue), the older the other (gold; `CompareModel`)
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
        ViewModelStore.shared.removeViewModel(for: swing.id)
        let processor = services.videoProcessor
        Task {
            await SwingReanalysis.changeView(of: swing, to: view, modelContext: modelContext, processor: processor)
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

    // MARK: - Development

    #if DEBUG
        /// Launch options act once. This screen appears again each time a swing is closed, and
        /// `--import-video` then imported the same video again (seen 19 Nov 2026).
        private static var didLaunchForDevelopment = false

        private func launchForDevelopment() {
            guard !Self.didLaunchForDevelopment else { return }
            Self.didLaunchForDevelopment = true
            if ProcessInfo.processInfo.arguments.contains("--allow-review-prompt") {
                ReviewRequest().prepareForVerification()
            }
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
            } else if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--open-screen"),
                      index + 1 < ProcessInfo.processInfo.arguments.count {
                // Development only: a screen reached by taps, opened for checking it without them
                // (verify-flushedgolf, 6 Dec 2026). Tempo Trainer and Focus are one tap into Settings.
                switch ProcessInfo.processInfo.arguments[index + 1] {
                case "settings": showSettings = true
                case "report": showReport = true
                case "readout":
                    // `--readout-session 2`: the second session down; the newest without it
                    let arguments = ProcessInfo.processInfo.arguments
                    let number = arguments.firstIndex(of: "--readout-session").flatMap { $0 + 1 < arguments.count ? Int(arguments[$0 + 1]) : nil } ?? 1
                    readout = sessions.indices.contains(number - 1) ? sessions[number - 1] : sessions.first
                case "film": navigation.startFilming() // the set-up guide first, unless --uitesting
                case "compare":
                    // The two newest swings, the newer as "this swing", as Compare from Select does
                    var newest = FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.recordedAt, order: .reverse)])
                    newest.fetchLimit = 2
                    if let two = try? modelContext.fetch(newest), two.count == 2 {
                        comparePair = ComparePair(primary: two[0], secondary: two[1])
                    }
                default: break
                }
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
