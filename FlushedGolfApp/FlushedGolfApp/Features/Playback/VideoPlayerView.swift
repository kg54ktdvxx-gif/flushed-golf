@preconcurrency import AVFoundation
import AVKit
import SwiftUI
import UIKit

/// Custom video player view using AVPlayerLayer via UIViewRepresentable
/// This provides better stability and performance than SwiftUI's native VideoPlayer
/// especially when dealing with complex ZStack overlays on iOS 26+
struct VideoPlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        // Create the view with zero frame; SwiftUI will resize it
        let view = PlayerUIView(frame: .zero)
        view.player = player
        // Letterbox shows the SwiftUI container behind it (the workspace ground)
        view.backgroundColor = .clear

        // IMPORTANT: Disable user interaction on the hosting view to allow
        // touches to pass through to overlays (drawing, scrubbing, etc)
        view.isUserInteractionEnabled = false

        return view
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        // Efficiently update player only if changed
        if uiView.player !== player {
            uiView.player = player
        }
    }

    /// Internal UIView subclass that hosts the AVPlayerLayer
    final class PlayerUIView: UIView {
        /// Define the layer class as AVPlayerLayer
        override class var layerClass: AnyClass {
            AVPlayerLayer.self
        }

        /// Type-safe accessor for the layer
        var playerLayer: AVPlayerLayer {
            // swiftlint:disable:next force_cast
            layer as! AVPlayerLayer
        }

        /// Bridge player to the layer
        var player: AVPlayer? {
            get { playerLayer.player }
            set {
                playerLayer.player = newValue
                // Maintain aspect ratio while fitting within bounds
                playerLayer.videoGravity = .resizeAspect
                playerLayer.isHidden = false
            }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            // Ensure touches pass through
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        // CRITICAL: Update layer frame when view layout changes
        override func layoutSubviews() {
            super.layoutSubviews()
            // Disable implicit animations during layout updates to prevent "gliding" content
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }
}
