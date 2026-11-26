import AppKit
import SwiftUI

/// Borderless, screen-sized panel that hosts one screenshot canvas.
final class ScreenshotOverlayWindow: NSPanel {
    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// One overlay per display: owns the window, the canvas and the floating toolbar.
@MainActor
final class ScreenshotOverlayController: NSObject, ScreenshotCanvasDelegate {
    let screen: NSScreen
    weak var session: ScreenshotSession?

    private let window: ScreenshotOverlayWindow
    private let contentView: NSView
    private let canvas: ScreenshotCanvasView
    private let state = ScreenshotEditorState()
    private var toolbar: NSHostingView<ScreenshotToolbarView>?
    private let primaryAction: ScreenshotAction
    private let onInkChange: (ScreenshotColor, CGFloat) -> Void

    init(
        screen: NSScreen,
        captured: CapturedScreen,
        config: ZhuoAppConfig,
        onInkChange: @escaping (ScreenshotColor, CGFloat) -> Void
    ) {
        self.screen = screen
        self.primaryAction = config.screenshot_action
        self.onInkChange = onInkChange
        self.window = ScreenshotOverlayWindow(screen: screen)
        self.contentView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        self.canvas = ScreenshotCanvasView(
            screen: screen,
            captured: captured,
            state: state,
            highlightWindows: config.screenshot_highlight_windows
        )
        super.init()

        state.apply(colorHex: config.screenshot_ink_color, lineWidth: config.screenshot_ink_width)

        contentView.wantsLayer = true
        contentView.autoresizingMask = [.width, .height]
        window.contentView = contentView

        canvas.frame = contentView.bounds
        canvas.autoresizingMask = [.width, .height]
        canvas.delegate = self
        contentView.addSubview(canvas)
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        canvas.focus()

        let screenPoint = NSEvent.mouseLocation
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        canvas.showCrosshair(at: canvas.convert(windowPoint, from: nil))
    }

    func focus() {
        window.makeKey()
        window.makeFirstResponder(canvas)
        canvas.focus()
    }

    func close() {
        toolbar?.removeFromSuperview()
        toolbar = nil
        canvas.releaseResources()
        canvas.removeFromSuperview()
        contentView.layer?.contents = nil
        contentView.wantsLayer = false
        window.makeFirstResponder(nil)
        window.contentView = nil
        window.orderOut(nil)
        window.close()
        CATransaction.flush()
    }

    func clearSelection() {
        canvas.clearSelection()
        toolbar?.isHidden = true
    }

    var selectionRect: CGRect? { canvas.selectionRect }

    // MARK: - Test hooks (internal)

    var canvasView: ScreenshotCanvasView { canvas }
    var toolbarView: NSView? { toolbar }
    var overlayWindow: NSWindow { window }
    func layoutToolbarForTesting() { layoutToolbar() }

    // MARK: - Toolbar

    private func ensureToolbar() {
        guard toolbar == nil else { return }

        let actions = ScreenshotToolbarActions(
            selectTool: { [weak self] tool in
                self?.canvas.setTool(tool)
                self?.canvas.focus()
            },
            selectColor: { [weak self] index in
                guard let self else { return }
                self.canvas.setColor(index)
                self.onInkChange(self.state.color, self.state.lineWidth)
                self.canvas.focus()
            },
            selectLineWidth: { [weak self] index in
                guard let self else { return }
                self.canvas.setLineWidth(index)
                self.onInkChange(self.state.color, self.state.lineWidth)
                self.canvas.focus()
            },
            undo: { [weak self] in
                self?.canvas.performUndo()
                self?.canvas.focus()
            },
            save: { [weak self] in
                self?.requestSave()
            },
            copy: { [weak self] in
                self?.requestCopy()
            },
            cancel: { [weak self] in
                self?.session?.finish(.cancelled)
            },
            primary: { [weak self] in
                self?.requestPrimary()
            }
        )

        let hosting = NSHostingView(rootView: ScreenshotToolbarView(state: state, actions: actions))
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.isHidden = true
        contentView.addSubview(hosting)
        toolbar = hosting
    }

    private func layoutToolbar() {
        ensureToolbar()
        guard let toolbar, let rect = canvas.selectionRect else {
            toolbar?.isHidden = true
            return
        }

        toolbar.layoutSubtreeIfNeeded()
        let size = toolbar.fittingSize
        guard size.width > 1, size.height > 1 else { return }

        let bounds = contentView.bounds
        let margin: CGFloat = 10
        var x = rect.midX - size.width / 2
        var top = rect.maxY + margin
        if top + size.height > bounds.height {
            top = rect.minY - margin - size.height
        }
        if top < 6 {
            top = min(rect.maxY + margin, bounds.height - size.height - 6)
        }
        x = min(max(x, 6), max(6, bounds.width - size.width - 6))
        top = min(max(top, 6), max(6, bounds.height - size.height - 6))

        toolbar.isHidden = false
        toolbar.frame = NSRect(
            x: x,
            y: bounds.height - top - size.height,
            width: size.width,
            height: size.height
        )
    }

    private func requestPrimary() {
        switch primaryAction {
        case .copyToClipboard:
            requestCopy()
        case .saveToFile:
            requestSave()
        }
    }

    private func requestCopy() {
        guard let image = canvas.renderedImage() else { return }
        session?.finish(.copied(image))
    }

    private func requestSave() {
        guard let image = canvas.renderedImage() else { return }
        session?.finish(.save(image))
    }

    // MARK: - ScreenshotCanvasDelegate

    func screenshotCanvasSelectionDidChange(_ canvas: ScreenshotCanvasView) {
        if canvas.selectionRect != nil {
            session?.overlayDidSelect(self)
        }
        layoutToolbar()
    }

    func screenshotCanvasRequestPrimary(_ canvas: ScreenshotCanvasView) {
        requestPrimary()
    }

    func screenshotCanvasRequestCopy(_ canvas: ScreenshotCanvasView) {
        requestCopy()
    }

    func screenshotCanvasRequestSave(_ canvas: ScreenshotCanvasView) {
        requestSave()
    }

    func screenshotCanvasRequestCancel(_ canvas: ScreenshotCanvasView) {
        session?.finish(.cancelled)
    }
}

/// Drives the whole capture flow: one overlay per display, single-selection arbitration
/// across displays, and a single completion callback.
@MainActor
final class ScreenshotSession {
    enum Result {
        case copied(CGImage)
        case save(CGImage)
        case cancelled
    }

    private var captures: [(screen: NSScreen, captured: CapturedScreen)]
    private let config: ZhuoAppConfig
    private let onInkChange: (ScreenshotColor, CGFloat) -> Void
    private let completion: (Result) -> Void
    private var overlays: [ScreenshotOverlayController] = []
    private var hasFinished = false

    init(
        captures: [(screen: NSScreen, captured: CapturedScreen)],
        config: ZhuoAppConfig,
        onInkChange: @escaping (ScreenshotColor, CGFloat) -> Void,
        completion: @escaping (Result) -> Void
    ) {
        self.captures = captures
        self.config = config
        self.onInkChange = onInkChange
        self.completion = completion
    }

    func show() {
        guard overlays.isEmpty else { return }
        for item in captures {
            let overlay = ScreenshotOverlayController(
                screen: item.screen,
                captured: item.captured,
                config: config,
                onInkChange: onInkChange
            )
            overlay.session = self
            overlays.append(overlay)
        }
        captures.removeAll()
        overlays.forEach { $0.show() }

        let mouseLocation = NSEvent.mouseLocation
        if let active = overlays.first(where: { $0.screen.frame.contains(mouseLocation) }) {
            active.focus()
        }
    }

    func overlayDidSelect(_ overlay: ScreenshotOverlayController) {
        for other in overlays where other !== overlay {
            other.clearSelection()
        }
    }

    func finish(_ result: Result) {
        guard !hasFinished else { return }
        hasFinished = true
        captures.removeAll()
        overlays.forEach { $0.close() }
        overlays.removeAll()
        completion(result)
    }
}
