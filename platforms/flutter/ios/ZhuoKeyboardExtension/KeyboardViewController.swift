import UIKit

final class KeyboardViewController: UIInputViewController {
  private var enginePtr: OpaquePointer?
  private var sessionPtr: OpaquePointer?
  private var isT9Mode = false
  private var isShifted = false
  private var isSymbolsMode = false
  private var isExpanded = false
  private var isChineseMode = true
  private var isTraditional = false
  private var activeT9Syllable: String?

  private var preeditLabel = UILabel()
  private var candidateScroll = UIScrollView()
  private var candidateStack = UIStackView()
  private var deckContainer = UIView()
  private var qwertyStack = UIStackView()
  private var t9Container = UIStackView()
  private var t9SyllableScroll = UIScrollView()
  private var t9SyllableStack = UIStackView()
  private var symbolsStack = UIStackView()
  private var expandedScroll = UIScrollView()
  private var expandedStack = UIStackView()
  private var letterButtons: [UIButton] = []

  private var heightConstraint: NSLayoutConstraint?

  private var bgColor = UIColor(red: 0.84, green: 0.85, blue: 0.89, alpha: 1)
  private var barColor = UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1)
  private var keyColor = UIColor.white
  private var actionKeyColor = UIColor(red: 0.74, green: 0.77, blue: 0.82, alpha: 1)
  private var accentColor = UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1)
  private var keyTextColor = UIColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1)

  override func viewDidLoad() {
    super.viewDidLoad()
    setupUI()
    initEngineIfNeeded()
    registerDarwinObserver()
    refreshToolbar()
    syncDeckVisibility()
  }

  deinit {
    unregisterDarwinObserver()
    if let s = sessionPtr {
      zhuo_session_free(s)
      sessionPtr = nil
    }
    if let e = enginePtr {
      zhuo_engine_free(e)
      enginePtr = nil
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    initEngineIfNeeded()
    syncConfigAndPhrases()
    if let s = sessionPtr {
      var res = ZhuoKeyResult()
      let appId = "com.apple.UIKit.KeyboardExtension"
      appId.withCString { cApp in
        _ = zhuo_session_activate(s, cApp, &res)
      }
      applyResult(res)
    }
  }

  override func textDidChange(_ textInput: UITextInput?) {
    super.textDidChange(textInput)
    updateAppearanceColors()
  }

  private func setupUI() {
    let hc = view.heightAnchor.constraint(equalToConstant: 266)
    hc.priority = UILayoutPriority(999)
    hc.isActive = true
    heightConstraint = hc

    let root = UIStackView()
    root.axis = .vertical
    root.spacing = 4
    root.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(root)
    NSLayoutConstraint.activate([
      root.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
      root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
      root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
      root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
    ])

    preeditLabel.font = .systemFont(ofSize: 12, weight: .medium)
    preeditLabel.textColor = accentColor
    preeditLabel.isHidden = true
    root.addArrangedSubview(preeditLabel)

    candidateScroll.showsHorizontalScrollIndicator = false
    candidateScroll.backgroundColor = barColor
    candidateScroll.layer.cornerRadius = 8
    candidateScroll.heightAnchor.constraint(equalToConstant: 42).isActive = true

    candidateStack.axis = .horizontal
    candidateStack.spacing = 6
    candidateStack.alignment = .center
    candidateStack.translatesAutoresizingMaskIntoConstraints = false
    candidateScroll.addSubview(candidateStack)
    NSLayoutConstraint.activate([
      candidateStack.topAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.topAnchor, constant: 4),
      candidateStack.bottomAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.bottomAnchor, constant: -4),
      candidateStack.leadingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.leadingAnchor, constant: 6),
      candidateStack.trailingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.trailingAnchor, constant: -6),
      candidateStack.heightAnchor.constraint(equalTo: candidateScroll.frameLayoutGuide.heightAnchor, constant: -8),
    ])
    root.addArrangedSubview(candidateScroll)

    root.addArrangedSubview(deckContainer)

    buildQwertyDeck()
    buildT9Deck()
    buildSymbolsDeck()
    buildExpandedDeck()

    for sub in [qwertyStack, t9Container, symbolsStack, expandedScroll] {
      sub.translatesAutoresizingMaskIntoConstraints = false
      deckContainer.addSubview(sub)
      NSLayoutConstraint.activate([
        sub.topAnchor.constraint(equalTo: deckContainer.topAnchor),
        sub.leadingAnchor.constraint(equalTo: deckContainer.leadingAnchor),
        sub.trailingAnchor.constraint(equalTo: deckContainer.trailingAnchor),
        sub.bottomAnchor.constraint(equalTo: deckContainer.bottomAnchor),
      ])
    }

    updateAppearanceColors()
  }

  private func updateAppearanceColors() {
    let dark = textDocumentProxy.keyboardAppearance == .dark
      || traitCollection.userInterfaceStyle == .dark
    if dark {
      bgColor = UIColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1)
      barColor = UIColor(red: 0.15, green: 0.16, blue: 0.19, alpha: 1)
      keyColor = UIColor(red: 0.23, green: 0.24, blue: 0.28, alpha: 1)
      actionKeyColor = UIColor(red: 0.17, green: 0.18, blue: 0.22, alpha: 1)
      accentColor = UIColor(red: 0.30, green: 0.55, blue: 1.0, alpha: 1)
      keyTextColor = .white
    } else {
      bgColor = UIColor(red: 0.84, green: 0.85, blue: 0.89, alpha: 1)
      barColor = UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1)
      keyColor = .white
      actionKeyColor = UIColor(red: 0.74, green: 0.77, blue: 0.82, alpha: 1)
      accentColor = UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1)
      keyTextColor = UIColor(red: 0.08, green: 0.09, blue: 0.13, alpha: 1)
    }
    view.backgroundColor = bgColor
    candidateScroll.backgroundColor = barColor
    preeditLabel.textColor = accentColor
  }

  private func buildQwertyDeck() {
    qwertyStack.axis = .vertical
    qwertyStack.spacing = 6
    qwertyStack.distribution = .fillEqually

    let rows = [
      ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
      ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
      ["z", "x", "c", "v", "b", "n", "m"],
    ]

    for (rIdx, row) in rows.enumerated() {
      let line = UIStackView()
      line.axis = .horizontal
      line.spacing = 4
      line.distribution = rIdx == 2 ? .fillProportionally : .fillEqually
      if rIdx == 2 {
        line.addArrangedSubview(makeKey("⇧", isAction: true) { [weak self] in
          self?.toggleShift()
        })
      }
      for ch in row {
        let btn = makeKey(ch, isAction: false) { [weak self] in
          self?.handleLetter(ch)
        }
        letterButtons.append(btn)
        line.addArrangedSubview(btn)
      }
      if rIdx == 2 {
        line.addArrangedSubview(makeKey("⌫", isAction: true) { [weak self] in
          self?.handleMobileKey(1)
        })
      }
      qwertyStack.addArrangedSubview(line)
    }

    let bottom = UIStackView()
    bottom.axis = .horizontal
    bottom.spacing = 4
    bottom.addArrangedSubview(makeKey("123", isAction: true) { [weak self] in
      self?.isSymbolsMode = true
      self?.syncDeckVisibility()
    })
    if needsInputModeSwitchKey {
      bottom.addArrangedSubview(makeKey("🌐", isAction: true) { [weak self] in
        self?.advanceToNextInputMode()
      })
    }
    let spaceBtn = makeKey("卓输入法", isAction: false) { [weak self] in
      self?.handleMobileKey(6)
    }
    spaceBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
    bottom.addArrangedSubview(spaceBtn)
    bottom.addArrangedSubview(makeKey("换行", isAction: true, accent: true) { [weak self] in
      self?.handleMobileKey(3)
    })
    qwertyStack.addArrangedSubview(bottom)
  }

  private func buildT9Deck() {
    t9Container.axis = .horizontal
    t9Container.spacing = 4

    t9SyllableScroll.widthAnchor.constraint(equalToConstant: 56).isActive = true
    t9SyllableStack.axis = .vertical
    t9SyllableStack.spacing = 4
    t9SyllableStack.translatesAutoresizingMaskIntoConstraints = false
    t9SyllableScroll.addSubview(t9SyllableStack)
    NSLayoutConstraint.activate([
      t9SyllableStack.topAnchor.constraint(equalTo: t9SyllableScroll.contentLayoutGuide.topAnchor),
      t9SyllableStack.bottomAnchor.constraint(equalTo: t9SyllableScroll.contentLayoutGuide.bottomAnchor),
      t9SyllableStack.leadingAnchor.constraint(equalTo: t9SyllableScroll.contentLayoutGuide.leadingAnchor),
      t9SyllableStack.trailingAnchor.constraint(equalTo: t9SyllableScroll.contentLayoutGuide.trailingAnchor),
      t9SyllableStack.widthAnchor.constraint(equalTo: t9SyllableScroll.frameLayoutGuide.widthAnchor),
    ])
    t9Container.addArrangedSubview(t9SyllableScroll)

    let center = UIStackView()
    center.axis = .vertical
    center.spacing = 6
    center.distribution = .fillEqually

    let rows: [[(String, String)]] = [
      [("1 分词", "1"), ("2 ABC", "2"), ("3 DEF", "3")],
      [("4 GHI", "4"), ("5 JKL", "5"), ("6 MNO", "6")],
      [("7 PQRS", "7"), ("8 TUV", "8"), ("9 WXYZ", "9")],
    ]
    for row in rows {
      let line = UIStackView()
      line.axis = .horizontal
      line.spacing = 4
      line.distribution = .fillEqually
      for (title, digit) in row {
        line.addArrangedSubview(makeKey(title, isAction: false) { [weak self] in
          self?.handleCharacter(digit)
        })
      }
      center.addArrangedSubview(line)
    }

    let bottom = UIStackView()
    bottom.axis = .horizontal
    bottom.spacing = 4
    bottom.addArrangedSubview(makeKey("123", isAction: true) { [weak self] in
      self?.isSymbolsMode = true
      self?.syncDeckVisibility()
    })
    if needsInputModeSwitchKey {
      bottom.addArrangedSubview(makeKey("🌐", isAction: true) { [weak self] in
        self?.advanceToNextInputMode()
      })
    }
    bottom.addArrangedSubview(makeKey("空格", isAction: false) { [weak self] in
      self?.handleMobileKey(6)
    })
    center.addArrangedSubview(bottom)
    t9Container.addArrangedSubview(center)

    let right = UIStackView()
    right.axis = .vertical
    right.spacing = 6
    right.distribution = .fillEqually
    right.widthAnchor.constraint(equalToConstant: 62).isActive = true
    right.addArrangedSubview(makeKey("⌫", isAction: true) { [weak self] in
      self?.handleMobileKey(1)
    })
    right.addArrangedSubview(makeKey("重输", isAction: true) { [weak self] in
      self?.handleMobileKey(4)
    })
    right.addArrangedSubview(makeKey("确定", isAction: true, accent: true) { [weak self] in
      self?.handleMobileKey(3)
    })
    t9Container.addArrangedSubview(right)
  }

  private func buildSymbolsDeck() {
    symbolsStack.axis = .vertical
    symbolsStack.spacing = 6
    symbolsStack.distribution = .fillEqually

    let rows = [
      ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
      ["，", "。", "？", "！", "：", "；", "“", "”", "（", "）"],
      ["@", "#", "%", "+", "-", "*", "/", "=", "_", "⌫"],
    ]
    for row in rows {
      let line = UIStackView()
      line.axis = .horizontal
      line.spacing = 4
      line.distribution = .fillEqually
      for sym in row {
        if sym == "⌫" {
          line.addArrangedSubview(makeKey("⌫", isAction: true) { [weak self] in
            self?.handleMobileKey(1)
          })
        } else {
          line.addArrangedSubview(makeKey(sym, isAction: false) { [weak self] in
            self?.textDocumentProxy.insertText(sym)
          })
        }
      }
      symbolsStack.addArrangedSubview(line)
    }

    let bottom = UIStackView()
    bottom.axis = .horizontal
    bottom.spacing = 4
    bottom.addArrangedSubview(makeKey("返回", isAction: true) { [weak self] in
      self?.isSymbolsMode = false
      self?.syncDeckVisibility()
    })
    bottom.addArrangedSubview(makeKey("空格", isAction: false) { [weak self] in
      self?.handleMobileKey(6)
    })
    bottom.addArrangedSubview(makeKey("换行", isAction: true, accent: true) { [weak self] in
      self?.handleMobileKey(3)
    })
    symbolsStack.addArrangedSubview(bottom)
  }

  private func buildExpandedDeck() {
    expandedStack.axis = .vertical
    expandedStack.spacing = 6
    expandedStack.translatesAutoresizingMaskIntoConstraints = false
    expandedScroll.addSubview(expandedStack)
    NSLayoutConstraint.activate([
      expandedStack.topAnchor.constraint(equalTo: expandedScroll.contentLayoutGuide.topAnchor, constant: 4),
      expandedStack.bottomAnchor.constraint(equalTo: expandedScroll.contentLayoutGuide.bottomAnchor, constant: -4),
      expandedStack.leadingAnchor.constraint(equalTo: expandedScroll.contentLayoutGuide.leadingAnchor, constant: 4),
      expandedStack.trailingAnchor.constraint(equalTo: expandedScroll.contentLayoutGuide.trailingAnchor, constant: -4),
      expandedStack.widthAnchor.constraint(equalTo: expandedScroll.frameLayoutGuide.widthAnchor, constant: -8),
    ])
  }

  private func syncDeckVisibility() {
    qwertyStack.isHidden = isSymbolsMode || isExpanded || isT9Mode
    t9Container.isHidden = isSymbolsMode || isExpanded || !isT9Mode
    symbolsStack.isHidden = !isSymbolsMode || isExpanded
    expandedScroll.isHidden = !isExpanded
  }

  private func refreshToolbar() {
    candidateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    candidateStack.addArrangedSubview(makeChip(isChineseMode ? "中" : "英") { [weak self] in
      guard let self, let s = self.sessionPtr else { return }
      var res = ZhuoKeyResult()
      if zhuo_session_toggle_input_mode(s, &res) {
        self.applyResult(res)
      }
    })
    candidateStack.addArrangedSubview(makeChip(isTraditional ? "繁" : "简") { [weak self] in
      guard let self, let s = self.sessionPtr else { return }
      var res = ZhuoKeyResult()
      if zhuo_session_toggle_charset(s, &res) {
        self.applyResult(res)
      }
    })
    candidateStack.addArrangedSubview(makeChip(isT9Mode ? "26键" : "9键") { [weak self] in
      guard let self, let s = self.sessionPtr else { return }
      self.isT9Mode.toggle()
      self.activeT9Syllable = nil
      zhuo_session_set_t9(s, self.isT9Mode)
      self.syncDeckVisibility()
      self.refreshToolbar()
    })
  }

  private func toggleShift() {
    isShifted.toggle()
    for b in letterButtons {
      let current = b.title(for: .normal) ?? ""
      b.setTitle(isShifted ? current.uppercased() : current.lowercased(), for: .normal)
    }
  }

  private func handleLetter(_ ch: String) {
    let out = isShifted ? ch.uppercased() : ch
    if isShifted {
      isShifted = false
      for b in letterButtons {
        let current = b.title(for: .normal) ?? ""
        b.setTitle(current.lowercased(), for: .normal)
      }
    }
    handleCharacter(out)
  }

  private func handleCharacter(_ ch: String) {
    guard let s = sessionPtr, let scalar = ch.unicodeScalars.first else {
      textDocumentProxy.insertText(ch)
      return
    }
    var ev = ZhuoKeyEvent(
      platform: UInt8(ZHUO_PLATFORM_MOBILE.rawValue),
      kind: UInt8(ZHUO_KEY_DOWN.rawValue),
      raw_keycode: 0,
      unicode: scalar.value,
      modifiers: 0,
      timestamp_ms: UInt64(Date().timeIntervalSince1970 * 1000),
      tz_offset_minutes: Int16(TimeZone.current.secondsFromGMT() / 60)
    )
    var res = ZhuoKeyResult()
    if zhuo_session_process_key(s, &ev, &res), res.consumed {
      applyResult(res)
    } else {
      textDocumentProxy.insertText(ch)
    }
  }

  private func handleMobileKey(_ rawKeycode: UInt32) {
    guard let s = sessionPtr else {
      if rawKeycode == 1 {
        textDocumentProxy.deleteBackward()
      } else if rawKeycode == 6 {
        textDocumentProxy.insertText(" ")
      } else if rawKeycode == 3 {
        textDocumentProxy.insertText("\n")
      }
      return
    }
    var ev = ZhuoKeyEvent(
      platform: UInt8(ZHUO_PLATFORM_MOBILE.rawValue),
      kind: UInt8(ZHUO_KEY_DOWN.rawValue),
      raw_keycode: rawKeycode,
      unicode: 0,
      modifiers: 0,
      timestamp_ms: UInt64(Date().timeIntervalSince1970 * 1000),
      tz_offset_minutes: Int16(TimeZone.current.secondsFromGMT() / 60)
    )
    var res = ZhuoKeyResult()
    if zhuo_session_process_key(s, &ev, &res), res.consumed {
      applyResult(res)
    } else if rawKeycode == 1 {
      textDocumentProxy.deleteBackward()
    } else if rawKeycode == 6 {
      textDocumentProxy.insertText(" ")
    } else if rawKeycode == 3 {
      textDocumentProxy.insertText("\n")
    }
  }

  private func applyResult(_ res: ZhuoKeyResult) {
    isChineseMode = res.input_mode == 0
    isTraditional = res.charset_mode == 1

    if res.has_commit, let ptr = res.commit_text {
      textDocumentProxy.insertText(String(cString: ptr))
    }

    let preedit = res.preedit_text != nil ? String(cString: res.preedit_text) : ""
    if preedit.isEmpty {
      textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
      preeditLabel.isHidden = true
      isExpanded = false
      activeT9Syllable = nil
      refreshToolbar()
    } else {
      let caret = Int(res.preedit_caret_utf16)
      textDocumentProxy.setMarkedText(preedit, selectedRange: NSRange(location: caret, length: 0))
      preeditLabel.text = preedit
      preeditLabel.isHidden = false
      renderCandidates(res)
    }
    renderT9Syllables(hasPreedit: !preedit.isEmpty)
    syncDeckVisibility()
  }

  private func renderCandidates(_ res: ZhuoKeyResult) {
    candidateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    let count = Int(res.candidate_count)
    if count > 0, let ptr = res.candidates {
      for i in 0..<count {
        let item = ptr[i]
        let title = item.text != nil ? String(cString: item.text) : ""
        let highlighted = i == Int(res.highlighted_index)
        let btn = makeChip(title, active: highlighted) { [weak self] in
          guard let self, let s = self.sessionPtr else { return }
          var next = ZhuoKeyResult()
          if zhuo_session_select_candidate(s, UInt32(i), &next) {
            self.applyResult(next)
          }
        }
        candidateStack.addArrangedSubview(btn)
      }
    }
    candidateStack.addArrangedSubview(makeChip(isExpanded ? "收起" : "更多") { [weak self] in
      guard let self else { return }
      self.isExpanded.toggle()
      if self.isExpanded {
        self.renderExpandedCandidates()
      }
      self.syncDeckVisibility()
    })
  }

  private func renderExpandedCandidates() {
    expandedStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    guard let s = sessionPtr else { return }
    var count: UInt32 = 0
    guard let ptr = zhuo_session_peek_candidates(s, 0, 80, &count), count > 0 else { return }

    var rowStack: UIStackView?
    for i in 0..<Int(count) {
      if i % 4 == 0 {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 6
        row.distribution = .fillEqually
        expandedStack.addArrangedSubview(row)
        rowStack = row
      }
      let title = ptr[i].text != nil ? String(cString: ptr[i].text) : ""
      let btn = makeKey(title, isAction: false) { [weak self] in
        guard let self, let sess = self.sessionPtr else { return }
        var res = ZhuoKeyResult()
        if zhuo_session_select_candidate_at(sess, UInt32(i), &res) {
          self.isExpanded = false
          self.applyResult(res)
        }
      }
      btn.heightAnchor.constraint(equalToConstant: 38).isActive = true
      rowStack?.addArrangedSubview(btn)
    }
  }

  private func renderT9Syllables(hasPreedit: Bool) {
    t9SyllableStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    guard isT9Mode && hasPreedit, let s = sessionPtr,
          let jsonPtr = zhuo_session_get_t9_syllables_json(s) else { return }
    defer { zhuo_string_free(jsonPtr) }
    let raw = String(cString: jsonPtr)
    guard let data = raw.data(using: .utf8),
          let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else { return }

    for syl in arr {
      let selected = syl == activeT9Syllable
      let btn = makeChip(syl, active: selected) { [weak self] in
        guard let self, let sess = self.sessionPtr else { return }
        self.activeT9Syllable = (self.activeT9Syllable == syl) ? nil : syl
        var res = ZhuoKeyResult()
        syl.withCString { cSyl in
          _ = zhuo_session_filter_t9_syllable(sess, cSyl, &res)
        }
        self.applyResult(res)
      }
      t9SyllableStack.addArrangedSubview(btn)
    }
  }

  private func makeKey(_ title: String, isAction: Bool, accent: Bool = false, action: @escaping () -> Void) -> UIButton {
    let btn = UIButton(type: .system)
    btn.setTitle(title, for: .normal)
    btn.titleLabel?.font = .systemFont(ofSize: title.count > 2 ? 12 : 16, weight: .medium)
    btn.setTitleColor(accent ? .white : keyTextColor, for: .normal)
    btn.backgroundColor = accent ? accentColor : (isAction ? actionKeyColor : keyColor)
    btn.layer.cornerRadius = 7
    btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return btn
  }

  private func makeChip(_ title: String, active: Bool = false, action: @escaping () -> Void) -> UIButton {
    let btn = UIButton(type: .system)
    btn.setTitle(title, for: .normal)
    btn.titleLabel?.font = .systemFont(ofSize: 14, weight: active ? .semibold : .regular)
    btn.setTitleColor(active ? .white : keyTextColor, for: .normal)
    btn.backgroundColor = active ? accentColor : keyColor
    btn.layer.cornerRadius = 8
    btn.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
    btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return btn
  }

  private func initEngineIfNeeded() {
    if enginePtr != nil && sessionPtr != nil { return }
    let userDir = ZhuoSharedPaths.sharedUserDir()
    let sysDict = ZhuoSharedPaths.sharedSystemDictURL()
    let bundledSeed = Bundle.main.url(forResource: "seed", withExtension: "zdict")
    let dictURL: URL?
    if ZhuoSharedPaths.isValidDict(at: sysDict) {
      dictURL = sysDict
    } else if let seed = bundledSeed, ZhuoSharedPaths.isValidDict(at: seed) {
      dictURL = seed
    } else {
      dictURL = nil
    }
    guard let chosenDict = dictURL else { return }
    enginePtr = chosenDict.path.withCString { cDict in
      userDir.path.withCString { cDir in
        zhuo_engine_new(cDict, cDir)
      }
    }
    if let eng = enginePtr {
      sessionPtr = zhuo_session_new(eng)
      syncConfigAndPhrases()
    }
  }

  private func syncConfigAndPhrases() {
    guard let eng = enginePtr else { return }
    let userDir = ZhuoSharedPaths.sharedUserDir()
    let cfgURL = userDir.appendingPathComponent("config.json")
    if let raw = try? String(contentsOf: cfgURL, encoding: .utf8) {
      raw.withCString { cJson in
        _ = zhuo_engine_set_config_json(eng, cJson)
      }
      if let data = raw.data(using: .utf8),
         let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
         let layout = obj["default_layout"] as? String {
        isT9Mode = (layout == "t9")
        if let s = sessionPtr {
          zhuo_session_set_t9(s, isT9Mode)
        }
        syncDeckVisibility()
      }
    }
    let cpURL = userDir.appendingPathComponent("custom_phrases.tsv")
    if let tsv = try? String(contentsOf: cpURL, encoding: .utf8) {
      tsv.withCString { cTsv in
        _ = zhuo_engine_reload_custom_phrases(eng, cTsv)
      }
    }
  }

  private func registerDarwinObserver() {
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    let observer = Unmanaged.passUnretained(self).toOpaque()
    CFNotificationCenterAddObserver(
      center,
      observer,
      { _, obs, _, _, _ in
        guard let obs else { return }
        let ctrl = Unmanaged<KeyboardViewController>.fromOpaque(obs).takeUnretainedValue()
        DispatchQueue.main.async {
          ctrl.syncConfigAndPhrases()
        }
      },
      ZhuoSharedPaths.configNotificationName as CFString,
      nil,
      .deliverImmediately
    )
  }

  private func unregisterDarwinObserver() {
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    let observer = Unmanaged.passUnretained(self).toOpaque()
    CFNotificationCenterRemoveObserver(
      center,
      observer,
      CFNotificationName(ZhuoSharedPaths.configNotificationName as CFString),
      nil
    )
  }
}
