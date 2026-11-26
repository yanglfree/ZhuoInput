import AppKit
import Observation

/// Shared state between the canvas and the SwiftUI toolbar.
@MainActor
@Observable
public final class ScreenshotEditorState {
    public var tool: ScreenshotTool = .select
    public var colorIndex: Int = 0
    public var lineWidthIndex: Int = 1
    public var canUndo: Bool = false
    public var hasSelection: Bool = false
    public var isEditingText: Bool = false

    public static let lineWidths: [CGFloat] = [2, 4, 7]

    public init() {}

    public var color: ScreenshotColor {
        let palette = ScreenshotColor.palette
        guard palette.indices.contains(colorIndex) else { return palette[0] }
        return palette[colorIndex]
    }

    public var lineWidth: CGFloat {
        let widths = Self.lineWidths
        guard widths.indices.contains(lineWidthIndex) else { return widths[1] }
        return widths[lineWidthIndex]
    }

    public func apply(colorHex: String, lineWidth: Double) {
        colorIndex = ScreenshotColor.paletteIndex(for: ScreenshotColor(hex: colorHex))
        let target = CGFloat(lineWidth)
        let closest = Self.lineWidths.enumerated().min { abs($0.element - target) < abs($1.element - target) }
        if let closest {
            lineWidthIndex = closest.offset
        }
    }
}
