import AppKit

/// Toolbar tools. `.select` is the move/resize mode (WeChat's default arrow).
public enum ScreenshotTool: String, CaseIterable, Codable, Identifiable, Sendable {
    case select
    case rectangle
    case ellipse
    case arrow
    case pen
    case mosaic
    case text

    public var id: String { rawValue }

    public var isAnnotation: Bool { self != .select }

    public var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil.tip"
        case .mosaic: return "square.grid.3x3"
        case .text: return "textformat"
        }
    }

    public var displayName: String {
        switch self {
        case .select: return "选择 / 移动 (V)"
        case .rectangle: return "矩形 (R)"
        case .ellipse: return "椭圆 (O)"
        case .arrow: return "箭头 (A)"
        case .pen: return "画笔 (P)"
        case .mosaic: return "马赛克 (M)"
        case .text: return "文字 (T)"
        }
    }
}

/// A Sendable color value used by annotations (NSColor itself is not Sendable).
public struct ScreenshotColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        if cleaned.count == 8 {
            alpha = Double(Int(cleaned.prefix(2), radix: 16) ?? 255) / 255.0
            cleaned = String(cleaned.dropFirst(2))
        } else {
            alpha = 1
        }
        let value = UInt32(cleaned, radix: 16) ?? 0xFF3B30
        red = Double((value >> 16) & 0xFF) / 255.0
        green = Double((value >> 8) & 0xFF) / 255.0
        blue = Double(value & 0xFF) / 255.0
    }

    public var hex: String {
        String(
            format: "%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    public static let red = ScreenshotColor(hex: "FF3B30")
    public static let orange = ScreenshotColor(hex: "FF9500")
    public static let yellow = ScreenshotColor(hex: "FFCC00")
    public static let green = ScreenshotColor(hex: "34C759")
    public static let blue = ScreenshotColor(hex: "0A84FF")
    public static let purple = ScreenshotColor(hex: "BF5AF2")
    public static let black = ScreenshotColor(hex: "1C1C1E")
    public static let white = ScreenshotColor(hex: "FFFFFF")

    /// WeChat-like palette (red first, which is also the default ink).
    public static let palette: [ScreenshotColor] = [
        .red, .orange, .yellow, .green, .blue, .purple, .black, .white,
    ]

    public static func paletteIndex(for color: ScreenshotColor) -> Int {
        palette.firstIndex(of: color) ?? 0
    }
}

/// One drawn annotation. All points are screen-local, top-left origin, point coordinates.
public struct ScreenshotAnnotation: Equatable, Sendable {
    public var tool: ScreenshotTool
    public var points: [CGPoint]
    public var color: ScreenshotColor
    public var lineWidth: CGFloat
    public var text: String?
    public var fontSize: CGFloat

    public init(
        tool: ScreenshotTool,
        points: [CGPoint],
        color: ScreenshotColor,
        lineWidth: CGFloat,
        text: String? = nil,
        fontSize: CGFloat = 16
    ) {
        self.tool = tool
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.text = text
        self.fontSize = fontSize
    }

    public var isRenderable: Bool {
        switch tool {
        case .select:
            return false
        case .rectangle, .ellipse, .arrow:
            guard points.count >= 2 else { return false }
            return abs(points[0].x - points[1].x) > 1 || abs(points[0].y - points[1].y) > 1
        case .pen, .mosaic:
            return points.count >= 2
        case .text:
            return !(text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public var boundingRect: CGRect {
        switch tool {
        case .select:
            return .zero
        case .rectangle, .ellipse, .arrow:
            guard let first = points.first, let last = points.last else { return .zero }
            return CGRect(
                x: min(first.x, last.x),
                y: min(first.y, last.y),
                width: abs(last.x - first.x),
                height: abs(last.y - first.y)
            ).insetBy(dx: -lineWidth * 2, dy: -lineWidth * 2)
        case .pen, .mosaic:
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            let pad = tool == .mosaic ? max(18, lineWidth * 6) : lineWidth * 2
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                .insetBy(dx: -pad, dy: -pad)
        case .text:
            guard let origin = points.first, let text else { return .zero }
            let attrs = Self.textAttributes(color: color, fontSize: fontSize)
            let size = (text as NSString).size(withAttributes: attrs)
            return CGRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
                .insetBy(dx: -4, dy: -4)
        }
    }

    /// Draws into the current (flipped) graphics context. `canvasRect` is the full screen rect.
    public func draw(in canvasRect: CGRect, pixelated: NSImage?) {
        switch tool {
        case .select:
            return
        case .rectangle:
            guard points.count >= 2 else { return }
            let path = NSBezierPath(rect: rect(from: points[0], to: points[1]))
            configureStroke(path)
            path.stroke()
        case .ellipse:
            guard points.count >= 2 else { return }
            let path = NSBezierPath(ovalIn: rect(from: points[0], to: points[1]))
            configureStroke(path)
            path.stroke()
        case .arrow:
            guard points.count >= 2 else { return }
            drawArrow(from: points[0], to: points[1])
        case .pen:
            guard points.count >= 2 else { return }
            let path = polyline()
            configureStroke(path)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        case .mosaic:
            guard points.count >= 2, let pixelated else { return }
            let path = polyline()
            path.lineWidth = max(18, lineWidth * 6)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            pixelated.draw(
                in: canvasRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: [NSImageRep.HintKey.interpolation: NSImageInterpolation.none.rawValue]
            )
            NSGraphicsContext.restoreGraphicsState()
        case .text:
            guard let origin = points.first, let text, !text.isEmpty else { return }
            let attrs = Self.textAttributes(color: color, fontSize: fontSize)
            (text as NSString).draw(at: origin, withAttributes: attrs)
        }
    }

    private func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    private func polyline() -> NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.move(to: points[0])
        for point in points.dropFirst() {
            path.line(to: point)
        }
        return path
    }

    private func configureStroke(_ path: NSBezierPath) {
        path.lineWidth = lineWidth
        color.nsColor.setStroke()
    }

    private func drawArrow(from start: CGPoint, to end: CGPoint) {
        color.nsColor.setStroke()
        color.nsColor.setFill()

        let shaft = NSBezierPath()
        shaft.lineWidth = lineWidth
        shaft.lineCapStyle = .round
        shaft.move(to: start)
        shaft.line(to: end)
        shaft.stroke()

        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = max(12, lineWidth * 4)
        let headAngle = CGFloat.pi / 7
        let left = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let right = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )
        let head = NSBezierPath()
        head.move(to: end)
        head.line(to: left)
        head.line(to: right)
        head.close()
        head.fill()
    }

    static func textAttributes(color: ScreenshotColor, fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color.nsColor,
        ]
    }
}

/// Undo-able annotation stack shared by the canvas and the tests.
public final class ScreenshotDocument {
    public private(set) var annotations: [ScreenshotAnnotation] = []
    public var onChange: (() -> Void)?

    public init() {}

    public var canUndo: Bool { !annotations.isEmpty }

    public func add(_ annotation: ScreenshotAnnotation) {
        guard annotation.isRenderable else { return }
        annotations.append(annotation)
        onChange?()
    }

    @discardableResult
    public func undo() -> Bool {
        guard !annotations.isEmpty else { return false }
        annotations.removeLast()
        onChange?()
        return true
    }

    public func removeAll() {
        guard !annotations.isEmpty else { return }
        annotations.removeAll()
        onChange?()
    }
}
