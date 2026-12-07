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
    private var isGridExpanded: Bool = false
    private var gridFilter: CandidateGridFilter = .all
    private var gridAllCandidates: [CandidateItem] = []
    private var gridHighlightedIndex: Int = 0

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
            self.collapseGridState()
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
            self.collapseGridState()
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
            self.collapseGridState()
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
                self.collapseGridState()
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
            if ev.type == .keyDown,
               self.hasMarkedText,
               self.handleExpandedGridKeyEvent(ev, client: self.resolveClient(clientObj))
            {
                return true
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
    private var gridColumns: Int {
        max(5, min(9, ZhuoEngineBridge.shared.preferences.config.page_size))
    }

    @MainActor
    private func collapseGridState() {
        isGridExpanded = false
        gridFilter = .all
        gridAllCandidates = []
        gridHighlightedIndex = 0
    }

    @MainActor
    private func filteredGridCandidates() -> [CandidateItem] {
        switch gridFilter {
        case .all:
            return gridAllCandidates
        case .singleChar:
            let singles = gridAllCandidates.filter { $0.text.count == 1 && $0.comment != "英文" }
            return singles.isEmpty ? gridAllCandidates : singles
        }
    }

    @MainActor
    private func expandGrid(client: ZhuoTextClient?, jumpToSecondRow: Bool) {
        guard let resp = lastResponse, resp.totalPages > 1 else { return }
        let all = ZhuoEngineBridge.shared.peekCandidates(sessionPtr, offset: 0, limit: 256)
        guard all.count > 1 else { return }
        gridAllCandidates = all
        gridFilter = .all
        isGridExpanded = true
        let cols = gridColumns
        if jumpToSecondRow {
            gridHighlightedIndex = min(cols, all.count - 1)
        } else {
            let pageSize = max(5, min(9, ZhuoEngineBridge.shared.preferences.config.page_size))
            let currentGlobal = resp.pageIndex * pageSize + resp.highlightedIndex
            gridHighlightedIndex = min(max(0, currentGlobal), all.count - 1)
        }
        renderCandidatePanel(resp, client: client)
    }

    @MainActor
    private func handleExpandedGridKeyEvent(_ ev: NSEvent, client: ZhuoTextClient?) -> Bool {
        let hasDisqualifyingMods = !ev.modifierFlags
            .intersection([.control, .option, .command, .shift])
            .isEmpty
        let keyCode = ev.keyCode

        if !isGridExpanded {
            // In horizontal multi-page mode, Down Arrow or Tab opens the multi-row candidate grid.
            guard !hasDisqualifyingMods,
                  let resp = lastResponse,
                  resp.totalPages > 1,
                  ZhuoEngineBridge.shared.preferences.config.candidate_orientation == .horizontal
            else {
                return false
            }
            if keyCode == 125 { // Down Arrow
                expandGrid(client: client, jumpToSecondRow: true)
                return true
            }
            if keyCode == 48 { // Tab
                expandGrid(client: client, jumpToSecondRow: false)
                return true
            }
            return false
        }

        // Expanded grid is open.
        if hasDisqualifyingMods {
            collapseGridState()
            return false
        }

        let items = filteredGridCandidates()
        let cols = gridColumns
        let count = items.count
        guard let resp = lastResponse, count > 0 else {
            collapseGridState()
            return false
        }
        gridHighlightedIndex = min(max(0, gridHighlightedIndex), count - 1)

        switch keyCode {
        case 53: // Escape: collapse grid without discarding preedit
            collapseGridState()
            renderCandidatePanel(resp, client: client)
            return true
        case 126: // Up Arrow
            if gridHighlightedIndex < cols {
                collapseGridState()
                renderCandidatePanel(resp, client: client)
            } else {
                gridHighlightedIndex -= cols
                renderCandidatePanel(resp, client: client)
            }
            return true
        case 125: // Down Arrow
            gridHighlightedIndex = min(count - 1, gridHighlightedIndex + cols)
            renderCandidatePanel(resp, client: client)
            return true
        case 123: // Left Arrow
            gridHighlightedIndex = max(0, gridHighlightedIndex - 1)
            renderCandidatePanel(resp, client: client)
            return true
        case 124: // Right Arrow
            gridHighlightedIndex = min(count - 1, gridHighlightedIndex + 1)
            renderCandidatePanel(resp, client: client)
            return true
        case 48: // Tab: toggle All / Single-Char filter when applicable, otherwise collapse
            let singles = gridAllCandidates.filter { $0.text.count == 1 && $0.comment != "英文" }
            if !singles.isEmpty && singles.count < gridAllCandidates.count {
                gridFilter = (gridFilter == .all) ? .singleChar : .all
                gridHighlightedIndex = 0
                renderCandidatePanel(resp, client: client)
            } else {
                collapseGridState()
                renderCandidatePanel(resp, client: client)
            }
            return true
        case 49: // Space: commit highlighted candidate
            let targetGlobal = items[gridHighlightedIndex].id
            collapseGridState()
            if let next = ZhuoEngineBridge.shared.selectCandidateGlobal(sessionPtr, globalIndex: targetGlobal) {
                applyResponse(next, client: client)
            }
            return true
        case 116: // PageUp: jump one visible block (5 rows) up
            gridHighlightedIndex = max(0, gridHighlightedIndex - cols * 5)
            renderCandidatePanel(resp, client: client)
            return true
        case 121: // PageDown: jump one visible block (5 rows) down
            gridHighlightedIndex = min(count - 1, gridHighlightedIndex + cols * 5)
            renderCandidatePanel(resp, client: client)
            return true
        default:
            break
        }

        if let ch = ev.charactersIgnoringModifiers?.first {
            if ch == "-" || ch == "[" {
                gridHighlightedIndex = max(0, gridHighlightedIndex - cols * 5)
                renderCandidatePanel(resp, client: client)
                return true
            }
            if ch == "=" || ch == "]" {
                gridHighlightedIndex = min(count - 1, gridHighlightedIndex + cols * 5)
                renderCandidatePanel(resp, client: client)
                return true
            }
            if let digit = ch.wholeNumberValue, digit >= 1, digit <= cols {
                let rowStart = (gridHighlightedIndex / cols) * cols
                let pickDisplayIdx = rowStart + (digit - 1)
                if pickDisplayIdx < count {
                    let targetGlobal = items[pickDisplayIdx].id
                    collapseGridState()
                    if let next = ZhuoEngineBridge.shared.selectCandidateGlobal(sessionPtr, globalIndex: targetGlobal) {
                        applyResponse(next, client: client)
                    }
                    return true
                }
            }
        }

        // Any other key (typing more letters, Backspace, Return, etc.) collapses grid and delegates to engine.
        collapseGridState()
        return false
    }

    @MainActor
    private func renderCandidatePanel(_ resp: IMEngineResponse, client: ZhuoTextClient?) {
        let caretRect = queryCaretRect(client: client)
        let expandedState: ExpandedGridState? = isGridExpanded
            ? ExpandedGridState(
                allCandidates: gridAllCandidates,
                filter: gridFilter,
                columns: gridColumns,
                highlightedDisplayIndex: gridHighlightedIndex,
                onToggleExpand: { [weak self] in
                    guard let self else { return }
                    self.collapseGridState()
                    if let latest = self.lastResponse {
                        self.renderCandidatePanel(latest, client: self.resolveClient(self.currentClientObj))
                    }
                },
                onChangeFilter: { [weak self] nextFilter in
                    guard let self else { return }
                    self.gridFilter = nextFilter
                    self.gridHighlightedIndex = 0
                    if let latest = self.lastResponse {
                        self.renderCandidatePanel(latest, client: self.resolveClient(self.currentClientObj))
                    }
                },
                onSelectGlobal: { [weak self] globalIndex in
                    guard let self else { return }
                    self.collapseGridState()
                    if let next = ZhuoEngineBridge.shared.selectCandidateGlobal(self.sessionPtr, globalIndex: globalIndex) {
                        self.applyResponse(next, client: self.resolveClient(self.currentClientObj))
                    }
                }
            )
            : nil

        ZhuoCandidatePanel.shared.update(
            response: resp,
            caretRect: caretRect,
            onSelectCandidate: { [weak self] indexInPage in
                guard let self else { return }
                self.collapseGridState()
                if let next = ZhuoEngineBridge.shared.selectCandidate(self.sessionPtr, indexInPage: indexInPage) {
                    self.applyResponse(next, client: self.resolveClient(self.currentClientObj))
                }
            },
            onStepPage: { [weak self] forward in
                guard let self else { return }
                self.collapseGridState()
                if let next = ZhuoEngineBridge.shared.stepPage(self.sessionPtr, forward: forward) {
                    self.applyResponse(next, client: self.resolveClient(self.currentClientObj))
                }
            },
            onToggleExpand: resp.totalPages > 1
                ? { [weak self] in
                    guard let self else { return }
                    if self.isGridExpanded {
                        self.collapseGridState()
                        if let latest = self.lastResponse {
                            self.renderCandidatePanel(latest, client: self.resolveClient(self.currentClientObj))
                        }
                    } else {
                        self.expandGrid(client: self.resolveClient(self.currentClientObj), jumpToSecondRow: false)
                    }
                }
                : nil,
            expandedGrid: expandedState
        )
    }

    @MainActor
    private func applyResponse(_ resp: IMEngineResponse, client: ZhuoTextClient?) {
        self.lastResponse = resp
        self.collapseGridState()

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
            self.renderCandidatePanel(resp, client: client)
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
