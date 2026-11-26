import AppKit

@MainActor
public protocol ScreenshotCanvasDelegate: AnyObject {
    func screenshotCanvasSelectionDidChange(_ canvas: ScreenshotCanvasView)
    /// Enter, double-click and the toolbar checkmark: copy or save per user preference.
    func screenshotCanvasRequestPrimary(_ canvas: ScreenshotCanvasView)
    func screenshotCanvasRequestCopy(_ canvas: ScreenshotCanvasView)
    func screenshotCanvasRequestSave(_ canvas: ScreenshotCanvasView)
    func screenshotCanvasRequestCancel(_ canvas: ScreenshotCanvasView)
}

/// Full-screen canvas that renders the captured frame, the dimming mask, the selection
/// chrome and all annotations, and translates mouse/keyboard input into edits.
@MainActor
public final class ScreenshotCanvasView: NSView, NSTextFieldDelegate {
    public weak var delegate: ScreenshotCanvasDelegate?

    public let screen: NSScreen
    public private(set) var captured: CapturedScreen?
    public let state: ScreenshotEditorState
    public let document = ScreenshotDocument()

    public private(set) var selection: ScreenshotSelection?
    public var highlightWindows: Bool

    private var screenImage: NSImage?
    private var cachedPixelatedImage: NSImage?
    private let crosshairView = ScreenshotCrosshairView(frame: .zero)

    private var windowCandidates: [ScreenshotWindowCandidate] = []
    private var hoveredWindow: ScreenshotWindowCandidate?
    private var currentAnnotation: ScreenshotAnnotation?
    private var dragMode: DragMode = .none
    private var dragStart: CGPoint = .zero
    private var selectionAtDragStart: ScreenshotSelection?
    private var mousePoint: CGPoint = .zero
    private var hasDragged = false
    private var textField: NSTextField?
    private var textEditOrigin: CGPoint = .zero

    private enum DragMode: Equatable {
        case none
        case creating
        case moving
        case resizing(ScreenshotHandle)
        case annotating
    }

    public init(screen: NSScreen, captured: CapturedScreen, state: ScreenshotEditorState, highlightWindows: Bool) {
        self.screen = screen
        self.captured = captured
        self.state = state
        self.highlightWindows = highlightWindows
        self.screenImage = NSImage(cgImage: captured.image, size: captured.pointSize)
        self.cachedPixelatedImage = nil
        super.init(frame: NSRect(origin: .zero, size: captured.pointSize))

        wantsLayer = true
        crosshairView.autoresizingMask = [.width, .height]
        crosshairView.frame = bounds
        crosshairView.isHidden = true
        addSubview(crosshairView)

        document.onChange = { [weak self] in
            guard let self else { return }
            self.state.canUndo = self.document.canUndo
            self.needsDisplay = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    /// Release high-resolution frame buffers and annotation state promptly on overlay teardown.
    public func releaseResources() {
        textField?.removeFromSuperview()
        textField = nil
        crosshairView.removeFromSuperview()
        document.onChange = nil
        document.removeAll()
        currentAnnotation = nil
        selection = nil
        windowCandidates.removeAll()
        hoveredWindow = nil
        screenImage = nil
        cachedPixelatedImage = nil
        captured = nil
        delegate = nil
        layer?.contents = nil
        layer?.sublayers?.forEach { $0.contents = nil }
        wantsLayer = false
    }

    private func ensurePixelatedImage() -> NSImage? {
        if let cachedPixelatedImage {
            return cachedPixelatedImage
        }
        guard let captured else { return nil }
        let generated = ScreenshotComposer.pixelatedImage(from: captured.image, pointSize: captured.pointSize)
        cachedPixelatedImage = generated
        return generated
    }

    public override var isFlipped: Bool { true }

    public override var acceptsFirstResponder: Bool { true }

    /// The first click on an overlay of a secondary display must start a selection
    /// immediately instead of only focusing the window.
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func becomeFirstResponder() -> Bool {
        true
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        window?.makeFirstResponder(self)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    // MARK: - Public API

    public func focus() {
        window?.makeFirstResponder(self)
    }

    public func showCrosshair(at point: CGPoint) {
        mousePoint = point
        crosshairView.point = point
        crosshairView.isHidden = selection != nil
    }

    public func setTool(_ tool: ScreenshotTool) {
        state.tool = tool
        commitActiveTextEditor()
        updateCursor(for: mousePoint)
        needsDisplay = true
    }

    public func setColor(_ index: Int) {
        state.colorIndex = index
    }

    public func setLineWidth(_ index: Int) {
        state.lineWidthIndex = index
    }

    public func performUndo() {
        if document.undo() {
            state.canUndo = document.canUndo
            needsDisplay = true
        }
    }

    public func clearSelection() {
        guard selection != nil else { return }
        selection = nil
        state.hasSelection = false
        document.removeAll()
        currentAnnotation = nil
        state.canUndo = false
        notifySelectionChanged()
        needsDisplay = true
    }

    public func renderedImage() -> CGImage? {
        guard let selection, selection.isValid, let captured else { return nil }
        let needsMosaic = document.annotations.contains(where: { $0.tool == .mosaic })
        let pixelated = needsMosaic ? ensurePixelatedImage() : cachedPixelatedImage
        return ScreenshotComposer.compose(
            captured: captured.image,
            screenSize: bounds.size,
            selection: selection.rect,
            annotations: document.annotations,
            scale: captured.scale,
            pixelated: pixelated
        )
    }

    public var selectionRect: CGRect? {
        guard let selection, selection.isValid else { return nil }
        return selection.rect
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current, let screenImage else { return }
        context.imageInterpolation = .high

        let fullRect = bounds
        screenImage.draw(
            in: fullRect,
            from: .zero,
            operation: .copy,
            fraction: 1,
            respectFlipped: true,
            hints: [NSImageRep.HintKey.interpolation: NSImageInterpolation.high.rawValue]
        )

        NSColor.black.withAlphaComponent(0.46).setFill()
        fullRect.fill()

        if let liveRect = liveSelectionRect {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: liveRect).addClip()
            screenImage.draw(
                in: fullRect,
                from: .zero,
                operation: .copy,
                fraction: 1,
                respectFlipped: true,
                hints: [NSImageRep.HintKey.interpolation: NSImageInterpolation.high.rawValue]
            )
            let needsMosaic = document.annotations.contains(where: { $0.tool == .mosaic })
                || currentAnnotation?.tool == .mosaic
            let pixelated = needsMosaic ? ensurePixelatedImage() : nil
            for annotation in document.annotations {
                annotation.draw(in: fullRect, pixelated: pixelated)
            }
            currentAnnotation?.draw(in: fullRect, pixelated: pixelated)
            NSGraphicsContext.restoreGraphicsState()

            drawSelectionChrome(rect: liveRect, showHandles: selection != nil)
            drawSizeBadge(for: liveRect)
        } else {
            drawWindowHighlight()
        }
    }

    private var liveSelectionRect: CGRect? {
        if dragMode == .creating {
            let rect = CGRect(
                x: min(dragStart.x, mousePoint.x),
                y: min(dragStart.y, mousePoint.y),
                width: abs(mousePoint.x - dragStart.x),
                height: abs(mousePoint.y - dragStart.y)
            ).intersection(bounds)
            return rect.isNull || rect.isEmpty ? nil : rect
        }
        if let selection, selection.isValid {
            return selection.rect
        }
        return nil
    }

    private func drawSelectionChrome(rect: CGRect, showHandles: Bool) {
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()

        guard showHandles, let selection else { return }
        for (_, handleRect) in selection.handleRects() {
            let dot = NSBezierPath(ovalIn: handleRect)
            NSColor.white.setFill()
            dot.fill()
            NSColor.controlAccentColor.setStroke()
            dot.lineWidth = 1.5
            dot.stroke()
        }
    }

    private func drawSizeBadge(for rect: CGRect) {
        let text = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let badgeSize = CGSize(width: textSize.width + 12, height: textSize.height + 6)

        var origin = CGPoint(x: rect.minX, y: rect.minY - badgeSize.height - 6)
        if origin.y < 4 {
            origin.y = rect.minY + 6
        }
        if origin.x + badgeSize.width > bounds.maxX - 4 {
            origin.x = bounds.maxX - badgeSize.width - 4
        }

        let badgeRect = CGRect(origin: origin, size: badgeSize)
        let path = NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4)
        NSColor.black.withAlphaComponent(0.72).setFill()
        path.fill()
        (text as NSString).draw(
            at: CGPoint(x: badgeRect.minX + 6, y: badgeRect.minY + 3),
            withAttributes: attributes
        )
    }

    private func drawWindowHighlight() {
        guard highlightWindows, let window = hoveredWindow, let screenImage else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: window.rect).addClip()
        screenImage.draw(
            in: bounds,
            from: .zero,
            operation: .copy,
            fraction: 1,
            respectFlipped: true,
            hints: [NSImageRep.HintKey.interpolation: NSImageInterpolation.high.rawValue]
        )
        NSGraphicsContext.restoreGraphicsState()

        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: window.rect.insetBy(dx: 0.75, dy: 0.75))
        border.lineWidth = 1.5
        border.stroke()
    }

    // MARK: - Mouse

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        mousePoint = point
        hasDragged = false
        dragStart = point

        if textField != nil {
            commitActiveTextEditor()
            return
        }

        if event.clickCount == 2, state.tool != .text, let selection, selection.rect.contains(point) {
            delegate?.screenshotCanvasRequestPrimary(self)
            return
        }

        // Refresh the hovered window even if no mouseMoved event arrived first, so a
        // single click can select the window under the cursor.
        if highlightWindows {
            updateHoveredWindow(at: point)
        }

        guard let selection, selection.isValid else {
            beginCreatingSelection()
            return
        }

        if state.tool == .text, selection.rect.contains(point) {
            beginTextEditing(at: point)
            return
        }

        if let handle = selection.hitTestHandle(point) {
            dragMode = .resizing(handle)
            selectionAtDragStart = selection
            return
        }

        if selection.rect.contains(point) {
            if state.tool == .select {
                dragMode = .moving
                selectionAtDragStart = selection
            } else {
                dragMode = .annotating
                currentAnnotation = ScreenshotAnnotation(
                    tool: state.tool,
                    points: [clamp(point, to: selection.rect)],
                    color: state.color,
                    lineWidth: state.lineWidth
                )
                needsDisplay = true
            }
            return
        }

        beginCreatingSelection()
    }

    private func beginCreatingSelection() {
        selection = nil
        state.hasSelection = false
        document.removeAll()
        currentAnnotation = nil
        state.canUndo = false
        dragMode = .creating
        selectionAtDragStart = nil
        crosshairView.isHidden = false
        notifySelectionChanged()
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        mousePoint = point
        if hypot(point.x - dragStart.x, point.y - dragStart.y) > 2 {
            hasDragged = true
        }

        switch dragMode {
        case .creating:
            crosshairView.isHidden = true
            needsDisplay = true
        case .moving:
            guard let start = selectionAtDragStart else { return }
            let delta = CGSize(width: point.x - dragStart.x, height: point.y - dragStart.y)
            selection = start.moved(by: delta)
            notifySelectionChanged()
            needsDisplay = true
        case .resizing(let handle):
            guard let start = selectionAtDragStart else { return }
            selection = start.resized(handle: handle, to: point)
            notifySelectionChanged()
            needsDisplay = true
        case .annotating:
            guard let selection, var annotation = currentAnnotation else { return }
            let clamped = clamp(point, to: selection.rect)
            switch annotation.tool {
            case .pen, .mosaic:
                if let last = annotation.points.last,
                   hypot(clamped.x - last.x, clamped.y - last.y) >= 1.5
                {
                    annotation.points.append(clamped)
                }
            default:
                if annotation.points.count >= 2 {
                    annotation.points[1] = clamped
                } else {
                    annotation.points.append(clamped)
                }
            }
            currentAnnotation = annotation
            needsDisplay = true
        case .none:
            break
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        mousePoint = point

        switch dragMode {
        case .creating:
            if hasDragged, let rect = liveSelectionRect, rect.width >= ScreenshotSelection.minSize, rect.height >= ScreenshotSelection.minSize {
                selection = ScreenshotSelection(rect: rect, bounds: bounds)
                state.hasSelection = true
            } else if !hasDragged, let hoveredWindow {
                selection = ScreenshotSelection(rect: hoveredWindow.rect, bounds: bounds)
                state.hasSelection = true
            }
            crosshairView.isHidden = selection != nil
            notifySelectionChanged()
        case .moving, .resizing:
            notifySelectionChanged()
        case .annotating:
            if let annotation = currentAnnotation, annotation.isRenderable {
                document.add(annotation)
            }
            currentAnnotation = nil
            state.canUndo = document.canUndo
            notifySelectionChanged()
        case .none:
            break
        }

        dragMode = .none
        selectionAtDragStart = nil
        needsDisplay = true
    }

    public override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let menu = NSMenu(title: "截图")
        if let selection, selection.rect.contains(point) {
            menu.addItem(withTitle: "复制到剪贴板", action: #selector(menuCopy), keyEquivalent: "").target = self
            menu.addItem(withTitle: "保存为 PNG…", action: #selector(menuSave), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "取消截图", action: #selector(menuCancel), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: point, in: self)
    }

    @objc private func menuCopy() {
        delegate?.screenshotCanvasRequestCopy(self)
    }

    @objc private func menuSave() {
        delegate?.screenshotCanvasRequestSave(self)
    }

    @objc private func menuCancel() {
        delegate?.screenshotCanvasRequestCancel(self)
    }

    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        mousePoint = point

        if let selection, selection.isValid {
            crosshairView.isHidden = true
            updateCursor(for: point)
        } else {
            crosshairView.isHidden = false
            crosshairView.point = point
            updateHoveredWindow(at: point)
            NSCursor.crosshair.set()
        }
    }

    public override func mouseExited(with event: NSEvent) {
        crosshairView.isHidden = true
        hoveredWindow = nil
        needsDisplay = true
    }

    private func updateHoveredWindow(at point: CGPoint) {
        guard highlightWindows else { return }
        if windowCandidates.isEmpty {
            windowCandidates = ScreenshotWindowEnumerator.candidates(
                for: screen,
                excludingPID: ProcessInfo.processInfo.processIdentifier
            )
        }
        let candidate = ScreenshotWindowEnumerator.candidate(at: point, in: windowCandidates)
        if candidate != hoveredWindow {
            hoveredWindow = candidate
            needsDisplay = true
        }
    }

    private func updateCursor(for point: CGPoint) {
        guard let selection, selection.isValid else {
            NSCursor.crosshair.set()
            return
        }
        if let handle = selection.hitTestHandle(point) {
            cursor(for: handle).set()
        } else if selection.rect.contains(point) {
            if state.tool == .select {
                NSCursor.openHand.set()
            } else {
                NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }

    private func cursor(for handle: ScreenshotHandle) -> NSCursor {
        switch handle {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        default:
            return .crosshair
        }
    }

    private func clamp(_ point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }

    private func notifySelectionChanged() {
        state.hasSelection = selection?.isValid ?? false
        delegate?.screenshotCanvasSelectionDidChange(self)
    }

    // MARK: - Keyboard

    public override func keyDown(with event: NSEvent) {
        guard handleKey(event) else {
            super.keyDown(with: event)
            return
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "s":
                delegate?.screenshotCanvasRequestSave(self)
                return true
            case "c":
                delegate?.screenshotCanvasRequestCopy(self)
                return true
            case "z":
                performUndo()
                return true
            default:
                return false
            }
        }

        switch event.keyCode {
        case 53: // Esc
            delegate?.screenshotCanvasRequestCancel(self)
            return true
        case 36, 76: // Return / keypad Enter
            if state.hasSelection {
                delegate?.screenshotCanvasRequestPrimary(self)
                return true
            }
            return false
        case 51, 117: // Delete / Forward Delete clears annotations
            guard state.hasSelection else { return false }
            document.removeAll()
            state.canUndo = false
            needsDisplay = true
            return true
        case 123:
            return nudge(dx: -1, dy: 0, event: event)
        case 124:
            return nudge(dx: 1, dy: 0, event: event)
        case 125:
            return nudge(dx: 0, dy: 1, event: event)
        case 126:
            return nudge(dx: 0, dy: -1, event: event)
        default:
            break
        }

        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v": setTool(.select); return true
        case "r": setTool(.rectangle); return true
        case "o": setTool(.ellipse); return true
        case "a": setTool(.arrow); return true
        case "p": setTool(.pen); return true
        case "m": setTool(.mosaic); return true
        case "t": setTool(.text); return true
        default: return false
        }
    }

    private func nudge(dx: CGFloat, dy: CGFloat, event: NSEvent) -> Bool {
        guard let selection else { return false }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        self.selection = selection.moved(by: CGSize(width: dx * step, height: dy * step))
        notifySelectionChanged()
        needsDisplay = true
        return true
    }

    // MARK: - Text annotation

    private func beginTextEditing(at point: CGPoint) {
        commitActiveTextEditor()
        let field = NSTextField(frame: NSRect(x: point.x, y: point.y, width: 220, height: 26))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        field.textColor = state.color.nsColor
        field.placeholderString = "输入文字"
        field.delegate = self
        field.target = self
        field.action = #selector(textFieldAction(_:))
        addSubview(field)
        textEditOrigin = point
        textField = field
        state.isEditingText = true
        crosshairView.isHidden = true
        window?.makeFirstResponder(field)
    }

    @objc private func textFieldAction(_ sender: NSTextField) {
        commitTextEditing(sender)
    }

    public func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = textField else { return }
        commitTextEditing(field)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelTextEditing()
            return true
        }
        return false
    }

    private func commitActiveTextEditor() {
        guard let field = textField else { return }
        commitTextEditing(field)
    }

    private func commitTextEditing(_ field: NSTextField) {
        guard field === textField else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = textEditOrigin
        field.removeFromSuperview()
        textField = nil
        state.isEditingText = false
        if !text.isEmpty, let selection, selection.rect.contains(origin) {
            document.add(
                ScreenshotAnnotation(
                    tool: .text,
                    points: [origin],
                    color: state.color,
                    lineWidth: state.lineWidth,
                    text: text
                )
            )
            state.canUndo = document.canUndo
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func cancelTextEditing() {
        guard let field = textField else { return }
        field.removeFromSuperview()
        textField = nil
        state.isEditingText = false
        window?.makeFirstResponder(self)
        needsDisplay = true
    }
}

/// A transparent crosshair overlay. It never participates in hit testing so the canvas
/// keeps receiving the mouse events that drive the selection.
private final class ScreenshotCrosshairView: NSView {
    var point: CGPoint = .zero {
        didSet {
            if point != oldValue { needsDisplay = true }
        }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !isHidden else { return }

        let shadow = NSBezierPath()
        shadow.lineWidth = 2
        shadow.move(to: CGPoint(x: 0, y: point.y))
        shadow.line(to: CGPoint(x: bounds.maxX, y: point.y))
        shadow.move(to: CGPoint(x: point.x, y: 0))
        shadow.line(to: CGPoint(x: point.x, y: bounds.maxY))
        NSColor.black.withAlphaComponent(0.35).setStroke()
        shadow.stroke()

        let line = NSBezierPath()
        line.lineWidth = 0.75
        line.move(to: CGPoint(x: 0, y: point.y))
        line.line(to: CGPoint(x: bounds.maxX, y: point.y))
        line.move(to: CGPoint(x: point.x, y: 0))
        line.line(to: CGPoint(x: point.x, y: bounds.maxY))
        NSColor.white.withAlphaComponent(0.85).setStroke()
        line.stroke()
    }
}
