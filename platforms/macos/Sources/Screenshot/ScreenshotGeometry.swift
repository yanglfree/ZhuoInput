import CoreGraphics

/// One of the eight resize grips around a screenshot selection.
public enum ScreenshotHandle: CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var movesLeftEdge: Bool {
        switch self {
        case .topLeft, .left, .bottomLeft: return true
        default: return false
        }
    }

    var movesRightEdge: Bool {
        switch self {
        case .topRight, .right, .bottomRight: return true
        default: return false
        }
    }

    var movesTopEdge: Bool {
        switch self {
        case .topLeft, .top, .topRight: return true
        default: return false
        }
    }

    var movesBottomEdge: Bool {
        switch self {
        case .bottomLeft, .bottom, .bottomRight: return true
        default: return false
        }
    }
}

/// A screen-local selection rectangle in *top-left origin* point coordinates.
public struct ScreenshotSelection: Equatable, Sendable {
    public static let minSize: CGFloat = 12

    public let rect: CGRect
    public let bounds: CGRect

    public init(rect: CGRect, bounds: CGRect) {
        self.bounds = bounds
        self.rect = Self.clamp(rect.standardized, to: bounds)
    }

    public init(start: CGPoint, current: CGPoint, bounds: CGRect) {
        let rect = CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
        self.init(rect: rect, bounds: bounds)
    }

    public var isValid: Bool {
        rect.width >= Self.minSize && rect.height >= Self.minSize
    }

    public var sizeLabel: String {
        "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
    }

    public func handleCenters() -> [(ScreenshotHandle, CGPoint)] {
        let r = rect
        return [
            (.topLeft, CGPoint(x: r.minX, y: r.minY)),
            (.top, CGPoint(x: r.midX, y: r.minY)),
            (.topRight, CGPoint(x: r.maxX, y: r.minY)),
            (.right, CGPoint(x: r.maxX, y: r.midY)),
            (.bottomRight, CGPoint(x: r.maxX, y: r.maxY)),
            (.bottom, CGPoint(x: r.midX, y: r.maxY)),
            (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
            (.left, CGPoint(x: r.minX, y: r.midY)),
        ]
    }

    public func handleRects(size: CGFloat = 9) -> [(ScreenshotHandle, CGRect)] {
        handleCenters().map { handle, center in
            (handle, CGRect(
                x: center.x - size / 2,
                y: center.y - size / 2,
                width: size,
                height: size
            ))
        }
    }

    public func hitTestHandle(_ point: CGPoint, tolerance: CGFloat = 5) -> ScreenshotHandle? {
        for (handle, rect) in handleRects() {
            if rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) {
                return handle
            }
        }
        return nil
    }

    public func resized(handle: ScreenshotHandle, to point: CGPoint) -> ScreenshotSelection {
        var minX = rect.minX
        var maxX = rect.maxX
        var minY = rect.minY
        var maxY = rect.maxY

        let px = min(max(point.x, bounds.minX), bounds.maxX)
        let py = min(max(point.y, bounds.minY), bounds.maxY)

        if handle.movesLeftEdge {
            minX = min(max(px, bounds.minX), maxX - Self.minSize)
        }
        if handle.movesRightEdge {
            maxX = max(min(px, bounds.maxX), minX + Self.minSize)
        }
        if handle.movesTopEdge {
            minY = min(max(py, bounds.minY), maxY - Self.minSize)
        }
        if handle.movesBottomEdge {
            maxY = max(min(py, bounds.maxY), minY + Self.minSize)
        }

        return ScreenshotSelection(
            rect: CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY),
            bounds: bounds
        )
    }

    public func moved(by delta: CGSize) -> ScreenshotSelection {
        var moved = rect.offsetBy(dx: delta.width, dy: delta.height)
        let maxX = max(bounds.minX, bounds.maxX - moved.width)
        let maxY = max(bounds.minY, bounds.maxY - moved.height)
        moved.origin.x = min(max(moved.origin.x, bounds.minX), maxX)
        moved.origin.y = min(max(moved.origin.y, bounds.minY), maxY)
        return ScreenshotSelection(rect: moved, bounds: bounds)
    }

    private static func clamp(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        let intersection = rect.intersection(bounds)
        if intersection.isNull || intersection.isEmpty {
            return CGRect(x: bounds.midX, y: bounds.midY, width: 0, height: 0)
        }
        return intersection
    }
}
