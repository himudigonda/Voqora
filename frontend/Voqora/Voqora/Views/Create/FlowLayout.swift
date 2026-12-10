import SwiftUI

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8
    var isCentered = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(width: width, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let usedWidth = rows.map(\.width).max() ?? 0
        return CGSize(width: isCentered ? proposal.width ?? usedWidth : usedWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        for row in rows {
            let inset = isCentered ? max((bounds.width - row.width) / 2, 0) : 0
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + inset + item.x, y: bounds.minY + row.y + (row.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
            }
        }
    }

    private struct Item {
        let index: Int
        let x: CGFloat
        let size: CGSize
    }

    private struct Row {
        var items: [Item] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        var cursor: CGFloat = 0
        var y: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if cursor > 0, cursor + size.width > width {
                current.width = cursor - spacing
                rows.append(current)
                y += current.height + lineSpacing
                current = Row(y: y)
                cursor = 0
            }
            current.items.append(Item(index: index, x: cursor, size: size))
            current.height = max(current.height, size.height)
            cursor += size.width + spacing
        }
        if !current.items.isEmpty {
            current.width = cursor - spacing
            rows.append(current)
        }
        return rows
    }
}
