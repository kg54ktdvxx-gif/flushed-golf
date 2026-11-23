import SwiftUI

/// Liquid Glass loading indicator with iOS 26 styling
/// Provides consistent loading states across the app
struct GlassLoadingView: View {
    let message: String
    let progress: Double?

    init(message: String, progress: Double? = nil) {
        self.message = message
        self.progress = progress
    }

    var body: some View {
        VStack(spacing: 16) {
            if let progress {
                // Progress with percentage
                ZStack {
                    Circle()
                        .stroke(lineWidth: 4)
                        .opacity(0.3)
                        .foregroundStyle(.white)
                        .frame(width: 60, height: 60)

                    Circle()
                        .trim(from: 0.0, to: CGFloat(min(progress, 1.0)))
                        .stroke(style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(.blue)
                        .rotationEffect(Angle(degrees: -90))
                        .frame(width: 60, height: 60)
                        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: progress)

                    Text("\(Int(progress * 100))%")
                        .font(.system(.caption, design: .monospaced))
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                }
            } else {
                // Indeterminate progress
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(.white)
                    .scaleEffect(1.2)
            }

            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.2), radius: 10, y: 5)
    }
}

#Preview("Indeterminate") {
    ZStack {
        Color.black
        GlassLoadingView(message: "Loading video...")
    }
}

#Preview("With Progress") {
    ZStack {
        Color.black
        VStack(spacing: 20) {
            GlassLoadingView(message: "Analyzing pose...", progress: 0.25)
            GlassLoadingView(message: "Detecting club...", progress: 0.65)
            GlassLoadingView(message: "Almost done...", progress: 0.95)
        }
    }
}
