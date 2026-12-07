import SwiftUI

struct EqualHeightGrid: Layout {
    var minColumnWidth: CGFloat
    var allowedColumns: [Int]
    var spacing: CGFloat = Theme.Space.item + 4

    private func columnCount(for width: CGFloat, items: Int) -> Int {
        let fitting = allowedColumns
            .filter { $0 <= max(items, 1) }
            .sorted(by: >)
            .first { CGFloat($0) * minColumnWidth + CGFloat($0 - 1) * spacing <= width }
        return fitting ?? 1
    }

    private func columnWidth(count: Int, width: CGFloat) -> CGFloat {
        (width - CGFloat(count - 1) * spacing) / CGFloat(count)
    }

    private func rowHeights(width: CGFloat, subviews: Subviews) -> (columns: Int, heights: [CGFloat]) {
        let columns = columnCount(for: width, items: subviews.count)
        let cell = columnWidth(count: columns, width: width)
        var heights: [CGFloat] = []
        var start = 0
        while start < subviews.count {
            let end = min(start + columns, subviews.count)
            let tallest = subviews[start ..< end]
                .map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }
                .max() ?? 0
            heights.append(tallest)
            start = end
        }
        return (columns, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? CGFloat(allowedColumns.max() ?? 1) * minColumnWidth
        let (_, heights) = rowHeights(width: width, subviews: subviews)
        let total = heights.reduce(0, +) + CGFloat(max(heights.count - 1, 0)) * spacing
        return CGSize(width: width, height: total)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let (columns, heights) = rowHeights(width: bounds.width, subviews: subviews)
        let cell = columnWidth(count: columns, width: bounds.width)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            for column in 0 ..< columns {
                let index = row * columns + column
                guard index < subviews.count else { break }
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (cell + spacing), y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: cell, height: height)
                )
            }
            y += height + spacing
        }
    }
}
