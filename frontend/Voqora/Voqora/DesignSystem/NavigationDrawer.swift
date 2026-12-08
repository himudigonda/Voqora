import SwiftUI

struct NavDrawerItem: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    var badge: Int?
    let action: () -> Void

    @EnvironmentObject var vm: DashboardViewModel
    @Environment(\.voqoraTheme) private var theme
    @State private var isHovering = false

    private static var hoverSuppressed: Bool {
        #if DEBUG
            SnapshotHarness.isActive
        #else
            false
        #endif
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .symbolVariant(isSelected ? .fill : .none)
                    .font(.system(size: 17, weight: .regular))
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title)
                    .font(vm.font(isSelected ? .titleSmall : .body))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let badge, badge > 0 {
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .font(vm.font(.labelSmall))
                        .monospacedDigit()
                        .foregroundStyle(theme.onPrimary)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(theme.primary, in: Capsule())
                        .accessibilityLabel("\(badge) unread")
                }
            }
            .foregroundStyle(isSelected ? theme.onPrimaryContainer : theme.onSurfaceVariant)
            .padding(.leading, 16)
            .padding(.trailing, 16)
            .frame(height: 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(Theme.Motion.selection, value: isSelected)
        .animation(Theme.Motion.hover, value: isHovering)
        .onHover { isHovering = $0 && !Self.hoverSuppressed }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        if isSelected {
            return theme.primaryContainer
        }
        return isHovering ? theme.onSurface.opacity(0.06) : .clear
    }
}
