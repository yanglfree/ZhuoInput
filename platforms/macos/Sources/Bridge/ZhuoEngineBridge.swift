import AppKit
import CZhuoFFI
import Foundation
import Observation

public enum PinyinSchemaOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case fullPinyin = "full_pinyin"
    case xiaohe = "xiaohe"
    case ziranma = "ziranma"
    case sogou = "sogou"
    case microsoft = "microsoft"
    case zhinengAbc = "zhineng_abc"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fullPinyin: return "全拼"
        case .xiaohe: return "小鹤双拼"
        case .ziranma: return "自然码双拼"
        case .sogou: return "搜狗双拼"
        case .microsoft: return "微软双拼"
        case .zhinengAbc: return "智能ABC双拼"
        }
    }
}

public enum ShiftToggleOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case commitRawAscii = "commit_raw_ascii"
    case commitCandidate = "commit_candidate"
    case discardPreedit = "discard_preedit"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .commitRawAscii: return "上屏已输入英文并切换"
        case .commitCandidate: return "上屏首候选中文并切换"
        case .discardPreedit: return "清空未上屏字母并切换"
        }
    }
}

public enum ArrowKeysModeOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case candidateHighlight = "candidate_highlight"
    case preeditCaret = "preedit_caret"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .candidateHighlight: return "移动候选高亮"
        case .preeditCaret: return "在拼音串中按音节移动光标"
        }
    }
}

public enum CandidateOrientationOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case horizontal = "horizontal"
    case vertical = "vertical"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .horizontal: return "横排"
        case .vertical: return "竖排"
        }
    }
}

public enum CandidateThemeOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case systemVibrancy = "system_vibrancy"
    case sogouBlue = "sogou_blue"
    case inkDark = "ink_dark"
    case warmPaper = "warm_paper"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .systemVibrancy: return "系统毛玻璃"
        case .sogouBlue: return "经典蓝白"
        case .inkDark: return "深邃墨黑"
        case .warmPaper: return "暖白护眼"
        }
    }
}

public struct ZhuoAppConfig: Codable, Equatable, Sendable {
    public var pinyin_schema: PinyinSchemaOption = .fullPinyin
    public var fuzzy_flags: UInt32 = 0
    public var charset: String = "simplified"
    public var punctuation_mode: String = "chinese"
    public var smart_numeric_punct: Bool = true
    public var page_size: Int = 7
    public var shift_toggle_action: ShiftToggleOption = .commitRawAscii
    public var arrow_keys_mode: ArrowKeysModeOption = .candidateHighlight
    public var auto_english_camelcase: Bool = true
    public var enable_english_candidates: Bool = true
    public var enable_v_mode: Bool = true
    public var enable_macros: Bool = true
    public var enable_abbrev_pinyin: Bool = true
    public var enable_typo_correction: Bool = true
    public var ascii_default_apps: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.youdroid.xTerm",
        "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty",
        "com.microsoft.VSCode",
        "com.jetbrains.intellij",
    ]
    // UI preferences
    public var candidate_orientation: CandidateOrientationOption = .horizontal
    public var candidate_theme: CandidateThemeOption = .systemVibrancy
    public var candidate_font_size: Double = 15.0
    public var show_hud_badge: Bool = true

    // WeChat-style screenshot
    public var screenshot_enabled: Bool = true
    public var screenshot_shortcut: ScreenshotShortcut = .default
    public var screenshot_action: ScreenshotAction = .copyToClipboard
    public var screenshot_highlight_windows: Bool = true
    public var screenshot_play_sound: Bool = true
    public var screenshot_ink_color: String = "FF3B30"
    public var screenshot_ink_width: Double = 4

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case pinyin_schema, fuzzy_flags, charset, punctuation_mode, smart_numeric_punct
        case page_size, shift_toggle_action, arrow_keys_mode, auto_english_camelcase, enable_english_candidates
        case enable_v_mode, enable_macros, enable_abbrev_pinyin, enable_typo_correction
        case ascii_default_apps
        case candidate_orientation, candidate_theme, candidate_font_size, show_hud_badge
        case screenshot_enabled, screenshot_shortcut, screenshot_action
        case screenshot_highlight_windows, screenshot_play_sound
        case screenshot_ink_color, screenshot_ink_width
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ZhuoAppConfig()
        pinyin_schema = try c.decodeIfPresent(PinyinSchemaOption.self, forKey: .pinyin_schema) ?? d.pinyin_schema
        fuzzy_flags = try c.decodeIfPresent(UInt32.self, forKey: .fuzzy_flags) ?? d.fuzzy_flags
        charset = try c.decodeIfPresent(String.self, forKey: .charset) ?? d.charset
        punctuation_mode = try c.decodeIfPresent(String.self, forKey: .punctuation_mode) ?? d.punctuation_mode
        smart_numeric_punct = try c.decodeIfPresent(Bool.self, forKey: .smart_numeric_punct) ?? d.smart_numeric_punct
        page_size = try c.decodeIfPresent(Int.self, forKey: .page_size) ?? d.page_size
        shift_toggle_action = try c.decodeIfPresent(ShiftToggleOption.self, forKey: .shift_toggle_action) ?? d.shift_toggle_action
        arrow_keys_mode = try c.decodeIfPresent(ArrowKeysModeOption.self, forKey: .arrow_keys_mode) ?? d.arrow_keys_mode
        auto_english_camelcase = try c.decodeIfPresent(Bool.self, forKey: .auto_english_camelcase) ?? d.auto_english_camelcase
        enable_english_candidates = try c.decodeIfPresent(Bool.self, forKey: .enable_english_candidates) ?? d.enable_english_candidates
        enable_v_mode = try c.decodeIfPresent(Bool.self, forKey: .enable_v_mode) ?? d.enable_v_mode
        enable_macros = try c.decodeIfPresent(Bool.self, forKey: .enable_macros) ?? d.enable_macros
        enable_abbrev_pinyin = try c.decodeIfPresent(Bool.self, forKey: .enable_abbrev_pinyin) ?? d.enable_abbrev_pinyin
        enable_typo_correction = try c.decodeIfPresent(Bool.self, forKey: .enable_typo_correction) ?? d.enable_typo_correction
        ascii_default_apps = try c.decodeIfPresent([String].self, forKey: .ascii_default_apps) ?? d.ascii_default_apps
        candidate_orientation = try c.decodeIfPresent(CandidateOrientationOption.self, forKey: .candidate_orientation) ?? d.candidate_orientation
        candidate_theme = try c.decodeIfPresent(CandidateThemeOption.self, forKey: .candidate_theme) ?? d.candidate_theme
        candidate_font_size = try c.decodeIfPresent(Double.self, forKey: .candidate_font_size) ?? d.candidate_font_size
        show_hud_badge = try c.decodeIfPresent(Bool.self, forKey: .show_hud_badge) ?? d.show_hud_badge
        screenshot_enabled = try c.decodeIfPresent(Bool.self, forKey: .screenshot_enabled) ?? d.screenshot_enabled
        screenshot_shortcut = try c.decodeIfPresent(ScreenshotShortcut.self, forKey: .screenshot_shortcut) ?? d.screenshot_shortcut
        screenshot_action = try c.decodeIfPresent(ScreenshotAction.self, forKey: .screenshot_action) ?? d.screenshot_action
        screenshot_highlight_windows = try c.decodeIfPresent(Bool.self, forKey: .screenshot_highlight_windows) ?? d.screenshot_highlight_windows
        screenshot_play_sound = try c.decodeIfPresent(Bool.self, forKey: .screenshot_play_sound) ?? d.screenshot_play_sound
        screenshot_ink_color = try c.decodeIfPresent(String.self, forKey: .screenshot_ink_color) ?? d.screenshot_ink_color
        screenshot_ink_width = try c.decodeIfPresent(Double.self, forKey: .screenshot_ink_width) ?? d.screenshot_ink_width
    }
}

public struct CandidateItem: Identifiable, Sendable {
    public let id: Int
    public let text: String
    public let comment: String
}

public struct IMEngineResponse: Sendable {
    public let consumed: Bool
    public let commitText: String?
    public let preeditText: String
    public let preeditCaretUTF16: Int
    public let candidates: [CandidateItem]
    public let highlightedIndex: Int
    public let pageIndex: Int
    public let totalPages: Int
    public let hasPrevPage: Bool
    public let hasNextPage: Bool
    public let isChineseMode: Bool
    public let isChinesePunct: Bool
    public let isTraditional: Bool
    public let hudBadge: String?
}

public struct CustomPhraseEntry: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public var code: String
    public var text: String
    public var rank: Int
}

public struct DictionaryStats: Codable, Sendable {
    public var systemEntries: Int = 0
    public var systemBigrams: Int = 0
    public var userWords: Int = 0
    public var userCommits: Int = 0
    public var userBigrams: Int = 0
    public var suppressedWords: Int = 0
    public var customPhrases: Int = 0
}

@MainActor
@Observable
public final class PreferencesStore {
    public var config: ZhuoAppConfig = ZhuoAppConfig()
    public var stats: DictionaryStats = DictionaryStats()
    public var customPhrases: [CustomPhraseEntry] = []
    public var statusMessage: String = ""

    private let userDir: URL
    private weak var bridge: ZhuoEngineBridge?

    init(userDir: URL, bridge: ZhuoEngineBridge) {
        self.userDir = userDir
        self.bridge = bridge
        loadFromDisk()
    }

    public func loadFromDisk() {
        let cfgURL = userDir.appendingPathComponent("config.json")
        if FileManager.default.fileExists(atPath: cfgURL.path) {
            if let data = try? Data(contentsOf: cfgURL),
               let decoded = try? JSONDecoder().decode(ZhuoAppConfig.self, from: data)
            {
                config = decoded
            }
        } else if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: cfgURL, options: .atomic)
        }
        let cpURL = userDir.appendingPathComponent("custom_phrases.tsv")
        if !FileManager.default.fileExists(atPath: cpURL.path) {
            let defaults = "# code\ttext\trank\nyx\tyoudroid@example.com\t1\ndz\t北京市海淀区\t1\nzime\tZhuoInput 卓输入法\t1\n"
            try? defaults.write(to: cpURL, atomically: true, encoding: .utf8)
        }
        if let text = try? String(contentsOf: cpURL, encoding: .utf8) {
            customPhrases = parseCustomPhrasesTSV(text)
        }
    }

    /// Push in-memory config and custom phrases to the Rust engine without rewriting disk files.
    public func syncToEngine() {
        if let data = try? JSONEncoder().encode(config),
           let json = String(data: data, encoding: .utf8)
        {
            bridge?.applyConfigJSON(json)
        }
        bridge?.reloadCustomPhrases(serializedCustomPhrasesTSV())
    }

    public func saveAndSyncConfig() {
        let cfgURL = userDir.appendingPathComponent("config.json")
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: cfgURL, options: .atomic)
            if let json = String(data: data, encoding: .utf8) {
                bridge?.applyConfigJSON(json)
            }
        }
        NotificationCenter.default.post(name: .zhuoScreenshotConfigDidChange, object: nil)
    }

    public func saveCustomPhrases() {
        let tsv = serializedCustomPhrasesTSV()
        let cpURL = userDir.appendingPathComponent("custom_phrases.tsv")
        try? tsv.write(to: cpURL, atomically: true, encoding: .utf8)
        bridge?.reloadCustomPhrases(tsv)
    }

    private func serializedCustomPhrasesTSV() -> String {
        var lines = ["# ZhuoInput Custom Phrases (code<TAB>text<TAB>rank)"]
        for entry in customPhrases {
            let cleanCode = entry.code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let cleanText = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanCode.isEmpty && !cleanText.isEmpty {
                lines.append("\(cleanCode)\t\(cleanText)\t\(entry.rank)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func parseCustomPhrasesTSV(_ content: String) -> [CustomPhraseEntry] {
        var result: [CustomPhraseEntry] = []
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let cols = line.components(separatedBy: "\t")
            guard cols.count >= 2 else { continue }
            let rank = cols.count >= 3 ? (Int(cols[2]) ?? 1) : 1
            result.append(CustomPhraseEntry(code: cols[0], text: cols[1], rank: rank))
        }
        return result
    }
}

@MainActor
public final class ZhuoEngineBridge {
    public static let shared = ZhuoEngineBridge()

    private var enginePtr: OpaquePointer?
    public let userDir: URL
    public private(set) var preferences: PreferencesStore!

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.userDir = appSupport.appendingPathComponent("ZhuoInput", isDirectory: true)
        try? FileManager.default.createDirectory(at: userDir, withIntermediateDirectories: true)

        let dictPath = Bundle.main.path(forResource: "system", ofType: "zdict") ?? ""
        self.preferences = PreferencesStore(userDir: userDir, bridge: self)

        if !dictPath.isEmpty {
            self.enginePtr = dictPath.withCString { cDict in
                userDir.path.withCString { cDir in
                    zhuo_engine_new(cDict, cDir)
                }
            }
            self.preferences.syncToEngine()
            self.refreshStats()
        }
    }

    /// Re-initialize with an explicit dictionary and user directory (used by XCTest).
    public func configureForTesting(dictPath: String, userDirectory: URL) {
        if let eng = enginePtr {
            zhuo_engine_free(eng)
            enginePtr = nil
        }
        try? FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        enginePtr = dictPath.withCString { cDict in
            userDirectory.path.withCString { cDir in
                zhuo_engine_new(cDict, cDir)
            }
        }
        self.preferences = PreferencesStore(userDir: userDirectory, bridge: self)
        self.preferences.syncToEngine()
        self.refreshStats()
    }

    public func createSession() -> OpaquePointer? {
        guard let eng = enginePtr else { return nil }
        return zhuo_session_new(eng)
    }

    public func destroySession(_ session: OpaquePointer?) {
        if let s = session {
            zhuo_session_free(s)
        }
    }

    public func applyConfigJSON(_ json: String) {
        guard let eng = enginePtr else { return }
        _ = json.withCString { cJson in
            zhuo_engine_set_config_json(eng, cJson)
        }
    }

    public func reloadCustomPhrases(_ tsv: String) {
        guard let eng = enginePtr else { return }
        _ = tsv.withCString { cTsv in
            zhuo_engine_reload_custom_phrases(eng, cTsv)
        }
        refreshStats()
    }

    public func flushUserDict() {
        guard let eng = enginePtr else { return }
        _ = zhuo_engine_flush_user_dict(eng)
    }

    public func refreshStats() {
        guard let eng = enginePtr,
              let ptr = zhuo_engine_get_stats_json(eng) else { return }
        defer { zhuo_string_free(ptr) }
        let json = String(cString: ptr)
        if let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(DictionaryStats.self, from: data)
        {
            preferences.stats = decoded
        }
    }

    public func importLexiconFile(url: URL) -> String {
        guard let eng = enginePtr else { return "引擎未就绪" }
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)
        guard let ptr = url.path.withCString({ cPath in
            zhuo_engine_import_file(eng, cPath, nowMs)
        }) else {
            return "导入失败"
        }
        defer { zhuo_string_free(ptr) }
        let json = String(cString: ptr)
        refreshStats()
        if let data = json.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            if let ok = obj["ok"] as? Bool, ok {
                let title = (obj["title"] as? String) ?? url.lastPathComponent
                let count = (obj["importedCount"] as? Int) ?? 0
                return "已导入《\(title)》共 \(count) 条词条"
            } else {
                let err = (obj["error"] as? String) ?? "未知错误"
                return "导入失败：\(err)"
            }
        }
        return json
    }

    public func exportUserTSV() -> String? {
        guard let eng = enginePtr,
              let ptr = zhuo_engine_export_user_tsv(eng) else { return nil }
        defer { zhuo_string_free(ptr) }
        return String(cString: ptr)
    }

    public func resetUserDict() {
        guard let eng = enginePtr else { return }
        _ = zhuo_engine_reset_user_dict(eng)
        refreshStats()
    }

    public func processNSEvent(_ event: NSEvent, session: OpaquePointer?) -> IMEngineResponse? {
        guard let sess = session else { return nil }
        let kind: UInt8
        switch event.type {
        case .flagsChanged: kind = UInt8(ZHUO_FLAGS_CHANGED.rawValue)
        case .keyUp: kind = UInt8(ZHUO_KEY_UP.rawValue)
        default: kind = UInt8(ZHUO_KEY_DOWN.rawValue)
        }

        let unicodeScalar: UInt32
        if event.type == .keyDown || event.type == .keyUp,
           let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first
        {
            // When Shift or Caps Lock is active (without Control/Cmd), prefer translated character
            // from `characters` so Shift+A / CapsLock+A gives 'A' and Shift+; gives ':' etc.
            if (event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.capsLock)),
               !event.modifierFlags.contains(.control),
               !event.modifierFlags.contains(.command),
               let shiftedScalar = event.characters?.unicodeScalars.first
            {
                unicodeScalar = shiftedScalar.value
            } else {
                unicodeScalar = scalar.value
            }
        } else {
            unicodeScalar = 0
        }

        var mods: UInt32 = 0
        if event.modifierFlags.contains(.shift) { mods |= UInt32(ZHUO_MOD_SHIFT) }
        if event.modifierFlags.contains(.control) { mods |= UInt32(ZHUO_MOD_CONTROL) }
        if event.modifierFlags.contains(.option) { mods |= UInt32(ZHUO_MOD_ALT) }
        if event.modifierFlags.contains(.command) { mods |= UInt32(ZHUO_MOD_META) }
        if event.modifierFlags.contains(.capsLock) { mods |= UInt32(ZHUO_MOD_CAPS_LOCK) }

        var cEvent = ZhuoKeyEvent(
            platform: UInt8(ZHUO_PLATFORM_MACOS.rawValue),
            kind: kind,
            raw_keycode: UInt32(event.keyCode),
            unicode: unicodeScalar,
            modifiers: mods,
            timestamp_ms: UInt64(Date().timeIntervalSince1970 * 1000),
            tz_offset_minutes: Int16(TimeZone.current.secondsFromGMT() / 60)
        )

        var cResult = ZhuoKeyResult()
        guard zhuo_session_process_key(sess, &cEvent, &cResult) else {
            return nil
        }
        return convertResult(cResult)
    }

    public func activateSession(_ session: OpaquePointer?, bundleId: String) -> IMEngineResponse? {
        guard let sess = session else { return nil }
        var cResult = ZhuoKeyResult()
        let ok = bundleId.withCString { cApp in
            zhuo_session_activate(sess, cApp, &cResult)
        }
        return ok ? convertResult(cResult) : nil
    }

    public func deactivateSession(_ session: OpaquePointer?) -> String? {
        guard let sess = session,
              let ptr = zhuo_session_deactivate(sess) else { return nil }
        defer { zhuo_string_free(ptr) }
        return String(cString: ptr)
    }

    public func selectCandidate(_ session: OpaquePointer?, indexInPage: Int) -> IMEngineResponse? {
        guard let sess = session else { return nil }
        var cResult = ZhuoKeyResult()
        guard zhuo_session_select_candidate(sess, UInt32(indexInPage), &cResult) else { return nil }
        return convertResult(cResult)
    }

    public func totalCandidates(_ session: OpaquePointer?) -> Int {
        guard let sess = session else { return 0 }
        return Int(zhuo_session_total_candidates(sess))
    }

    public func peekCandidates(_ session: OpaquePointer?, offset: Int = 0, limit: Int = 256) -> [CandidateItem] {
        guard let sess = session, limit > 0 else { return [] }
        var count: UInt32 = 0
        guard let ptr = zhuo_session_peek_candidates(sess, UInt32(max(0, offset)), UInt32(limit), &count),
              count > 0
        else {
            return []
        }
        var items: [CandidateItem] = []
        items.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            let c = ptr[i]
            let text = c.text != nil ? String(cString: c.text) : ""
            let comment = c.comment != nil ? String(cString: c.comment) : ""
            items.append(CandidateItem(id: offset + i, text: text, comment: comment))
        }
        return items
    }

    public func selectCandidateGlobal(_ session: OpaquePointer?, globalIndex: Int) -> IMEngineResponse? {
        guard let sess = session, globalIndex >= 0 else { return nil }
        var cResult = ZhuoKeyResult()
        guard zhuo_session_select_candidate_at(sess, UInt32(globalIndex), &cResult) else { return nil }
        return convertResult(cResult)
    }

    public func stepPage(_ session: OpaquePointer?, forward: Bool) -> IMEngineResponse? {
        guard let sess = session else { return nil }
        var cResult = ZhuoKeyResult()
        guard zhuo_session_step_page(sess, forward, &cResult) else { return nil }
        return convertResult(cResult)
    }

    public func toggleInputMode(_ session: OpaquePointer?) -> IMEngineResponse? {
        guard let sess = session else { return nil }
        var cResult = ZhuoKeyResult()
        guard zhuo_session_toggle_input_mode(sess, &cResult) else { return nil }
        return convertResult(cResult)
    }

    public func toggleCharset(_ session: OpaquePointer?) -> IMEngineResponse? {
        guard let sess = session else { return nil }
        var cResult = ZhuoKeyResult()
        guard zhuo_session_toggle_charset(sess, &cResult) else { return nil }
        preferences.config.charset = cResult.charset_mode == 1 ? "traditional" : "simplified"
        preferences.saveAndSyncConfig()
        return convertResult(cResult)
    }

    public func togglePunctuation(_ session: OpaquePointer?) -> IMEngineResponse? {
        guard let sess = session else { return nil }
        var cResult = ZhuoKeyResult()
        guard zhuo_session_toggle_punctuation(sess, &cResult) else { return nil }
        preferences.config.punctuation_mode = cResult.punctuation_mode == 1 ? "english" : "chinese"
        preferences.saveAndSyncConfig()
        return convertResult(cResult)
    }

    private func convertResult(_ r: ZhuoKeyResult) -> IMEngineResponse {
        let commitText: String? = (r.has_commit && r.commit_text != nil)
            ? String(cString: r.commit_text)
            : nil
        let preeditText = r.preedit_text != nil ? String(cString: r.preedit_text) : ""
        let hudBadge: String? = r.hud_badge != nil ? String(cString: r.hud_badge) : nil

        var items: [CandidateItem] = []
        let count = Int(r.candidate_count)
        if count > 0, let ptr = r.candidates {
            items.reserveCapacity(count)
            for i in 0..<count {
                let c = ptr[i]
                let text = c.text != nil ? String(cString: c.text) : ""
                let comment = c.comment != nil ? String(cString: c.comment) : ""
                items.append(CandidateItem(id: i, text: text, comment: comment))
            }
        }

        return IMEngineResponse(
            consumed: r.consumed,
            commitText: commitText,
            preeditText: preeditText,
            preeditCaretUTF16: Int(r.preedit_caret_utf16),
            candidates: items,
            highlightedIndex: Int(r.highlighted_index),
            pageIndex: Int(r.page_index),
            totalPages: Int(r.total_pages),
            hasPrevPage: r.has_prev_page,
            hasNextPage: r.has_next_page,
            isChineseMode: r.input_mode == 0,
            isChinesePunct: r.punctuation_mode == 0,
            isTraditional: r.charset_mode == 1,
            hudBadge: hudBadge
        )
    }
}
