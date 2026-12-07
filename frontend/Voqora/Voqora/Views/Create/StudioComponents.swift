import SwiftUI

struct StudioIssueLabel: View {
    let message: String

    @Environment(\.voqoraTheme) private var theme

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .voqoraFont(.bodySmall)
            .foregroundStyle(theme.danger)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct StudioCapsuleField: View {
    let prompt: String
    @Binding var text: String
    var label: String?

    @Environment(\.voqoraTheme) private var theme

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .voqoraFont(.body)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(theme.surfaceContainerHigh, in: Capsule())
            .accessibilityLabel(label ?? prompt)
    }
}
