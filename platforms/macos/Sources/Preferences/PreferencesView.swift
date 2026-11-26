import AppKit
import SwiftUI
import UniformTypeIdentifiers

public enum PreferencesTab: String, CaseIterable, Identifiable, Sendable {
    case general = "常规"
    case pinyin = "拼音与双拼"
    case smart = "智能输入"
    case lexicon = "词库与迁移"
    case phrases = "自定义短语"
    case appearance = "外观与快捷键"
    case screenshot = "截图"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .general: return "gearshape"
        case .pinyin: return "character.book.closed"
        case .smart: return "sparkles"
        case .lexicon: return "tray.and.arrow.down"
        case .phrases: return "text.badge.plus"
        case .appearance: return "paintbrush"
        case .screenshot: return "camera.viewfinder"
        }
    }
}

@MainActor
public final class PreferencesWindowController {
    public static let shared = PreferencesWindowController()

    private var window: NSWindow?
    private var selectedTab: PreferencesTab = .general

    private init() {}

    public func show(initialTab: PreferencesTab = .general) {
        self.selectedTab = initialTab
        if let win = window {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = PreferencesRootView(
            store: ZhuoEngineBridge.shared.preferences,
            initialTab: initialTab
        )
        let hosting = NSHostingController(rootView: rootView)
        let win = NSWindow(contentViewController: hosting)
        win.title = "卓输入法偏好设置"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.setContentSize(NSSize(width: 740, height: 520))
        win.center()
        win.isReleasedWhenClosed = false
        self.window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct PreferencesRootView: View {
    @Bindable var store: PreferencesStore
    @State private var activeTab: PreferencesTab

    init(store: PreferencesStore, initialTab: PreferencesTab) {
        self.store = store
        self._activeTab = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationSplitView {
            List(PreferencesTab.allCases, selection: $activeTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            ScrollView {
                detailContent
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: store.config) { _, _ in store.saveAndSyncConfig() }
    }

    @ViewBuilder
    private var detailContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch activeTab {
            case .general:
                GeneralSettingsView(store: store)
            case .pinyin:
                PinyinSettingsView(store: store)
            case .smart:
                SmartInputSettingsView(store: store)
            case .lexicon:
                LexiconSettingsView(store: store)
            case .phrases:
                CustomPhrasesSettingsView(store: store)
            case .appearance:
                AppearanceSettingsView(store: store)
            case .screenshot:
                ScreenshotSettingsView(store: store)
            }
        }
    }
}

private struct GeneralSettingsView: View {
    @Bindable var store: PreferencesStore
    @State private var newBundleId = ""

    var body: some View {
        Text("常规设置").font(.title2).bold()

        GroupBox("输入与切换") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("按 Shift 切换中英文时", selection: $store.config.shift_toggle_action) {
                    ForEach(ShiftToggleOption.allCases) { opt in
                        Text(opt.displayName).tag(opt)
                    }
                }
                Stepper("每页候选词个数：\(store.config.page_size)", value: $store.config.page_size, in: 5...9)
                Toggle("切换中/英或简/繁时显示浮动提示徽标", isOn: $store.config.show_hud_badge)
            }
            .padding(8)
        }

        GroupBox("分应用自动切换英文模式（Bundle ID）") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(store.config.ascii_default_apps, id: \.self) { appId in
                    HStack {
                        Text(appId).font(.system(.body, design: .monospaced))
                        Spacer()
                        Button("移除") {
                            store.config.ascii_default_apps.removeAll { $0 == appId }
                            store.saveAndSyncConfig()
                        }
                    }
                }
                HStack {
                    TextField("例如 com.apple.dt.Xcode", text: $newBundleId)
                        .textFieldStyle(.roundedBorder)
                    Button("添加") {
                        let trimmed = newBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty && !store.config.ascii_default_apps.contains(trimmed) {
                            store.config.ascii_default_apps.append(trimmed)
                            store.saveAndSyncConfig()
                            newBundleId = ""
                        }
                    }
                }
            }
            .padding(8)
        }
    }
}

private struct PinyinSettingsView: View {
    @Bindable var store: PreferencesStore

    private let fuzzyOptions: [(String, UInt32)] = [
        ("z = zh", 1 << 0),
        ("c = ch", 1 << 1),
        ("s = sh", 1 << 2),
        ("n = l", 1 << 3),
        ("f = h", 1 << 4),
        ("r = l", 1 << 5),
        ("k = g", 1 << 6),
        ("an = ang", 1 << 7),
        ("en = eng", 1 << 8),
        ("in = ing", 1 << 9),
        ("ian = iang", 1 << 10),
        ("uan = uang", 1 << 11),
    ]

    var body: some View {
        Text("拼音与双拼").font(.title2).bold()

        GroupBox("输入方案") {
            Picker("拼音方案", selection: $store.config.pinyin_schema) {
                ForEach(PinyinSchemaOption.allCases) { schema in
                    Text(schema.displayName).tag(schema)
                }
            }
            .padding(8)
        }

        GroupBox("模糊音设置") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                ForEach(fuzzyOptions, id: \.1) { label, mask in
                    Toggle(label, isOn: Binding(
                        get: { (store.config.fuzzy_flags & mask) != 0 },
                        set: { enabled in
                            if enabled {
                                store.config.fuzzy_flags |= mask
                            } else {
                                store.config.fuzzy_flags &= ~mask
                            }
                        }
                    ))
                }
            }
            .padding(8)
        }
    }
}

private struct SmartInputSettingsView: View {
    @Bindable var store: PreferencesStore

    var body: some View {
        Text("智能输入").font(.title2).bold()

        GroupBox("效率与标点") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("智能数字标点（数字后紧跟 . 或 : 保持半角，如 3.14、14:30）", isOn: $store.config.smart_numeric_punct)
                Toggle("启用简拼 / 超级简拼（如 sgsrf -> 搜狗输入法）", isOn: $store.config.enable_abbrev_pinyin)
                Toggle("智能拼写纠错（自动容错按键换位、误触与漏按，如 ygno -> 用）", isOn: $store.config.enable_typo_correction)
                Toggle("启用 v 模式（v12*34 计算、v123.4 大写金额、vGitHub 英文直通）", isOn: $store.config.enable_v_mode)
                Toggle("启用动态日期时间宏（rq 日期、sj 时间、xq 星期）", isOn: $store.config.enable_macros)
                Toggle("驼峰英文自动保留原词候选", isOn: $store.config.auto_english_camelcase)
                Toggle("英文候选与联想（输入的英文进入候选并记忆，如 windows、wind → windows）", isOn: $store.config.enable_english_candidates)
            }
            .padding(8)
        }
    }
}

private struct LexiconSettingsView: View {
    @Bindable var store: PreferencesStore

    var body: some View {
        Text("词库与迁移").font(.title2).bold()

        GroupBox("本地词库统计（纯本地存储，零云端上传）") {
            VStack(alignment: .leading, spacing: 6) {
                Text("系统词库词条数：\(store.stats.systemEntries)")
                Text("系统 Bigram 搭配：\(store.stats.systemBigrams)")
                Text("用户自学习词条：\(store.stats.userWords)（累计上屏 \(store.stats.userCommits) 次）")
                Text("用户上下文 Bigram：\(store.stats.userBigrams)")
                Text("自定义短语数：\(store.stats.customPhrases)")
            }
            .padding(8)
        }

        GroupBox("导入与备份") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Button("导入搜狗 .scel / Rime .yaml / .tsv 词库…") {
                        pickAndImportFile()
                    }
                    Button("导出用户词库 (.tsv)…") {
                        exportUserLexicon()
                    }
                    Button("清空用户自学习记录", role: .destructive) {
                        ZhuoEngineBridge.shared.resetUserDict()
                        store.statusMessage = "已清空用户词库"
                    }
                }
                if !store.statusMessage.isEmpty {
                    Text(store.statusMessage)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(8)
        }
    }

    private func pickAndImportFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "scel") ?? .data,
            UTType(filenameExtension: "yaml") ?? .plainText,
            UTType(filenameExtension: "tsv") ?? .tabSeparatedText,
            .plainText,
        ]
        if panel.runModal() == .OK, let url = panel.url {
            store.statusMessage = ZhuoEngineBridge.shared.importLexiconFile(url: url)
        }
    }

    private func exportUserLexicon() {
        guard let tsv = ZhuoEngineBridge.shared.exportUserTSV() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "zhuo_user_lexicon.tsv"
        if panel.runModal() == .OK, let url = panel.url {
            try? tsv.write(to: url, atomically: true, encoding: .utf8)
            store.statusMessage = "已导出至 \(url.lastPathComponent)"
        }
    }
}

private struct CustomPhrasesSettingsView: View {
    @Bindable var store: PreferencesStore
    @State private var code = ""
    @State private var text = ""

    var body: some View {
        Text("自定义短语").font(.title2).bold()

        GroupBox("新增短语") {
            HStack {
                TextField("缩写 (如 yx)", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                TextField("上屏文本", text: $text)
                    .textFieldStyle(.roundedBorder)
                Button("添加") {
                    let c = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !c.isEmpty && !t.isEmpty {
                        store.customPhrases.append(CustomPhraseEntry(code: c, text: t, rank: 1))
                        store.saveCustomPhrases()
                        code = ""
                        text = ""
                    }
                }
            }
            .padding(8)
        }

        GroupBox("已配置短语") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(store.customPhrases) { item in
                    HStack {
                        Text(item.code)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 80, alignment: .leading)
                        Text(item.text)
                        Spacer()
                        Button("删除") {
                            store.customPhrases.removeAll { $0.id == item.id }
                            store.saveCustomPhrases()
                        }
                    }
                }
            }
            .padding(8)
        }
    }
}

private struct ScreenshotSettingsView: View {
    @Bindable var store: PreferencesStore
    private let coordinator = ScreenshotCoordinator.shared

    var body: some View {
        Text("截图").font(.title2).bold()

        GroupBox("快捷键") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("启用截图功能（全局快捷键，在任意应用中可用）", isOn: $store.config.screenshot_enabled)

                HStack(spacing: 10) {
                    Text("截图快捷键")
                    ShortcutRecorderView(shortcut: $store.config.screenshot_shortcut)
                        .frame(width: 150, height: 26)
                    Button("恢复默认") {
                        store.config.screenshot_shortcut = .default
                    }
                    Text("需同时包含两个修饰键（如 ⌃⌥、⌘⇧）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let warning = coordinator.registrationWarning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if let effective = coordinator.effectiveShortcut,
                   effective != store.config.screenshot_shortcut
                {
                    Text("当前生效：\(effective.displayString)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    Button("立即截图") {
                        coordinator.beginCapture()
                    }
                    .disabled(!store.config.screenshot_enabled)
                    Text(coordinator.effectiveShortcut.map { "在任意应用中按 \($0.displayString) 即可截图" }
                        ?? "快捷键未生效，请检查是否被其他应用占用")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(8)
        }

        GroupBox("截图行为") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("按 Enter / 点击完成时", selection: $store.config.screenshot_action) {
                    ForEach(ScreenshotAction.allCases) { action in
                        Text(action.displayName).tag(action)
                    }
                }
                Toggle("鼠标悬停时高亮窗口（单击直接选中整个窗口）", isOn: $store.config.screenshot_highlight_windows)
                Toggle("复制到剪贴板时播放提示音", isOn: $store.config.screenshot_play_sound)
            }
            .padding(8)
        }

        GroupBox("屏幕录制权限") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: coordinator.permissionGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(coordinator.permissionGranted ? .green : .orange)
                    Text(coordinator.permissionGranted
                        ? "已授权；截图仅在本地处理，不会上传"
                        : "未授权；首次截图时系统会请求权限")
                }
                HStack(spacing: 10) {
                    Button("打开系统设置") {
                        ScreenshotPermission.openSystemSettings()
                    }
                    Button("重新检查权限") {
                        coordinator.refreshPermission()
                    }
                }
                Text("提示：在“系统设置 → 隐私与安全性 → 屏幕录制”中勾选“卓输入法”。授权后如果仍无法截图，请退出并重新打开输入法。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
        }
        .onAppear {
            coordinator.refreshPermission()
        }

        GroupBox("操作说明") {
            VStack(alignment: .leading, spacing: 4) {
                Text("• 拖拽选择区域，或单击高亮的窗口直接选中整个窗口")
                Text("• 拖拽选区内部移动，拖拽边缘 / 角点缩放")
                Text("• 工具栏：矩形 / 椭圆 / 箭头 / 画笔 / 马赛克 / 文字，⌘Z 撤销")
                Text("• Enter 或双击选区完成；⌘C 复制；⌘S 保存为 PNG；Esc 取消")
                Text("• 快捷键：V 选择/移动，R 矩形，O 椭圆，A 箭头，P 画笔，M 马赛克，T 文字")
            }
            .font(.callout)
            .padding(8)
        }
    }
}

private struct AppearanceSettingsView: View {
    @Bindable var store: PreferencesStore

    var body: some View {
        Text("外观与快捷键").font(.title2).bold()

        GroupBox("候选窗样式") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("排列方向", selection: $store.config.candidate_orientation) {
                    ForEach(CandidateOrientationOption.allCases) { o in
                        Text(o.displayName).tag(o)
                    }
                }
                .pickerStyle(.segmented)

                Picker("主题皮肤", selection: $store.config.candidate_theme) {
                    ForEach(CandidateThemeOption.allCases) { t in
                        Text(t.displayName).tag(t)
                    }
                }

                Slider(value: $store.config.candidate_font_size, in: 12...22, step: 1) {
                    Text("字体大小：\(Int(store.config.candidate_font_size)) pt")
                }

                Text("实时预览：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                CandidateBarView(
                    response: IMEngineResponse(
                        consumed: true,
                        commitText: nil,
                        preeditText: "zhuo'shu'ru'fa",
                        preeditCaretUTF16: 14,
                        candidates: [
                            CandidateItem(id: 0, text: "卓输入法", comment: ""),
                            CandidateItem(id: 1, text: "卓", comment: ""),
                            CandidateItem(id: 2, text: "拙", comment: ""),
                        ],
                        highlightedIndex: 0,
                        pageIndex: 0,
                        totalPages: 2,
                        hasPrevPage: false,
                        hasNextPage: true,
                        isChineseMode: true,
                        isChinesePunct: true,
                        isTraditional: false,
                        hudBadge: nil
                    ),
                    orientation: store.config.candidate_orientation,
                    theme: store.config.candidate_theme,
                    fontSize: store.config.candidate_font_size,
                    onSelectCandidate: { _ in },
                    onStepPage: { _ in }
                )
            }
            .padding(8)
        }

        GroupBox("常用快捷键与光标导航") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("左右方向键", selection: $store.config.arrow_keys_mode) {
                    ForEach(ArrowKeysModeOption.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("• 单击 Shift：中 / 英文快速切换")
                    Text("• Ctrl + .：中 / 英文标点切换")
                    Text("• Ctrl + Shift + F：简体 / 繁体切换")
                    Text("• Option + ← / →：在拼音串中逐字母移动光标（Home / End 跳至首尾）")
                    Text("• Delete / Backspace：前向 / 后向编辑光标处拼音")
                    Text("• - / = 或 [ / ]：候选词翻页")
                    Text("• Ctrl + Backspace / Cmd + Backspace：删除/屏蔽当前高亮候选词")
                    Text("• Enter：直接上屏原始英文串；Esc：清空当前拼音")
                }
            }
            .padding(8)
        }
    }
}
