// MARK: - StudioChrome.swift

// FlushedGolf - Swing review workspace chrome
//
// The header, the phase badge, the drawing options and the drawing chip. Until 18 Nov 2026 the
// drawing tools and the layers were two rails down the sides of the video; they are now in Draw and
// behind the Layers button (StudioModes.swift).

import FlushedGolfCore
import SwiftUI

// MARK: - StudioIconButton

/// 40 pt round button used in the workspace header.
struct StudioIconButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(.callout, weight: .semibold))
                .foregroundStyle(AppColors.Studio.textPrimary)
                .frame(width: 40, height: 40)
                .background(AppColors.Studio.surface, in: Circle())
                .overlay(Circle().strokeBorder(AppColors.Studio.hairline))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
