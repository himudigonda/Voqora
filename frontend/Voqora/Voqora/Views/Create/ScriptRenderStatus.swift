import SwiftUI

struct ScriptRenderStatus: View {
    @ObservedObject var editor: PodcastScriptEditor
    let issues: [PodcastScriptIssue]

    @Environment(\.voqoraTheme) private var theme
    @State private var showsIssues = false

    var body: some View {
        HStack(spacing: Theme.Space.item) {
            icon
            content
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.item + 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceContainer, in: RoundedRectangle(cornerRadius: Theme.Shape.lg, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var icon: some View {
        switch editor.renderState {
        case .rendering:
            ProgressView().controlSize(.small)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(theme.danger)
        case .rendered:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.success)
        case .idle:
            Image(systemName: issues.isEmpty ? "waveform" : "exclamationmark.circle.fill")
                .foregroundStyle(issues.isEmpty ? theme.primary : theme.warning)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch editor.renderState {
        case let .failed(message):
            Text(message)
                .voqoraFont(.body)
                .foregroundStyle(theme.danger)
                .fixedSize(horizontal: false, vertical: true)
        case let .rendered(receipt):
            Text("\u{201C}\(receipt.title)\u{201D} is rendering in your Library.")
                .voqoraFont(.body)
                .foregroundStyle(theme.onSurface)
        case .rendering:
            Text("Starting the render…")
                .voqoraFont(.body)
                .foregroundStyle(theme.onSurface)
        case .idle:
            if issues.isEmpty {
                Text("Ready to render. Voqora narrates on your Mac, no AI needed.")
                    .voqoraFont(.body)
                    .foregroundStyle(theme.onSurfaceVariant)
            } else {
                Button {
                    showsIssues.toggle()
                } label: {
                    Text("\(issues.count) \(issues.count == 1 ? "thing" : "things") to fix before rendering")
                        .voqoraFont(.body)
                        .foregroundStyle(theme.warning)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showsIssues, arrowEdge: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(issues, id: \.self) { issue in
                                Text(issue.message)
                                    .voqoraFont(.bodySmall)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(Theme.Space.item + 4)
                    }
                    .frame(width: 320)
                    .frame(maxHeight: 320)
                }
            }
        }
    }
}
