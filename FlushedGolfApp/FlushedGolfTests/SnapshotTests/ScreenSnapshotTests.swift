// MARK: - ScreenSnapshotTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Snapshot tests for key app screens

@testable import FlushedGolf
import SwiftUI
import Testing

// MARK: - OnboardingSnapshotTests

@Suite("Onboarding Screen Snapshot Tests")
@MainActor
struct OnboardingSnapshotTests {
    @Test("Onboarding view renders")
    func onboardingViewRenders() {
        let view = OnboardingViewV4()

        let result = SnapshotRenderer.render(view)
        SnapshotAssertions.assertRenders(result)
    }
}

// MARK: - SettingsSnapshotTests

@Suite("Settings Screen Snapshot Tests")
@MainActor
struct SettingsSnapshotTests {
    @Test("Settings section header renders")
    func settingsSectionHeader() {
        let view = VStack(alignment: .leading, spacing: 8) {
            Text("CAPTURE SETTINGS")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal)

            VStack(spacing: 0) {
                HStack {
                    Text("Frame Rate")
                    Spacer()
                    Text("240 fps")
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding()
                .background(Color(.secondarySystemBackground))

                Divider()
                    .padding(.leading)

                HStack {
                    Text("Video Quality")
                    Spacer()
                    Text("1080p")
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding()
                .background(Color(.secondarySystemBackground))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
        }

        let results = SnapshotRenderer.renderBothModes(
            view,
            size: CGSize(width: 393, height: 200)
        )

        SnapshotAssertions.assertAllRender(results)
    }

    @Test("Toggle setting row renders")
    func toggleSettingRow() {
        let view = HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Live Pose Overlay")
                Text("Show skeleton during recording")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: .constant(true))
                .labelsHidden()
                .tint(AppColors.flushedPrimary)
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding()

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 393, height: 120)
        )

        SnapshotAssertions.assertRenders(result)
    }
}

// MARK: - LibrarySnapshotTests

@Suite("Library Screen Snapshot Tests")
@MainActor
struct LibrarySnapshotTests {
    @Test("Swing card renders correctly")
    func swingCard() {
        let view = VStack(alignment: .leading, spacing: 8) {
            // Thumbnail placeholder
            Rectangle()
                .fill(Color.gray.opacity(0.3))
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(
                    Image(systemName: "figure.golf")
                        .font(.largeTitle)
                        .foregroundStyle(.white.opacity(0.5))
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))

            // Info
            VStack(alignment: .leading, spacing: 4) {
                Text("Driver Swing")
                    .font(.headline)
                HStack {
                    Text("Today, 2:30 PM")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppColors.flushedPrimary)
                        .font(.caption)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .frame(width: 180)

        let results = SnapshotRenderer.renderBothModes(
            view,
            size: CGSize(width: 200, height: 220)
        )

        SnapshotAssertions.assertAllRender(results)
    }

    @Test("Empty library state renders")
    func emptyLibraryState() {
        let view = VStack(spacing: 16) {
            Image(systemName: "video.slash")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("No Swings Yet")
                .font(.title2)
                .fontWeight(.semibold)
            Text("Record your first swing to get started")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Record Now") {}
                .buttonStyle(.borderedProminent)
                .tint(AppColors.flushedPrimary)
        }
        .padding(48)

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 393, height: 350)
        )

        SnapshotAssertions.assertRenders(result)
    }
}

// MARK: - CaptureSnapshotTests

@Suite("Capture Screen Snapshot Tests")
@MainActor
struct CaptureSnapshotTests {
    @Test("Recording indicator renders")
    func recordingIndicator() {
        let view = HStack(spacing: 8) {
            Circle()
                .fill(Color.red)
                .frame(width: 12, height: 12)
            Text("REC")
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(.white)
            Text("00:03.5")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.7))
        .clipShape(Capsule())

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 200, height: 60),
            colorScheme: .dark
        )

        SnapshotAssertions.assertRenders(result)
    }

    @Test("Trigger mode selector renders")
    func triggerModeSelector() {
        let view = HStack(spacing: 0) {
            ForEach(["Manual", "Hand Signal", "Auto"], id: \.self) { mode in
                Text(mode)
                    .font(.caption)
                    .fontWeight(mode == "Manual" ? .semibold : .regular)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(mode == "Manual" ? AppColors.flushedPrimary : Color.clear)
                    .foregroundStyle(mode == "Manual" ? .white : .primary)
            }
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(Capsule())

        let results = SnapshotRenderer.renderBothModes(
            view,
            size: CGSize(width: 300, height: 60)
        )

        SnapshotAssertions.assertAllRender(results)
    }

    @Test("Club selector renders")
    func clubSelector() {
        let view = HStack(spacing: 12) {
            ForEach(["Driver", "Irons", "Wedges"], id: \.self) { club in
                Text(club)
                    .font(.subheadline)
                    .fontWeight(club == "Driver" ? .semibold : .regular)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        club == "Driver"
                            ? AppColors.flushedPrimary.opacity(0.15)
                            : Color(.secondarySystemBackground)
                    )
                    .foregroundStyle(
                        club == "Driver"
                            ? AppColors.flushedPrimary
                            : .primary
                    )
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(
                                club == "Driver"
                                    ? AppColors.flushedPrimary
                                    : Color.clear,
                                lineWidth: 1.5
                            )
                    )
            }
        }
        .padding()

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 350, height: 80)
        )

        SnapshotAssertions.assertRenders(result)
    }
}

// MARK: - AnalysisSnapshotTests

@Suite("Analysis Screen Snapshot Tests")
@MainActor
struct AnalysisSnapshotTests {
    @Test("Phase timeline renders")
    func phaseTimeline() {
        let phases = ["Address", "Backswing", "Top", "Downswing", "Impact", "Follow"]
        let currentIndex = 4 // Impact

        let view = HStack(spacing: 4) {
            ForEach(Array(phases.enumerated()), id: \.offset) { index, phase in
                VStack(spacing: 4) {
                    Circle()
                        .fill(index <= currentIndex ? AppColors.flushedPrimary : Color.gray.opacity(0.3))
                        .frame(width: 8, height: 8)
                    Text(phase)
                        .font(.system(size: 9))
                        .foregroundStyle(index == currentIndex ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding()

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 393, height: 80)
        )

        SnapshotAssertions.assertRenders(result)
    }

    @Test("Metrics grid renders")
    func metricsGrid() {
        let view = LazyVGrid(
            columns: [
                GridItem(.flexible()),
                GridItem(.flexible()),
                GridItem(.flexible())
            ],
            spacing: 12
        ) {
            MetricCell(title: "Club Speed", value: "105", unit: "mph")
            MetricCell(title: "Tempo", value: "3.2", unit: "ratio")
            MetricCell(title: "X-Factor", value: "42°", unit: "")
            MetricCell(title: "Hip Turn", value: "48°", unit: "")
            MetricCell(title: "Shoulder", value: "92°", unit: "")
            MetricCell(title: "Spine Tilt", value: "35°", unit: "")
        }
        .padding()

        let results = SnapshotRenderer.renderBothModes(
            view,
            size: CGSize(width: 393, height: 200)
        )

        SnapshotAssertions.assertAllRender(results)
    }
}

// MARK: - MetricCell

@MainActor
private struct MetricCell: View {
    let title: String
    let value: String
    let unit: String

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value)
                    .font(.title3)
                    .fontWeight(.semibold)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
