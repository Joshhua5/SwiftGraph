import Foundation

public struct Rect: Hashable, Codable, Sendable {
    public var x: Float
    public var y: Float
    public var width: Float
    public var height: Float

    public init(x: Float = 0, y: Float = 0, width: Float = 0, height: Float = 0) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    @_disfavoredOverload
    public init(x: Double = 0, y: Double = 0, width: Double = 0, height: Double = 0) {
        self.x = Float(x)
        self.y = Float(y)
        self.width = Float(width)
        self.height = Float(height)
    }

    public init(location: Point, size: Size) {
        self.init(x: location.x, y: location.y, width: size.width, height: size.height)
    }

    public var left: Float { x }
    public var right: Float { x + width }
    public var top: Float { y }
    public var bottom: Float { y + height }
    public var center: Point { Point(x: x + width / 2, y: y + height / 2) }
    public var size: Size { Size(width: width, height: height) }

    public func contains(_ p: Point) -> Bool { p.x >= left && p.x <= right && p.y >= top && p.y <= bottom }

    public func intersects(_ other: Rect) -> Bool {
        left < other.right && right > other.left && top < other.bottom && bottom > other.top
    }

    /// Closed segment/rectangle intersection, including collinear boundary segments.
    public func intersectsLine(_ a: Point, _ b: Point) -> Bool {
        guard a.x.isFinite && a.y.isFinite && b.x.isFinite && b.y.isFinite
            && left.isFinite && right.isFinite && top.isFinite && bottom.isFinite
            && left <= right && top <= bottom
        else { return false }
        var lo: Float = 0.0
        var hi: Float = 1.0
        let dx = b.x - a.x
        if abs(dx) < 1e-6 {
            if a.x < left || a.x > right { return false }
        } else {
            let t1 = (left - a.x) / dx
            let t2 = (right - a.x) / dx
            lo = max(lo, min(t1, t2))
            hi = min(hi, max(t1, t2))
            if lo > hi { return false }
        }
        let dy = b.y - a.y
        if abs(dy) < 1e-6 {
            if a.y < top || a.y > bottom { return false }
        } else {
            let t1 = (top - a.y) / dy
            let t2 = (bottom - a.y) / dy
            lo = max(lo, min(t1, t2))
            hi = min(hi, max(t1, t2))
            if lo > hi { return false }
        }
        return true
    }

    public func inflated(by amount: Float) -> Rect {
        Rect(x: x - amount, y: y - amount, width: width + 2 * amount, height: height + 2 * amount)
    }

    @_disfavoredOverload
    public func inflated(by amount: Double) -> Rect {
        inflated(by: Float(amount))
    }

    public func translated(by offset: Point) -> Rect {
        Rect(x: x + offset.x, y: y + offset.y, width: width, height: height)
    }

    public func union(_ other: Rect) -> Rect {
        Rect(
            x: min(left, other.left),
            y: min(top, other.top),
            width: max(right, other.right) - min(left, other.left),
            height: max(bottom, other.bottom) - min(top, other.top)
        )
    }
}
