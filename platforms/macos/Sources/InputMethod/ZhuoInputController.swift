import Cocoa
import CZhuoFFI
import InputMethodKit

public protocol ZhuoTextClient: AnyObject {
    func zhuoInsertText(_ string: String)
    func zhuoSetMarkedText(_ string: String, caretUTF16: Int)
    func zhuoCaretRect() -> NSRect?
    func zhuoBundleIdentifier() -> String
}

private final class IMKTextInputAdapter: ZhuoTextClient {
    let raw: IMKTextInput

    init(_ raw: IMKTextInput) {
        self.raw = raw
    }

    func zhuoInsertText(_ string: String) {
        raw.insertText(string, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
    }

    func zhuoSetMarkedText(_ string: String, caretUTF16: Int) {
        raw.setMarkedText(
            string,
            selectionRange: NSRange(location: caretUTF16, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: NSNotFound)
        )
    }

    func zhuoCaretRect() -> NSRect? {
        var lineRect = NSRect.zero
        _ = raw.attributes(forCharacterIndex: 0, lineHeightRectangle: &lineRect)
        return lineRect.isEmpty ? nil : lineRect
    }

    func zhuoBundleIdentifier() -> String {
        raw.bundleIdentifier() ?? ""
    }
}

private struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
}

extension ZhuoInputController: @unchecked Sendable {}

@objc(ZhuoInputController)
public final class ZhuoInputController: IMKInputController {
    private var sessionPtr: OpaquePointer?
    private weak var currentClientObj: AnyObject?
    private var lastResponse: IMEngineResponse?
    private var hasMarkedText: Bool = false
    private var lastKnownCaretRect: NSRect?

    public override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        super.init(server: server, delegate: delegate, client: inputClient)
        let boxedClient = UncheckedSendable(value: inputClient)
        MainActor.assumeIsolated {
            self.sessionPtr = ZhuoEngineBridge.shared.createSession()
            self.currentClientObj = boxedClient.value as AnyObject?
        }
    }

    deinit {
        if let ptr = sessionPtr {
            zhuo_session_free(ptr)
        }
    }

    public override func recognizedEvents(_ sender: Any!) -> Int {
        Int(
            NSEvent.EventTypeMask.keyDown.rawValue
                | NSEvent.EventTypeMask.flagsChanged.rawValue
                | NSEvent.EventTypeMask.leftMouseDown.rawValue
        )
    }

    public override func activateServer(_ sender: Any!) {
        if !(sender is ZhuoTextClient) {
            super.activateServer(sender)
        }
        let boxedSender = UncheckedSendable(value: sender)
        MainActor.assumeIsolated {
            self.hasMarkedText = false
            self.currentClientObj = boxedSender.value as AnyObject?
            let adapter = self.resolveClient(boxedSender.value)
            let bundleId = adapter?.zhuoBundleIdentifier() ?? ""
            if let resp = ZhuoEngineBridge.shared.activateSession(self.sessionPtr, bundleId: bundleId) {
                self.lastResponse = resp
            }
        }
    }

    public override func deactivateServer(_ sender: Any!) {
        let isTestMock = sender is ZhuoTextClient
        let boxedSender = UncheckedSendable(value: sender)
        MainActor.assumeIsolated {
            let client = self.resolveClient(boxedSender.value) ?? self.resolveClient(self.currentClientObj)
            if let flushed = ZhuoEngineBridge.shared.deactivateSession(self.sessionPtr),
               !flushed.isEmpty
            {
                client?.zhuoInsertText(flushed)
                self.hasMarkedText = false
            } else if self.hasMarkedText {
                client?.zhuoSetMarkedText("", caretUTF16: 0)
                self.hasMarkedText = false
            }
            ZhuoCandidatePanel.shared.hide()
        }
        if !isTestMock {
            super.deactivateServer(sender)
        }
    }

    public override func commitComposition(_ sender: Any!) {
        let boxedSender = UncheckedSendable(value: sender)
        MainActor.assumeIsolated {
            let client = self.resolveClient(boxedSender.value) ?? self.resolveClient(self.currentClientObj)
            if let flushed = ZhuoEngineBridge.shared.deactivateSession(self.sessionPtr),
               !flushed.isEmpty
            {
                client?.zhuoInsertText(flushed)
                self.hasMarkedText = false
            } else if self.hasMarkedText {
                client?.zhuoSetMarkedText("", caretUTF16: 0)
                self.hasMarkedText = false
            }
            ZhuoCandidatePanel.shared.hide()
        }
    }

    public override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event else { return false }
        let boxed = UncheckedSendable(value: (event, sender))
        return MainActor.assumeIsolated {
            let ev = boxed.value.0
            let clientObj = boxed.value.1
            self.currentClientObj = clientObj as AnyObject?
            if ev.type == .leftMouseDown {
                if self.hasMarkedText {
                    let client = self.resolveClient(clientObj)
                    if let flushed = ZhuoEngineBridge.shared.deactivateSession(self.sessionPtr),
                       !flushed.isEmpty
                    {
                        client?.zhuoInsertText(flushed)
                    } else {
                        client?.zhuoSetMarkedText("", caretUTF16: 0)
                    }
                    self.hasMarkedText = false
                }
                ZhuoCandidatePanel.shared.hide()
                return false
            }
            guard let resp = ZhuoEngineBridge.shared.processNSEvent(ev, session: self.sessionPtr) else {
                return false
            }
            self.applyResponse(resp, client: self.resolveClient(clientObj))
            return resp.consumed
        }
    }

    public override func menu() -> NSMenu! {
        struct MenuBox: @unchecked Sendable {
            let menu: NSMenu
        }
        return MainActor.assumeIsolated {
            let menu = NSMenu(title: "卓输入法")
            let isChinese = lastResponse?.isChineseMode ?? true
            let isTrad = lastResponse?.isTraditional ?? false
            let isChPunct = lastResponse?.isChinesePunct ?? true
            let isVertical = ZhuoEngineBridge.shared.preferences.config.candidate_orientation == .vertical

            let modeItem = NSMenuItem(
                title: isChinese ? "切换到英文模式 (Shift)" : "切换到中文模式 (Shift)",
                action: #selector(menuToggleInputMode),
                keyEquivalent: ""
            )
            modeItem.target = self
            menu.addItem(modeItem)

            let charsetItem = NSMenuItem(
                title: isTrad ? "切换为简体中文 (Ctrl+Shift+F)" : "切换为繁体中文 (Ctrl+Shift+F)",
                action: #selector(menuToggleCharset),
                keyEquivalent: ""
            )
            charsetItem.target = self
            menu.addItem(charsetItem)

            let punctItem = NSMenuItem(
                title: isChPunct ? "切换为英文标点 (Ctrl+.)" : "切换为中文标点 (Ctrl+.)",
                action: #selector(menuTogglePunctuation),
                keyEquivalent: ""
            )
            punctItem.target = self
            menu.addItem(punctItem)

            let orientItem = NSMenuItem(
                title: isVertical ? "候选窗：切换为横排" : "候选窗：切换为竖排",
                action: #selector(menuToggleOrientation),
                keyEquivalent: ""
            )
            orientItem.target = self
            menu.addItem(orientItem)

            menu.addItem(NSMenuItem.separator())

            if ZhuoEngineBridge.shared.preferences?.config.screenshot_enabled ?? true {
                let shortcutHint = ScreenshotCoordinator.shared.effectiveShortcut.map { " (\($0.displayString))" } ?? ""
                let shotItem = NSMenuItem(
                    title: "截图\(shortcutHint)",
                    action: #selector(menuScreenshot),
                    keyEquivalent: ""
                )
                shotItem.target = self
                menu.addItem(shotItem)
            }

            menu.addItem(NSMenuItem.separator())

            let importItem = NSMenuItem(
                title: "导入搜狗细胞词库 (.scel) / Rime 词库…",
                action: #selector(menuImportLexicon),
                keyEquivalent: ""
            )
            importItem.target = self
            menu.addItem(importItem)

            let prefsItem = NSMenuItem(
                title: "卓输入法偏好设置…",
                action: #selector(menuOpenPreferences),
                keyEquivalent: ","
            )
            prefsItem.target = self
            menu.addItem(prefsItem)

            return MenuBox(menu: menu)
        }.menu
    }

    @objc private func menuToggleInputMode() {
        MainActor.assumeIsolated {
            if let resp = ZhuoEngineBridge.shared.toggleInputMode(sessionPtr) {
                applyResponse(resp, client: resolveClient(currentClientObj))
            }
        }
    }

    @objc private func menuToggleCharset() {
        MainActor.assumeIsolated {
            if let resp = ZhuoEngineBridge.shared.toggleCharset(sessionPtr) {
                applyResponse(resp, client: resolveClient(currentClientObj))
            }
        }
    }

    @objc private func menuTogglePunctuation() {
        MainActor.assumeIsolated {
            if let resp = ZhuoEngineBridge.shared.togglePunctuation(sessionPtr) {
                applyResponse(resp, client: resolveClient(currentClientObj))
            }
        }
    }

    @objc private func menuToggleOrientation() {
        MainActor.assumeIsolated {
            let prefs = ZhuoEngineBridge.shared.preferences!
            prefs.config.candidate_orientation = prefs.config.candidate_orientation == .horizontal
                ? .vertical
                : .horizontal
            prefs.saveAndSyncConfig()
        }
    }

    @objc private func menuScreenshot() {
        MainActor.assumeIsolated {
            ScreenshotCoordinator.shared.beginCapture()
        }
    }

    @objc private func menuImportLexicon() {
        MainActor.assumeIsolated {
            PreferencesWindowController.shared.show(initialTab: .lexicon)
        }
    }

    @objc private func menuOpenPreferences() {
        MainActor.assumeIsolated {
            PreferencesWindowController.shared.show(initialTab: .general)
        }
    }

    private func resolveClient(_ obj: Any?) -> ZhuoTextClient? {
        if let direct = obj as? ZhuoTextClient {
            return direct
        }
        if let imk = obj as? IMKTextInput {
            return IMKTextInputAdapter(imk)
        }
        return nil
    }

    @MainActor
    private func applyResponse(_ resp: IMEngineResponse, client: ZhuoTextClient?) {
        self.lastResponse = resp

        var didInsert = false
        if let commit = resp.commitText, !commit.isEmpty {
            client?.zhuoInsertText(commit)
            didInsert = true
            self.hasMarkedText = false
        }

        if resp.preeditText.isEmpty {
            if self.hasMarkedText && !didInsert {
                client?.zhuoSetMarkedText("", caretUTF16: 0)
            }
            self.hasMarkedText = false
            ZhuoCandidatePanel.shared.hide()
        } else {
            client?.zhuoSetMarkedText(resp.preeditText, caretUTF16: resp.preeditCaretUTF16)
            self.hasMarkedText = true
            let caretRect = queryCaretRect(client: client)
            ZhuoCandidatePanel.shared.update(
                response: resp,
                caretRect: caretRect,
                onSelectCandidate: { [weak self] indexInPage in
                    guard let self else { return }
                    if let next = ZhuoEngineBridge.shared.selectCandidate(self.sessionPtr, indexInPage: indexInPage) {
                        self.applyResponse(next, client: self.resolveClient(self.currentClientObj))
                    }
                },
                onStepPage: { [weak self] forward in
                    guard let self else { return }
                    if let next = ZhuoEngineBridge.shared.stepPage(self.sessionPtr, forward: forward) {
                        self.applyResponse(next, client: self.resolveClient(self.currentClientObj))
                    }
                }
            )
        }

        if let badge = resp.hudBadge,
           ZhuoEngineBridge.shared.preferences.config.show_hud_badge
        {
            let caretRect = queryCaretRect(client: client)
            StatusHUDPanel.shared.show(badge: badge, near: caretRect)
        }
    }

    private func queryCaretRect(client: ZhuoTextClient?) -> NSRect {
        if let rect = client?.zhuoCaretRect(), !rect.isEmpty {
            self.lastKnownCaretRect = rect
            return rect
        }
        if let cached = self.lastKnownCaretRect, !cached.isEmpty {
            return cached
        }
        let loc = NSEvent.mouseLocation
        return NSRect(x: loc.x, y: loc.y, width: 2, height: 18)
    }
}
