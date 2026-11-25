import AppKit
import SwiftUI

@MainActor
public final class StatusHUDPanel {
    public static let shared = StatusHUDPanel()

    private let panel: NSPanel
    private var dismissWorkItem: DispatchWorkItem?

    private init() {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 48, height: 32),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        self.panel = p
    }

    public func show(badge: String, near caretRect: NSRect) {
        dismissWorkItem?.cancel()

        let hv = NSHostingView(rootView: StatusHUDView(badge: badge))
        panel.contentView = hv
        hv.layoutSubtreeIfNeeded()
        let size = hv.fittingSize

        let screenFrame = ZhuoCandidatePanel.screenVisibleFrame(near: caretRect.origin)
        var x = caretRect.minX + 4
        var y = caretRect.maxY + 8
        if y + size.height > screenFrame.maxY {
            y = caretRect.minY - size.height - 8
        }
        if x + size.width > screenFrame.maxX {
            x = screenFrame.maxX - size.width - 8
        }
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            self?.panel.orderOut(nil)
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }
}

struct StatusHUDView: View {
    let badge: String

    var body: some View {
        Text(badge)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.accentColor.opacity(0.92), in: .rect(cornerRadius: 8))
    }
}
