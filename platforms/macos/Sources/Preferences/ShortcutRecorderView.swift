import AppKit
import SwiftUI

/// Click, then press the desired chord. Requires at least one of ⌘/⌥/⌃.
@MainActor
public final class ShortcutRecorderNSView: NSView {
    public var shortcut: ScreenshotShortcut = .default {
        didSet {
            guard shortcut != oldValue else { return }
            needsDisplay = true
        }
    }

    public var onChange: ((ScreenshotShortcut) -> Void)?

    private var isRecording = false

    public override var isFlipped: Bool { true }

    public override var acceptsFirstResponder: Bool { true }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: 150, height: 26)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        let accent = NSColor.controlAccentColor

        if isRecording {
            accent.withAlphaComponent(0.12).setFill()
        } else {
            NSColor.controlBackgroundColor.setFill()
        }
        path.fill()

        if isRecording {
            accent.setStroke()
            path.lineWidth = 1.5
        } else {
            NSColor.separatorColor.setStroke()
            path.lineWidth = 1
        }
        path.stroke()

        let text = isRecording ? "按下快捷键…" : shortcut.displayString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: isRecording ? accent : NSColor.labelColor,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(
            at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
            withAttributes: attributes
        )
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isRecording = true
        needsDisplay = true
    }

    public override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }

        if event.keyCode == 53 { // Esc
            isRecording = false
            needsDisplay = true
            window?.makeFirstResponder(nil)
            return
        }

        guard let candidate = ScreenshotShortcut(event: event), candidate.isValid else {
            NSSound.beep()
            return
        }

        shortcut = candidate
        onChange?(candidate)
        isRecording = false
        needsDisplay = true
        window?.makeFirstResponder(nil)
    }

    public override func resignFirstResponder() -> Bool {
        isRecording = false
        needsDisplay = true
        return super.resignFirstResponder()
    }
}

public struct ShortcutRecorderView: NSViewRepresentable {
    @Binding private var shortcut: ScreenshotShortcut

    public init(shortcut: Binding<ScreenshotShortcut>) {
        self._shortcut = shortcut
    }

    public func makeNSView(context: Context) -> ShortcutRecorderNSView {
        let view = ShortcutRecorderNSView()
        view.shortcut = shortcut
        view.onChange = { newValue in
            shortcut = newValue
        }
        return view
    }

    public func updateNSView(_ nsView: ShortcutRecorderNSView, context: Context) {
        if nsView.shortcut != shortcut {
            nsView.shortcut = shortcut
        }
    }
}
