import Foundation

public final class ClearAreaLayoutAlgorithm: LayoutAlgorithm {
    public var clearArea: Rect

    public init(_ areaToClear: Rect = Rect(width: 100, height: 100)) { clearArea = areaToClear }

    public func applyLayout(_ graph: LayoutGraph) throws {
        try Task.checkCancellation()
        let gap: Float = 10.0
        for n in graph.nodes where n.bounds.intersects(clearArea) {
            let start = n.bounds
            let others = n.isGroup ? [] : graph.nodes.filter { $0 !== n && !$0.isGroup }.map(\.bounds)
            // Leave the area on each side, then keep going past any node the move would land on.
            let moves = try [
                Point(x: clearArea.left - start.right - gap, y: 0), Point(x: clearArea.right - start.left + gap, y: 0),
                Point(x: 0, y: clearArea.top - start.bottom - gap), Point(x: 0, y: clearArea.bottom - start.top + gap),
            ]
            .enumerated()
            .map { side, initial -> Point in
                var offset = initial
                for _ in 0...(others.count) {
                    try Task.checkCancellation()
                    let moved = start.translated(by: offset)
                    guard
                        let hit = others.first(where: { other in
                            let tolerance = max(1e-6, spacingTolerance(moved, other, spacing: gap))
                            return moved.inflated(by: gap - tolerance).intersects(other)
                        })
                    else { break }
                    switch side {
                    case 0: offset.x = min(offset.x.nextDown, hit.left - gap - start.right)
                    case 1: offset.x = max(offset.x.nextUp, hit.right + gap - start.left)
                    case 2: offset.y = min(offset.y.nextDown, hit.top - gap - start.bottom)
                    default: offset.y = max(offset.y.nextUp, hit.bottom + gap - start.top)
                    }
                }
                return offset
            }
            if let best = moves.min(by: { abs($0.x) + abs($0.y) < abs($1.x) + abs($1.y) }) {
                n.x += best.x
                n.y += best.y
            }
        }
        straightEdges(graph)
    }
}
