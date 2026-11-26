import AppKit
import SwiftUI

@MainActor
public final class ZhuoCandidatePanel {
    public static let shared = ZhuoCandidatePanel()

    private let panel: NSPanel
    private var hostingView: NSHostingView<CandidateBarView>?
    public private(set) var lastResponse: IMEngineResponse?

    private init() {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = false
        self.panel = p
    }

    public var isVisible: Bool {
        panel.isVisible
    }

    public var currentFrame: NSRect {
        panel.frame
    }

    public func hide() {
        self.lastResponse = nil
        panel.orderOut(nil)
    }

    public func update(
        response: IMEngineResponse,
        caretRect: NSRect,
        onSelectCandidate: @escaping (Int) -> Void,
        onStepPage: @escaping (Bool) -> Void
    ) {
        self.lastResponse = response
        let config = ZhuoEngineBridge.shared.preferences.config
        let view = CandidateBarView(
            response: response,
            orientation: config.candidate_orientation,
            theme: config.candidate_theme,
            fontSize: config.candidate_font_size,
            onSelectCandidate: onSelectCandidate,
            onStepPage: onStepPage
        )

        if let hv = hostingView {
            hv.rootView = view
        } else {
            let hv = NSHostingView(rootView: view)
            panel.contentView = hv
            hostingView = hv
        }

        hostingView?.layoutSubtreeIfNeeded()
        let fitSize = hostingView?.fittingSize ?? NSSize(width: 360, height: 48)
        let targetFrame = Self.computePanelFrame(
            size: fitSize,
            caretRect: caretRect,
            visibleScreenFrame: Self.screenVisibleFrame(near: caretRect.origin)
        )
        panel.setFrame(targetFrame, display: true)
        panel.orderFrontRegardless()
    }

    public static func screenVisibleFrame(near point: NSPoint) -> NSRect {
        if let match = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            return match.visibleFrame
        }
        return NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    public static func computePanelFrame(
        size: NSSize,
        caretRect: NSRect,
        visibleScreenFrame: NSRect
    ) -> NSRect {
        let gap: CGFloat = 6
        var x = caretRect.minX
        var y = caretRect.minY - size.height - gap

        // Flip above caret if clipped at bottom
        if y < visibleScreenFrame.minY {
            y = caretRect.maxY + gap
        }
        if y + size.height > visibleScreenFrame.maxY {
            y = visibleScreenFrame.maxY - size.height - 4
        }
        if x + size.width > visibleScreenFrame.maxX {
            x = visibleScreenFrame.maxX - size.width - 8
        }
        if x < visibleScreenFrame.minX {
            x = visibleScreenFrame.minX + 8
        }
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}

struct CandidateBarView: View {
    let response: IMEngineResponse
    let orientation: CandidateOrientationOption
    let theme: CandidateThemeOption
    let fontSize: Double
    let onSelectCandidate: (Int) -> Void
    let onStepPage: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !response.preeditText.isEmpty {
                HStack(spacing: 8) {
                    Text(response.preeditText)
                        .font(.system(size: max(11, fontSize - 2), weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                    Spacer(minLength: 8)
                    if response.preeditText.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }) {
                        Text("Enter 英文")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(palette.badgeBackground, in: .rect(cornerRadius: 4))
                            .foregroundStyle(palette.secondaryText)
                    }
                    Text(response.isTraditional ? "繁" : "简")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(palette.badgeBackground, in: .rect(cornerRadius: 4))
                        .foregroundStyle(palette.secondaryText)
                }
            }

            if orientation == .horizontal {
                HStack(alignment: .center, spacing: 6) {
                    ForEach(response.candidates) { cand in
                        candidateButton(cand)
                    }
                    if response.totalPages > 1 {
                        pageControls
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(response.candidates) { cand in
                        candidateButton(cand)
                    }
                    if response.totalPages > 1 {
                        HStack {
                            Spacer()
                            pageControls
                        }
                    }
                }
                .frame(minWidth: 180)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            if theme == .systemVibrancy {
                VisualEffectBackground(material: .popover, blendingMode: .behindWindow)
                    .clipShape(.rect(cornerRadius: 10))
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(palette.background)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(palette.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func candidateButton(_ cand: CandidateItem) -> some View {
        let isHighlighted = cand.id == response.highlightedIndex
        Button {
            onSelectCandidate(cand.id)
        } label: {
            HStack(spacing: 4) {
                Text("\(cand.id + 1)")
                    .font(.system(size: max(11, fontSize - 3), weight: .semibold, design: .rounded))
                    .foregroundStyle(isHighlighted ? palette.highlightText.opacity(0.9) : palette.indexText)
                Text(cand.text)
                    .font(.system(size: fontSize, weight: isHighlighted ? .semibold : .regular))
                    .foregroundStyle(isHighlighted ? palette.highlightText : palette.primaryText)
                if !cand.comment.isEmpty {
                    Text(cand.comment)
                        .font(.system(size: max(10, fontSize - 4)))
                        .foregroundStyle(isHighlighted ? palette.highlightText.opacity(0.8) : palette.secondaryText)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .frame(maxWidth: orientation == .vertical ? .infinity : nil, alignment: .leading)
            .background(
                isHighlighted ? palette.highlightFill : Color.clear,
                in: .rect(cornerRadius: 6)
            )
        }
        .buttonStyle(.plain)
    }

    private var pageControls: some View {
        HStack(spacing: 2) {
            Button {
                onStepPage(false)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(!response.hasPrevPage)
            .foregroundStyle(response.hasPrevPage ? palette.primaryText : palette.secondaryText.opacity(0.4))

            Button {
                onStepPage(true)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(!response.hasNextPage)
            .foregroundStyle(response.hasNextPage ? palette.primaryText : palette.secondaryText.opacity(0.4))
        }
        .padding(.leading, 4)
    }

    private var palette: ThemePalette {
        ThemePalette.forTheme(theme)
    }
}

struct ThemePalette {
    let background: Color
    let border: Color
    let primaryText: Color
    let secondaryText: Color
    let indexText: Color
    let highlightFill: Color
    let highlightText: Color
    let badgeBackground: Color

    static func forTheme(_ theme: CandidateThemeOption) -> ThemePalette {
        switch theme {
        case .systemVibrancy:
            return ThemePalette(
                background: Color.clear,
                border: Color.primary.opacity(0.14),
                primaryText: Color.primary,
                secondaryText: Color.secondary,
                indexText: Color.secondary,
                highlightFill: Color.accentColor,
                highlightText: Color.white,
                badgeBackground: Color.primary.opacity(0.08)
            )
        case .sogouBlue:
            return ThemePalette(
                background: Color(red: 0.98, green: 0.99, blue: 1.0),
                border: Color(red: 0.16, green: 0.50, blue: 0.95).opacity(0.35),
                primaryText: Color(red: 0.12, green: 0.15, blue: 0.22),
                secondaryText: Color(red: 0.35, green: 0.45, blue: 0.60),
                indexText: Color(red: 0.16, green: 0.50, blue: 0.95),
                highlightFill: Color(red: 0.16, green: 0.50, blue: 0.95),
                highlightText: Color.white,
                badgeBackground: Color(red: 0.16, green: 0.50, blue: 0.95).opacity(0.12)
            )
        case .inkDark:
            return ThemePalette(
                background: Color(red: 0.11, green: 0.12, blue: 0.15),
                border: Color.white.opacity(0.14),
                primaryText: Color(red: 0.93, green: 0.95, blue: 0.98),
                secondaryText: Color(red: 0.62, green: 0.66, blue: 0.74),
                indexText: Color(red: 0.45, green: 0.72, blue: 1.0),
                highlightFill: Color(red: 0.22, green: 0.48, blue: 0.92),
                highlightText: Color.white,
                badgeBackground: Color.white.opacity(0.1)
            )
        case .warmPaper:
            return ThemePalette(
                background: Color(red: 0.98, green: 0.96, blue: 0.91),
                border: Color(red: 0.62, green: 0.53, blue: 0.40).opacity(0.28),
                primaryText: Color(red: 0.22, green: 0.18, blue: 0.14),
                secondaryText: Color(red: 0.48, green: 0.42, blue: 0.34),
                indexText: Color(red: 0.68, green: 0.38, blue: 0.16),
                highlightFill: Color(red: 0.76, green: 0.41, blue: 0.18),
                highlightText: Color.white,
                badgeBackground: Color(red: 0.62, green: 0.53, blue: 0.40).opacity(0.14)
            )
        }
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
