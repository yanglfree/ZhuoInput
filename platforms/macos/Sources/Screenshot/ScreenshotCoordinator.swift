import AppKit
import Observation
import UniformTypeIdentifiers

extension Notification.Name {
    /// Posted after the screenshot section of the configuration was persisted.
    static let zhuoScreenshotConfigDidChange = Notification.Name("ZhuoScreenshotConfigDidChange")
}

/// Global entry point for the WeChat-style screenshot feature.
///
/// Responsibilities:
/// - owns the Carbon global hotkey and its fallback when another app owns the chord;
/// - checks / requests Screen Recording permission;
/// - captures every display, presents the overlays and dispatches the result to the
///   clipboard or to an `NSSavePanel`;
/// - restores the previously focused app afterwards.
@MainActor
@Observable
public final class ScreenshotCoordinator {
    public static let shared = ScreenshotCoordinator()

    public private(set) var isCapturing = false
    public private(set) var effectiveShortcut: ScreenshotShortcut?
    public private(set) var registrationWarning: String?
    public private(set) var permissionGranted = false
    public private(set) var hasCheckedPermission = false

    private var hotKey: ScreenshotHotKey?
    private var session: ScreenshotSession?
    private var configObserver: NSObjectProtocol?
    private var appliedShortcut: ScreenshotShortcut?
    private var appliedEnabled: Bool?
    private var previousApp: NSRunningApplication?

    private init() {}

    // MARK: - Lifecycle

    public func start() {
        reloadHotKey()

        guard configObserver == nil else { return }
        configObserver = NotificationCenter.default.addObserver(
            forName: .zhuoScreenshotConfigDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reloadHotKeyIfNeeded()
            }
        }
    }

    public func stop() {
        hotKey?.unregister()
        hotKey = nil
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
        configObserver = nil
        session?.finish(.cancelled)
        session = nil
    }

    public func refreshPermission() {
        hasCheckedPermission = true
        permissionGranted = ScreenshotPermission.isGranted
    }

    public var effectiveShortcutDisplay: String {
        effectiveShortcut?.displayString ?? "未生效"
    }

    // MARK: - Hotkey

    public func reloadHotKey() {
        let config = ZhuoEngineBridge.shared.preferences?.config ?? ZhuoAppConfig()
        applyHotKey(enabled: config.screenshot_enabled, shortcut: config.screenshot_shortcut)
    }

    private func reloadHotKeyIfNeeded() {
        let config = ZhuoEngineBridge.shared.preferences?.config ?? ZhuoAppConfig()
        guard config.screenshot_enabled != appliedEnabled || config.screenshot_shortcut != appliedShortcut else {
            return
        }
        applyHotKey(enabled: config.screenshot_enabled, shortcut: config.screenshot_shortcut)
    }

    private func applyHotKey(enabled: Bool, shortcut: ScreenshotShortcut) {
        hotKey?.unregister()
        hotKey = nil
        effectiveShortcut = nil
        registrationWarning = nil
        appliedEnabled = enabled
        appliedShortcut = shortcut

        guard enabled else { return }

        if let registered = ScreenshotHotKey.register(shortcut, handler: { [weak self] in
            self?.beginCapture()
        }) {
            hotKey = registered
            effectiveShortcut = shortcut
            return
        }

        // Only the untouched default may silently fall back; an explicit user choice is
        // reported instead of being replaced behind their back.
        if shortcut == .default {
            for candidate in ScreenshotShortcut.fallbackCandidates(excluding: shortcut) {
                if let registered = ScreenshotHotKey.register(candidate, handler: { [weak self] in
                    self?.beginCapture()
                }) {
                    hotKey = registered
                    effectiveShortcut = candidate
                    registrationWarning = "快捷键 \(shortcut.displayString) 已被其他应用占用，暂用 \(candidate.displayString)。"
                    StatusHUDPanel.shared.showToast(registrationWarning ?? "", duration: 2.6)
                    return
                }
            }
        }

        registrationWarning = "快捷键 \(shortcut.displayString) 注册失败，可能已被其他应用占用，请在偏好设置中更换。"
    }

    // MARK: - Capture flow

    public func beginCapture() {
        guard session == nil, !isCapturing else { return }
        let enabled = ZhuoEngineBridge.shared.preferences?.config.screenshot_enabled ?? true
        guard enabled else {
            StatusHUDPanel.shared.showToast("截图功能已在偏好设置中关闭", duration: 1.6)
            return
        }
        refreshPermission()
        guard permissionGranted else {
            requestPermissionThenRetry()
            return
        }

        let config = ZhuoEngineBridge.shared.preferences?.config ?? ZhuoAppConfig()
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        isCapturing = true
        hideOwnPanels()

        Task { @MainActor in
            // Give the candidate bar / HUD one runloop turn to disappear before capture.
            try? await Task.sleep(nanoseconds: 140_000_000)

            var captures: [(screen: NSScreen, captured: CapturedScreen)] = []
            do {
                for screen in screens {
                    let captured = try await ScreenshotCaptureService.capture(screen: screen)
                    captures.append((screen, captured))
                }
            } catch {
                self.isCapturing = false
                self.presentCaptureError(error)
                return
            }

            guard !captures.isEmpty else {
                self.isCapturing = false
                return
            }

            self.previousApp = NSWorkspace.shared.frontmostApplication
            NSApp.activate(ignoringOtherApps: true)

            let session = ScreenshotSession(
                captures: captures,
                config: config,
                onInkChange: { color, width in
                    guard let prefs = ZhuoEngineBridge.shared.preferences else { return }
                    prefs.config.screenshot_ink_color = color.hex
                    prefs.config.screenshot_ink_width = Double(width)
                    prefs.saveAndSyncConfig()
                }
            ) { [weak coordinator = self] result in
                coordinator?.handle(result)
            }
            self.session = session
            session.show()
        }
    }

    private func handle(_ result: ScreenshotSession.Result) {
        session = nil
        let config = ZhuoEngineBridge.shared.preferences?.config

        switch result {
        case .cancelled:
            isCapturing = false
            restorePreviousApp()

        case .copied(let image):
            isCapturing = false
            copyToPasteboard(image)
            if config?.screenshot_play_sound ?? true {
                playCaptureSound()
            }
            StatusHUDPanel.shared.showToast("截图已复制到剪贴板", duration: 1.6)
            restorePreviousApp()

        case .save(let image):
            // Keep `isCapturing` set while the save panel is up so a second hotkey press
            // cannot open a nested capture over it.
            presentSavePanel(image)
        }
    }

    private func playCaptureSound() {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        if let sound = NSSound(contentsOfFile: path, byReference: true) {
            sound.play()
        } else {
            NSSound(named: NSSound.Name("Tink"))?.play()
        }
    }

    private func hideOwnPanels() {
        ZhuoCandidatePanel.shared.hide()
        StatusHUDPanel.shared.hide()
    }

    private func restorePreviousApp() {
        guard let app = previousApp else { return }
        previousApp = nil
        guard app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        app.activate()
    }

    // MARK: - Output

    private func copyToPasteboard(_ image: CGImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let png = ScreenshotComposer.pngData(from: image) {
            pasteboard.setData(png, forType: .png)
        }
        if let tiff = ScreenshotComposer.tiffData(from: image) {
            pasteboard.setData(tiff, forType: .tiff)
        }
    }

    private func presentSavePanel(_ image: CGImage) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = Self.defaultFileName()
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)

        panel.begin { [weak self] response in
            MainActor.assumeIsolated {
                if response == .OK, let url = panel.url,
                   let data = ScreenshotComposer.pngData(from: image)
                {
                    do {
                        try data.write(to: url, options: .atomic)
                        StatusHUDPanel.shared.showToast("已保存 \(url.lastPathComponent)", duration: 1.8)
                    } catch {
                        StatusHUDPanel.shared.showToast("保存失败：\(error.localizedDescription)", duration: 2.4)
                    }
                }
                self?.isCapturing = false
                self?.restorePreviousApp()
            }
        }
    }

    private static func defaultFileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "ZhuoShot_\(formatter.string(from: Date())).png"
    }

    // MARK: - Alerts

    /// First use triggers the system TCC prompt; if the user grants it on the spot we
    /// continue with the capture instead of showing the explanatory alert.
    private func requestPermissionThenRetry() {
        NSApp.activate(ignoringOtherApps: true)
        if ScreenshotPermission.request() {
            refreshPermission()
            if permissionGranted {
                beginCapture()
                return
            }
        }
        presentPermissionAlert()
    }

    private func presentPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "需要“屏幕录制”权限"
        alert.informativeText = """
        卓输入法截图需要“屏幕录制”权限，只在你按下截图快捷键时截取屏幕；截图全程在本地处理，不会上传。

        请在“系统设置 → 隐私与安全性 → 屏幕录制”中勾选“卓输入法”。授权后如果仍无法截图，请退出并重新打开输入法。
        """
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            ScreenshotPermission.openSystemSettings()
        }
    }

    private func presentCaptureError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        if let captureError = error as? ScreenshotCaptureError, case .permissionDenied = captureError {
            presentPermissionAlert()
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "截图失败"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
