// MARK: - HomeBar.swift

// FlushedGolf - Import: where from, and the pickers
//
// The tabs are iPhone's own tab bar again (19 Nov 2026, the owner: "I hate the new navigation, we
// need to make it clean and more iOS 27 Apple guidelines"). For a few hours that day the app drew
// its own bottom row with the tabs, Import and Film in it. Apple's guidance is that a tab bar is
// for moving between sections and actions belong in a toolbar (Human Interface Guidelines, "Tab
// bars", read 19 Nov 2026). The owner chose otherwise the same evening: "Main stuff at the bottom,
// only settings in top right". So Film and Import are items in the system's tab bar (Film with
// iOS 27's prominent role); choosing one acts and leaves the golfer on the tab they were on
// (`ContentView`). This file is what Import then shows.
//
// What Import picks goes to `AppNavigation`, and the Swings tab imports it.

import PhotosUI
import SwiftUI

/// Import's two sources and their pickers, for the screen that holds the tab bar
struct HomeActions: ViewModifier {
    @Environment(AppNavigation.self) private var navigation

    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var pickedVideos: [PhotosPickerItem] = []

    /// Videos picked in one go. The picker needs a limit to allow several; ten is a full range
    /// session's worth, and they're analysed one after another
    static let maxImportCount = 10

    func body(content: Content) -> some View {
        @Bindable var navigation = navigation
        content
            // Several at a time, from Photos or Files; more can be picked while some are importing
            .confirmationDialog("Import a Video", isPresented: $navigation.isChoosingImport) {
                Button("From Photos") { showPhotoPicker = true }
                    .accessibilityIdentifier("import.photos")
                Button("From Files") { showFileImporter = true }
                    .accessibilityIdentifier("import.files")
            }
            .photosPicker(
            isPresented: $showPhotoPicker, selection: $pickedVideos,
            maxSelectionCount: HomeActions.maxImportCount, selectionBehavior: .ordered, matching: .videos,
            preferredItemEncoding: .current,
            // The shared library gives each pick an identifier, which SwingImporter needs to
            // fetch a slow-motion video's 240 fps original
            photoLibrary: .shared()
        )
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result, !urls.isEmpty {
                navigation.filesToImport = Array(urls.prefix(HomeActions.maxImportCount))
                navigation.showSwings()
            }
        }
        .onChange(of: pickedVideos) { _, items in
            guard !items.isEmpty else { return }
            pickedVideos = []
            navigation.videosToImport = items
            navigation.showSwings()
        }
    }
}
