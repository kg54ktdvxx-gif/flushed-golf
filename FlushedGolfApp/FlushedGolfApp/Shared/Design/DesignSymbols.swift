// MARK: - DesignSymbols.swift

// FlushedGolf - One symbol for each idea
//
// R4 of Docs/REDESIGN_PLAN_2026-11-19.md. A redesigned screen names the idea (`.film`), never the
// system symbol, so "close" or "compare" can't be drawn two ways. `DesignSystemTests` checks that
// every name here is a real system symbol.

import SwiftUI

extension Design {
    enum Symbol: String, CaseIterable {
        // Getting swings in, and round the app
        case film = "video.fill"
        case importVideo = "photo.on.rectangle"
        case add = "plus"
        case rows = "list.bullet"
        case grid = "square.grid.3x3"
        case files = "folder"
        case swings = "square.grid.2x2.fill"
        case progress = "chart.line.uptrend.xyaxis"
        case settings = "gearshape"
        case search = "magnifyingglass"
        case clear = "xmark.circle.fill"
        case help = "questionmark"
        case tempo = "metronome"
        case tv

        // Moving between screens
        case back = "chevron.left"
        case forward = "chevron.right"
        case up = "chevron.up"
        case down = "chevron.down"
        case close = "xmark"
        case more = "ellipsis"
        case share = "square.and.arrow.up"

        // A swing's tools
        case layers = "square.3.layers.3d"
        case draw = "pencil.tip"
        case strike = "scope"
        case strobe = "circle.dotted.circle"
        case soundOn = "speaker.wave.2"
        case soundOff = "speaker.slash"
        case compare = "rectangle.split.2x1"

        // Playing it
        case play = "play.fill"
        case pause = "pause.fill"
        case stepBack = "backward.frame.fill"
        case stepForward = "forward.frame.fill"
        case loop = "repeat"

        // Marks and states
        case star = "star.fill"
        case starOff = "star"
        case delete = "trash"
        case check = "checkmark"
        case warning = "exclamationmark.triangle.fill"
        case level
        case framing = "viewfinder"
        case slowMotion = "gauge.with.dots.needle.33percent"
        case golfer = "figure.golf"
        case sound = "speaker.wave.2.fill"
        case haptics = "iphone.radiowaves.left.and.right"
        /// A note on the findings: why a check wasn't made
        case info = "info.circle"
        /// Which way the swings were filmed: from behind or face on
        case cameraView = "camera"
        /// Swings with no tempo
        case notFound = "eye.slash"

        // A swing's layers
        case clubPath = "point.topleft.down.to.point.bottomright.curvepath"
        case spine = "figure.stand"
        case phaseMarks = "flag"

        // Drawing
        case select = "cursorarrow"
        case horizontalLine = "arrow.left.and.right"
        case verticalLine = "arrow.up.and.down"
        case undo = "arrow.uturn.backward"
        case redo = "arrow.uturn.forward"
        case line = "line.diagonal"
        case angle
        case rectangle
        case circle
        case arrow = "arrow.up.right"
        case freehand = "scribble"

        /// The system symbol's name
        var systemName: String { rawValue }
    }
}

extension Image {
    init(symbol: Design.Symbol) {
        self.init(systemName: symbol.systemName)
    }
}

extension Label where Title == Text, Icon == Image {
    init(_ title: String, symbol: Design.Symbol) {
        self.init(title, systemImage: symbol.systemName)
    }
}
