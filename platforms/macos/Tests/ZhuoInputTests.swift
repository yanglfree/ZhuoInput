import Cocoa
import InputMethodKit
import XCTest
@testable import ZhuoInput

final class MockIMKClient: ZhuoTextClient, @unchecked Sendable {
    var insertedStrings: [String] = []
    var setMarkedTextCalls: [String] = []
    var markedText: String = ""
    var markedSelectionRange: NSRange = NSRange(location: 0, length: 0)
    var mockBundleId: String = "com.apple.TextEdit"
    var mockCaretRect: NSRect = NSRect(x: 300, y: 500, width: 2, height: 18)

    func zhuoInsertText(_ string: String) {
        insertedStrings.append(string)
        markedText = ""
        markedSelectionRange = NSRange(location: 0, length: 0)
    }

    func zhuoSetMarkedText(_ string: String, caretUTF16: Int) {
        setMarkedTextCalls.append(string)
        markedText = string
        markedSelectionRange = NSRange(location: caretUTF16, length: 0)
    }

    func zhuoCaretRect() -> NSRect? {
        mockCaretRect
    }

    func zhuoBundleIdentifier() -> String {
        mockBundleId
    }
}

final class ZhuoInputTests: XCTestCase, @unchecked Sendable {
    private var tempDir: URL!
    private var controller: ZhuoInputController!
    private var client: MockIMKClient!

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("ZhuoInputXCTest_\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

            let dictPath = resolveTestDictPath()
            XCTAssertTrue(FileManager.default.fileExists(atPath: dictPath), "Missing system.zdict at \(dictPath)")
            ZhuoEngineBridge.shared.configureForTesting(dictPath: dictPath, userDirectory: tempDir)

            client = MockIMKClient()
            controller = ZhuoInputController(server: nil, delegate: nil, client: nil)
            controller.activateServer(client)
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            ZhuoCandidatePanel.shared.hide()
            controller = nil
            client = nil
            if let tempDir {
                try? FileManager.default.removeItem(at: tempDir)
            }
        }
        super.tearDown()
    }

    private func resolveTestDictPath() -> String {
        if let bundled = Bundle.main.path(forResource: "system", ofType: "zdict"),
           FileManager.default.fileExists(atPath: bundled)
        {
            return bundled
        }
        let repoDict = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos
            .deletingLastPathComponent() // platforms
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("data/compiled/system.zdict")
        return repoDict.path
    }

    private func sendKey(char: String, keyCode: UInt16 = 0, modifiers: NSEvent.ModifierFlags = []) -> Bool {
        let ev = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            characters: char,
            charactersIgnoringModifiers: char.lowercased(),
            isARepeat: false,
            keyCode: keyCode
        )!
        return controller.handle(ev, client: client)
    }

    private func sendFlags(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        let ev = NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        )!
        _ = controller.handle(ev, client: client)
    }

    private func typeAscii(_ str: String) {
        for ch in str {
            _ = sendKey(char: String(ch))
        }
    }

    @MainActor
    func testFullPinyinWordAndSentenceCommit() {
        typeAscii("nihao")
        XCTAssertTrue(ZhuoCandidatePanel.shared.isVisible)
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "你好")
        XCTAssertFalse(ZhuoCandidatePanel.shared.isVisible)

        typeAscii("jintiantianqizhenbucuo")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "今天天气真不错")
    }

    @MainActor
    func testAmbiguousXianAndXiAn() {
        typeAscii("xi'an")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "西安")
    }

    @MainActor
    func testAbbreviatedPinyin() {
        typeAscii("zhrmghg")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "中华人民共和国")
    }

    @MainActor
    func testProgressiveSegmentSelectionAndUTF16Caret() {
        typeAscii("jintiantianqi")
        XCTAssertEqual(client.markedSelectionRange.location, client.markedText.utf16.count)
        // Page 1 shows top-3 distinct sentences before partial prefix locks like "今天".
        let jintianIdx = ZhuoCandidatePanel.shared.lastResponse?.candidates.firstIndex(where: { $0.text == "今天" })
        XCTAssertNotNil(jintianIdx)
        XCTAssertLessThan(jintianIdx ?? 99, 7)
        XCTAssertTrue(sendKey(char: String((jintianIdx ?? 0) + 1)))
        XCTAssertTrue(client.markedText.contains("今天"))
        XCTAssertEqual(client.markedSelectionRange.location, client.markedText.utf16.count)
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "今天天气")
    }

    @MainActor
    func testXiaoheShuangpinAndVModeAndTraditional() {
        let prefs = ZhuoEngineBridge.shared.preferences!
        prefs.config.pinyin_schema = .xiaohe
        prefs.saveAndSyncConfig()
        typeAscii("vsgo")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "中国")

        // Restore Full Pinyin & test v-mode calculator
        prefs.config.pinyin_schema = .fullPinyin
        prefs.saveAndSyncConfig()
        typeAscii("v(12+34)*5")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "230")

        // Test Simplified -> Traditional phrase disambiguation ("头发" -> "頭髮")
        prefs.config.charset = "traditional"
        prefs.saveAndSyncConfig()
        typeAscii("toufa")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "頭髮")

        prefs.config.charset = "simplified"
        prefs.saveAndSyncConfig()
    }

    @MainActor
    func testBareShiftToggleCommitsAsciiPreeditAndSwitchesMode() {
        typeAscii("hello")
        // Shift down (keyCode 56 = left shift)
        sendFlags(keyCode: 56, modifiers: [.shift])
        // Shift up without intervening keyDown
        sendFlags(keyCode: 56, modifiers: [])

        XCTAssertEqual(client.insertedStrings.last, "hello")

        // Now in English mode: typing 'a' should NOT be consumed
        let consumedInAscii = sendKey(char: "a")
        XCTAssertFalse(consumedInAscii)

        // Toggle back to Chinese with bare Shift
        sendFlags(keyCode: 56, modifiers: [.shift])
        sendFlags(keyCode: 56, modifiers: [])
        let consumedInChinese = sendKey(char: "n")
        XCTAssertTrue(consumedInChinese)
    }

    @MainActor
    func testSmartNumericPunctuationAndPerAppAscii() {
        // Simulated digit '3' followed by '.' stays ASCII '.' (unconsumed)
        XCTAssertFalse(sendKey(char: "3"))
        XCTAssertFalse(sendKey(char: "."))

        // Chinese word followed by '.' becomes Chinese '。'
        typeAscii("ni")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertTrue(sendKey(char: "."))
        XCTAssertEqual(client.insertedStrings.last, "。")

        // Per-app rule: Terminal starts in Ascii mode
        client.mockBundleId = "com.apple.Terminal"
        controller.activateServer(client)
        XCTAssertFalse(sendKey(char: "l"))
    }

    @MainActor
    func testScreenEdgePanelClamping() {
        let screen = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let nearBottomRight = NSRect(x: 1380, y: 30, width: 2, height: 18)
        let frame = ZhuoCandidatePanel.computePanelFrame(
            size: NSSize(width: 340, height: 50),
            caretRect: nearBottomRight,
            visibleScreenFrame: screen
        )
        XCTAssertLessThanOrEqual(frame.maxX, screen.maxX)
        XCTAssertGreaterThanOrEqual(frame.minY, nearBottomRight.maxY)
    }

    @MainActor
    func testTypoPrefixMruAndImkStability() {
        // 1) Typo recovery: `ygno` -> `用`
        typeAscii("ygno")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "用")

        // 2) Prefix & mixed phrase: `meiy` includes `没有` on Page 1, `meiyoud` includes `没有的`
        typeAscii("meiy")
        XCTAssertTrue(ZhuoCandidatePanel.shared.isVisible)
        let meiyIdx = ZhuoCandidatePanel.shared.lastResponse?.candidates.firstIndex(where: { $0.text == "没有" })
        XCTAssertNotNil(meiyIdx)
        XCTAssertLessThan(meiyIdx ?? 99, 5)
        XCTAssertTrue(sendKey(char: String((meiyIdx ?? 0) + 1)))
        XCTAssertEqual(client.insertedStrings.last, "没有")

        typeAscii("meiyoud")
        let meiyoudIdx = ZhuoCandidatePanel.shared.lastResponse?.candidates.firstIndex(where: { $0.text == "没有的" })
        XCTAssertNotNil(meiyoudIdx)
        XCTAssertLessThan(meiyoudIdx ?? 99, 3)
        XCTAssertTrue(sendKey(char: String((meiyoudIdx ?? 0) + 1)))
        XCTAssertEqual(client.insertedStrings.last, "没有的")

        // 3) MRU promotion: commit `来` 3 times, then select `了` on `l`, then `l` + Space commits `了`
        for _ in 0..<3 {
            typeAscii("lai")
            XCTAssertTrue(sendKey(char: " ", keyCode: 49))
            XCTAssertEqual(client.insertedStrings.last, "来")
        }
        typeAscii("l")
        let leIndex = ZhuoCandidatePanel.shared.lastResponse?.candidates.firstIndex(where: { $0.text == "了" })
        XCTAssertNotNil(leIndex)
        XCTAssertLessThan(leIndex ?? 99, 7)
        XCTAssertTrue(sendKey(char: String((leIndex ?? 0) + 1)))
        XCTAssertEqual(client.insertedStrings.last, "了")

        typeAscii("l")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "了")

        // 4) Enter commits raw `l` while keeping Chinese mode; unconsumed keys don't spam setMarkedText("")
        typeAscii("l")
        XCTAssertTrue(sendKey(char: "\r", keyCode: 36))
        XCTAssertEqual(client.insertedStrings.last, "l")

        client.setMarkedTextCalls.removeAll()
        XCTAssertFalse(sendKey(char: "3"))
        XCTAssertTrue(client.setMarkedTextCalls.isEmpty)

        typeAscii("ni")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "你")
    }

    @MainActor
    func testCapsLockIdleAndWhileComposingAndShiftUppercase() {
        // 1) Idle in Chinese mode: toggle Caps Lock ON -> uppercase key passes through unconsumed
        sendFlags(keyCode: 57, modifiers: [.capsLock])
        XCTAssertFalse(sendKey(char: "A", modifiers: [.capsLock]))
        XCTAssertFalse(ZhuoCandidatePanel.shared.isVisible)

        // Toggle Caps Lock OFF -> resumes Chinese input cleanly
        sendFlags(keyCode: 57, modifiers: [])
        typeAscii("ni")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "你")

        // 2) While composing: pressing Caps Lock commits preedit raw ASCII and clears panel
        typeAscii("mac")
        XCTAssertTrue(ZhuoCandidatePanel.shared.isVisible)
        sendFlags(keyCode: 57, modifiers: [.capsLock])
        XCTAssertEqual(client.insertedStrings.last, "mac")
        XCTAssertTrue(client.markedText.isEmpty)
        XCTAssertFalse(ZhuoCandidatePanel.shared.isVisible)
        XCTAssertFalse(sendKey(char: "O", modifiers: [.capsLock]))

        sendFlags(keyCode: 57, modifiers: [])
        typeAscii("hao")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "好")

        // 3) Shift + Uppercase without Caps Lock promotes exact-case English to Candidate #1
        XCTAssertTrue(sendKey(char: "H", modifiers: [.shift]))
        typeAscii("ello")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "Hello")
    }

    @MainActor
    func testPreeditCaretNavigationAndMidStringEditing() {
        let prefs = ZhuoEngineBridge.shared.preferences!
        prefs.config.arrow_keys_mode = .preeditCaret
        prefs.saveAndSyncConfig()
        defer {
            prefs.config.arrow_keys_mode = .candidateHighlight
            prefs.saveAndSyncConfig()
        }

        // Type `"nihao"` -> preedit `"ni'hao"`, caret at end (UTF-16 6)
        typeAscii("nihao")
        XCTAssertEqual(client.markedText, "ni'hao")
        XCTAssertEqual(client.markedSelectionRange, NSRange(location: 6, length: 0))

        // Step 1 syllable left (keyCode 123 = Left) -> `"ni'|hao"` (UTF-16 3)
        XCTAssertTrue(sendKey(char: "", keyCode: 123))
        XCTAssertEqual(client.markedSelectionRange, NSRange(location: 3, length: 0))

        // Delete `'i'` backward via Backspace (keyCode 51), then re-insert `'i'` at caret -> `"ni'hao"`, top candidate `"你好"`
        XCTAssertTrue(sendKey(char: "", keyCode: 51))
        XCTAssertTrue(sendKey(char: "i"))
        XCTAssertEqual(client.markedText, "ni'hao")
        XCTAssertEqual(client.markedSelectionRange, NSRange(location: 3, length: 0))
        XCTAssertEqual(ZhuoCandidatePanel.shared.lastResponse?.candidates.first?.text, "你好")

        // Space commits `"你好"`
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, "你好")
    }

    @MainActor
    func testLowerRankedCandidatePromotionStaysFirstAcrossRetypes() {
        // 1) Commit the default #1 candidate for `ceshi` multiple times, then pick a lower-ranked word.
        for _ in 0..<3 {
            typeAscii("ceshi")
            XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        }
        typeAscii("ceshi")
        let initialCandidates = ZhuoCandidatePanel.shared.lastResponse?.candidates ?? []
        XCTAssertGreaterThanOrEqual(initialCandidates.count, 3)
        let pickedText = initialCandidates[2].text
        XCTAssertNotEqual(pickedText, initialCandidates[0].text)
        XCTAssertTrue(sendKey(char: "3"))
        XCTAssertEqual(client.insertedStrings.last, pickedText)

        // Interleave > 6 unrelated words so global commit sequence advances past old MRU window.
        for word in ["nihao", "jintian", "tianqi", "wode", "zhege", "yige", "bushi"] {
            typeAscii(word)
            XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        }

        // Retype `ceshi`: the previously selected lower-ranked word must still be #1.
        typeAscii("ceshi")
        XCTAssertEqual(ZhuoCandidatePanel.shared.lastResponse?.candidates.first?.text, pickedText)
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, pickedText)

        // 2) Single-letter MRU toggle back from `了` to `来` (selecting #2 user candidate on `l`).
        for _ in 0..<2 {
            typeAscii("lai")
            XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        }
        typeAscii("l")
        if let leIdx = ZhuoCandidatePanel.shared.lastResponse?.candidates.firstIndex(where: { $0.text == "了" }) {
            XCTAssertTrue(sendKey(char: String(leIdx + 1)))
        }
        typeAscii("l")
        XCTAssertEqual(ZhuoCandidatePanel.shared.lastResponse?.candidates.first?.text, "了")
        let laiIdx = ZhuoCandidatePanel.shared.lastResponse?.candidates.firstIndex(where: { $0.text == "来" })
        XCTAssertNotNil(laiIdx)
        XCTAssertTrue(sendKey(char: String((laiIdx ?? 0) + 1)))

        typeAscii("l")
        XCTAssertEqual(ZhuoCandidatePanel.shared.lastResponse?.candidates.first?.text, "来")
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
    }

    @MainActor
    func testBackspaceAfterCommitRotatesCandidatesAndKeepsReduplication() {
        // 1) Typing the same pinyin twice WITHOUT Backspace keeps #1 candidate for reduplication.
        typeAscii("ha")
        let haFirst = ZhuoCandidatePanel.shared.lastResponse?.candidates.first?.text
        XCTAssertNotNil(haFirst)
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        typeAscii("ha")
        XCTAssertEqual(ZhuoCandidatePanel.shared.lastResponse?.candidates.first?.text, haFirst)
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))

        // 2) Wrong #1 pick -> idle Backspace (passed through to host) -> retype same pinyin:
        //    original #2 moves to #1, and repeating moves original #3 to #1.
        typeAscii("shi")
        let initial = ZhuoCandidatePanel.shared.lastResponse?.candidates.map(\.text) ?? []
        XCTAssertGreaterThanOrEqual(initial.count, 3)

        // Commit #1, then press Backspace while idle (must return false / not consumed).
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, initial[0])
        XCTAssertFalse(sendKey(char: "", keyCode: 51))

        // Retype `shi`: #2 must now lead.
        typeAscii("shi")
        let afterFirstDelete = ZhuoCandidatePanel.shared.lastResponse?.candidates.map(\.text) ?? []
        XCTAssertEqual(afterFirstDelete.first, initial[1])

        // Commit the new #1 (initial[1]), delete again, and retype `shi`: #3 must now lead.
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
        XCTAssertEqual(client.insertedStrings.last, initial[1])
        XCTAssertFalse(sendKey(char: "", keyCode: 51))

        typeAscii("shi")
        let afterSecondDelete = ZhuoCandidatePanel.shared.lastResponse?.candidates.map(\.text) ?? []
        XCTAssertEqual(afterSecondDelete.first, initial[2])
        XCTAssertTrue(sendKey(char: " ", keyCode: 49))
    }

    @MainActor
    func testSingleCharFullRecallForShiAndExpandedGridNavigation() {
        // Ensure horizontal layout for Down/Tab grid expansion.
        let prefs = ZhuoEngineBridge.shared.preferences!
        let prevOrient = prefs.config.candidate_orientation
        prefs.config.candidate_orientation = .horizontal
        defer { prefs.config.candidate_orientation = prevOrient }

        // 1) Standalone `shi` must recall all 80+ homophones including `屎` (past #24).
        typeAscii("shi")
        XCTAssertFalse(ZhuoCandidatePanel.shared.isExpanded)
        XCTAssertTrue(sendKey(char: "", keyCode: 125)) // Down Arrow opens expanded grid
        XCTAssertTrue(ZhuoCandidatePanel.shared.isExpanded)
        let shiAll = ZhuoCandidatePanel.shared.lastExpandedState?.allCandidates ?? []
        XCTAssertGreaterThanOrEqual(shiAll.count, 70)
        XCTAssertTrue(shiAll.contains(where: { $0.text == "屎" }))
        // Down Arrow opened on row 2 (index == columns).
        let cols = ZhuoCandidatePanel.shared.lastExpandedState?.columns ?? 7
        XCTAssertEqual(ZhuoCandidatePanel.shared.lastExpandedState?.highlightedDisplayIndex, cols)

        // Escape collapses grid without clearing preedit `shi`.
        XCTAssertTrue(sendKey(char: "", keyCode: 53))
        XCTAssertFalse(ZhuoCandidatePanel.shared.isExpanded)
        XCTAssertEqual(client.markedText, "shi")

        // Second Escape clears composition.
        XCTAssertTrue(sendKey(char: "", keyCode: 53))
        XCTAssertTrue(client.markedText.isEmpty)

        // 2) `shixiang`: Tab opens expanded grid, second Tab switches to single-char filter where `屎` is listed.
        typeAscii("shixiang")
        XCTAssertTrue(sendKey(char: "\t", keyCode: 48)) // Tab expands
        XCTAssertTrue(ZhuoCandidatePanel.shared.isExpanded)
        XCTAssertEqual(ZhuoCandidatePanel.shared.lastExpandedState?.filter, .all)

        XCTAssertTrue(sendKey(char: "\t", keyCode: 48)) // Tab toggles to single-char filter
        XCTAssertEqual(ZhuoCandidatePanel.shared.lastExpandedState?.filter, .singleChar)
        let singleList = ZhuoCandidatePanel.shared.lastExpandedState?.filteredCandidates ?? []
        XCTAssertTrue(singleList.contains(where: { $0.text == "屎" }))

        // Move down one row and press `1` to select the first item of row 2; grid collapses automatically.
        let expectedPick = singleList.count > cols ? singleList[cols].text : singleList[0].text
        XCTAssertTrue(sendKey(char: "", keyCode: 125)) // Down Arrow -> row 2
        XCTAssertTrue(sendKey(char: "1"))
        XCTAssertFalse(ZhuoCandidatePanel.shared.isExpanded)
        XCTAssertTrue(client.markedText.hasPrefix(expectedPick))
        XCTAssertTrue(sendKey(char: "", keyCode: 53))
    }

    func testInputSourceMetadataAndVersion() {
        XCTAssertEqual(InputSourceRegistrar.bundleIdentifier, "com.youdroid.inputmethod.zhuo")
        XCTAssertEqual(InputSourceRegistrar.primaryModeID, "com.youdroid.inputmethod.zhuo.pinyin")
        let bundle = Bundle(for: ZhuoInputController.self)
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, "0.2.1")
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String, "com.youdroid.inputmethod.zhuo_Connection")
    }
}
