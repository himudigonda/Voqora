import SwiftUI

struct StatsNarrativeLines: View {
    @EnvironmentObject var vm: DashboardViewModel
    let context: StatsContext
    let onSelect: (StatsProduct) -> Void

    var body: some View {
        let theme = context.theme
        let lines = context.data.narrativeLines(voiceName: { DashboardViewModel.voiceName(for: $0) }, weekdayName: { StatsFormat.weekdayName($0) })
        VStack(alignment: .leading, spacing: Theme.Space.item) {
            ForEach(lines) { line in
                row(line)
            }
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(vm.font(.labelSmall))
                    .accessibilityHidden(true)
                Text("Written from your on-device stats")
                    .font(vm.font(.bodySmall))
            }
            .foregroundStyle(theme.tertiaryText)
        }
    }

    @ViewBuilder
    private func row(_ line: StatsNarrativeLine) -> some View {
        if let product = line.product {
            Button {
                onSelect(product)
            } label: {
                content(line, icon: product.icon, tint: product.tint(in: context.theme))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(product.title)")
            .accessibilityHint("Opens \(product.title)")
        } else {
            content(line, icon: "calendar", tint: context.theme.accent)
        }
    }

    private func content(_ line: StatsNarrativeLine, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.item) {
            Image(systemName: icon)
                .font(vm.font(.labelSmall))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            Text(line.text)
                .font(vm.font(.body))
                .foregroundStyle(context.theme.text)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
