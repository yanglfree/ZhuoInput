import AppKit
import SwiftUI

@MainActor
public struct ScreenshotToolbarActions {
    public var selectTool: (ScreenshotTool) -> Void
    public var selectColor: (Int) -> Void
    public var selectLineWidth: (Int) -> Void
    public var undo: () -> Void
    public var save: () -> Void
    public var copy: () -> Void
    public var cancel: () -> Void
    /// Enter / double-click / the accent checkmark: copy or save per preference.
    public var primary: () -> Void

    public init(
        selectTool: @escaping (ScreenshotTool) -> Void = { _ in },
        selectColor: @escaping (Int) -> Void = { _ in },
        selectLineWidth: @escaping (Int) -> Void = { _ in },
        undo: @escaping () -> Void = {},
        save: @escaping () -> Void = {},
        copy: @escaping () -> Void = {},
        cancel: @escaping () -> Void = {},
        primary: @escaping () -> Void = {}
    ) {
        self.selectTool = selectTool
        self.selectColor = selectColor
        self.selectLineWidth = selectLineWidth
        self.undo = undo
        self.save = save
        self.copy = copy
        self.cancel = cancel
        self.primary = primary
    }
}

/// A compact dark toolbar that mirrors WeChat's screenshot annotation bar.
public struct ScreenshotToolbarView: View {
    let state: ScreenshotEditorState
    let actions: ScreenshotToolbarActions

    public init(state: ScreenshotEditorState, actions: ScreenshotToolbarActions) {
        self.state = state
        self.actions = actions
    }

    public var body: some View {
        HStack(spacing: 3) {
            ForEach(ScreenshotTool.allCases) { tool in
                toolButton(tool)
            }

            separator

            ForEach(ScreenshotColor.palette.indices, id: \.self) { index in
                colorDot(index)
            }

            separator

            ForEach(ScreenshotEditorState.lineWidths.indices, id: \.self) { index in
                widthDot(index)
            }

            separator

            actionButton(symbol: "arrow.uturn.backward", help: "撤销 (⌘Z)", enabled: state.canUndo) {
                actions.undo()
            }
            actionButton(symbol: "square.and.arrow.down", help: "保存为 PNG (⌘S)") {
                actions.save()
            }
            actionButton(symbol: "doc.on.doc", help: "复制到剪贴板 (⌘C)") {
                actions.copy()
            }
            actionButton(symbol: "xmark", help: "取消 (Esc)") {
                actions.cancel()
            }
            primaryButton
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: NSColor(calibratedWhite: 0.10, alpha: 0.94)))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 3)
    }

    private func toolButton(_ tool: ScreenshotTool) -> some View {
        let selected = state.tool == tool
        return Button {
            actions.selectTool(tool)
        } label: {
            Image(systemName: tool.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.82))
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(selected ? Color.accentColor : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(tool.displayName)
    }

    private func colorDot(_ index: Int) -> some View {
        let color = ScreenshotColor.palette[index]
        let selected = state.colorIndex == index
        return Button {
            actions.selectColor(index)
        } label: {
            Circle()
                .fill(Color(nsColor: color.nsColor))
                .frame(width: 12, height: 12)
                .overlay(
                    Circle().strokeBorder(Color.white, lineWidth: selected ? 2 : 0)
                )
                .overlay(
                    Circle().strokeBorder(Color.black.opacity(0.22), lineWidth: 0.5)
                )
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(selected ? Color.white.opacity(0.16) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("标注颜色")
    }

    private func widthDot(_ index: Int) -> some View {
        let width = ScreenshotEditorState.lineWidths[index]
        let selected = state.lineWidthIndex == index
        return Button {
            actions.selectLineWidth(index)
        } label: {
            Capsule()
                .fill(Color.white.opacity(0.9))
                .frame(width: 14, height: max(2, width))
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(selected ? Color.white.opacity(0.16) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("线条粗细")
    }

    private func actionButton(
        symbol: String,
        help: String,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(enabled ? 0.85 : 0.3))
                .frame(width: 26, height: 24)
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    private var primaryButton: some View {
        Button {
            actions.primary()
        } label: {
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 30, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.accentColor)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("完成 (Enter)")
    }
}
