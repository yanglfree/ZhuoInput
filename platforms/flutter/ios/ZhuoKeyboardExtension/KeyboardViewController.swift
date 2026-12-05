import UIKit

private struct KeyboardPalette {
  let background: UIColor
  let headerBackground: UIColor
  let separator: UIColor
  let keyBackground: UIColor
  let keyHighlighted: UIColor
  let actionKeyBackground: UIColor
  let actionKeyHighlighted: UIColor
  let railBackground: UIColor
  let railDivider: UIColor
  let accent: UIColor
  let accentHighlighted: UIColor
  let textPrimary: UIColor
  let textSecondary: UIColor
  let candidateHighlight: UIColor
  let shadowColor: UIColor

  static let dark = KeyboardPalette(
    background: UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1),
    headerBackground: UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1),
    separator: UIColor(white: 1.0, alpha: 0.08),
    keyBackground: UIColor(red: 0.27, green: 0.27, blue: 0.29, alpha: 1),
    keyHighlighted: UIColor(red: 0.37, green: 0.37, blue: 0.40, alpha: 1),
    actionKeyBackground: UIColor(red: 0.18, green: 0.18, blue: 0.20, alpha: 1),
    actionKeyHighlighted: UIColor(red: 0.26, green: 0.26, blue: 0.29, alpha: 1),
    railBackground: UIColor(red: 0.17, green: 0.17, blue: 0.19, alpha: 1),
    railDivider: UIColor(white: 1.0, alpha: 0.08),
    accent: UIColor(red: 0.18, green: 0.49, blue: 0.96, alpha: 1),
    accentHighlighted: UIColor(red: 0.12, green: 0.40, blue: 0.86, alpha: 1),
    textPrimary: .white,
    textSecondary: UIColor(white: 1.0, alpha: 0.50),
    candidateHighlight: UIColor(red: 0.38, green: 0.65, blue: 1.0, alpha: 1),
    shadowColor: UIColor(white: 0.0, alpha: 0.45)
  )

  static let light = KeyboardPalette(
    background: UIColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1),
    headerBackground: UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1),
    separator: UIColor(white: 0.0, alpha: 0.10),
    keyBackground: .white,
    keyHighlighted: UIColor(red: 0.89, green: 0.90, blue: 0.93, alpha: 1),
    actionKeyBackground: UIColor(red: 0.70, green: 0.73, blue: 0.78, alpha: 1),
    actionKeyHighlighted: UIColor(red: 0.61, green: 0.65, blue: 0.71, alpha: 1),
    railBackground: UIColor(red: 0.88, green: 0.89, blue: 0.92, alpha: 1),
    railDivider: UIColor(white: 0.0, alpha: 0.08),
    accent: UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1),
    accentHighlighted: UIColor(red: 0.11, green: 0.31, blue: 0.78, alpha: 1),
    textPrimary: UIColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1),
    textSecondary: UIColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 0.46),
    candidateHighlight: UIColor(red: 0.11, green: 0.34, blue: 0.85, alpha: 1),
    shadowColor: UIColor(white: 0.0, alpha: 0.22)
  )
}

private enum KeyStyle {
  case primary
  case action
  case accent
}

/// Reusable tactile keyboard keycap with adaptive dark/light theming and optional corner digit.
private final class ThemedKeyButton: UIButton {
  let keyStyle: KeyStyle
  private var currentPalette: KeyboardPalette = .dark
  private var cornerLabel: UILabel?
  var onTap: (() -> Void)?

  init(
    title: String? = nil,
    cornerText: String? = nil,
    symbolName: String? = nil,
    fontSize: CGFloat = 17,
    fontWeight: UIFont.Weight = .medium,
    style: KeyStyle = .primary,
    onTap: (() -> Void)? = nil
  ) {
    self.keyStyle = style
    self.onTap = onTap
    super.init(frame: .zero)

    layer.cornerRadius = 7
    layer.shadowOffset = CGSize(width: 0, height: 1)
    layer.shadowRadius = 0.5
    layer.shadowOpacity = 1
    clipsToBounds = false
    translatesAutoresizingMaskIntoConstraints = false

    if let symbolName {
      let cfg = UIImage.SymbolConfiguration(pointSize: fontSize, weight: .medium)
      setImage(UIImage(systemName: symbolName, withConfiguration: cfg), for: .normal)
    } else if let title {
      setTitle(title, for: .normal)
      titleLabel?.font = .systemFont(ofSize: fontSize, weight: fontWeight)
      titleLabel?.adjustsFontSizeToFitWidth = true
      titleLabel?.minimumScaleFactor = 0.75
    }

    if let cornerText {
      let badge = UILabel()
      badge.text = cornerText
      badge.font = .systemFont(ofSize: 10, weight: .regular)
      badge.isUserInteractionEnabled = false
      badge.translatesAutoresizingMaskIntoConstraints = false
      addSubview(badge)
      NSLayoutConstraint.activate([
        badge.topAnchor.constraint(equalTo: topAnchor, constant: 3),
        badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
      ])
      cornerLabel = badge
    }

    addAction(UIAction { [weak self] _ in
      self?.onTap?()
    }, for: .touchUpInside)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isHighlighted: Bool {
    didSet {
      updateFillColor()
    }
  }

  func apply(palette: KeyboardPalette) {
    currentPalette = palette
    let fg: UIColor = (keyStyle == .accent) ? .white : palette.textPrimary
    setTitleColor(fg, for: .normal)
    tintColor = fg
    cornerLabel?.textColor = palette.textSecondary
    layer.shadowColor = palette.shadowColor.cgColor
    updateFillColor()
  }

  private func updateFillColor() {
    switch keyStyle {
    case .primary:
      backgroundColor = isHighlighted ? currentPalette.keyHighlighted : currentPalette.keyBackground
    case .action:
      backgroundColor = isHighlighted
        ? currentPalette.actionKeyHighlighted
        : currentPalette.actionKeyBackground
    case .accent:
      backgroundColor = isHighlighted ? currentPalette.accentHighlighted : currentPalette.accent
    }
  }
}

final class KeyboardViewController: UIInputViewController {
  private static let idleHeight: CGFloat = 264
  private static let composingHeight: CGFloat = 286
  private static let idlePuncts: [String] = ["，", "。", "？", "！", "、", "：", "；", "…", "@", "~"]
  private static let layoutPrefKey = "zhuo.keyboard.preferredChineseIsT9"

  private var enginePtr: OpaquePointer?
  private var sessionPtr: OpaquePointer?

  private var isT9Mode = false
  private var preferredChineseIsT9 = false
  private var userToggledLayout = false
  private var lastConfigRaw: String?

  private var isShifted = false
  private var isSymbolsMode = false
  private var isExpanded = false
  private var isChineseMode = true
  private var isTraditional = false
  private var isComposing = false
  private var activeT9Syllable: String?

  private var palette: KeyboardPalette = .dark
  private var themedKeys: [ThemedKeyButton] = []
  private var letterButtons: [ThemedKeyButton] = []

  // Dynamic action buttons that adapt labels between idle and composing states
  private var t9ConfirmButton: ThemedKeyButton?
  private var t9ClearOrPunctButton: ThemedKeyButton?
  private var t9LangButton: ThemedKeyButton?
  private var t9SpaceButton: ThemedKeyButton?
  private var qwertyConfirmButton: ThemedKeyButton?
  private var qwertyLangButton: ThemedKeyButton?
  private var qwertyShiftButton: ThemedKeyButton?

  // Header UI
  private let headerContainer = UIView()
  private let preeditContainer = UIView()
  private let preeditLabel = UILabel()
  private let preeditSeparator = UIView()
  private let topBarContainer = UIView()
  private let candidateScroll = UIScrollView()
  private let candidateStack = UIStackView()
  private let rightBarButton = UIButton(type: .system)
  private let headerBottomSeparator = UIView()

  // Decks
  private let deckContainer = UIView()
  private let qwertyStack = UIStackView()
  private let t9RootView = UIView()
  private let t9RailContainer = UIView()
  private let t9LeftScroll = UIScrollView()
  private let t9LeftStack = UIStackView()
  private let symbolsStack = UIStackView()
  private let expandedScroll = UIScrollView()
  private let expandedStack = UIStackView()

  private var heightConstraint: NSLayoutConstraint?
  private var backspaceTimer: Timer?

  override func viewDidLoad() {
    super.viewDidLoad()
    loadPersistedLayoutPreference()
    palette = resolvedPalette()
    setupUI()
    initEngineIfNeeded()
    registerDarwinObserver()
    applyTheme()
    refreshHeaderIdle()
    renderT9LeftRail()
    syncDynamicKeyLabels()
    syncDeckVisibility()
  }

  deinit {
    stopBackspaceRepeat()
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
    loadPersistedLayoutPreference()
    initEngineIfNeeded()
    syncConfigAndPhrases()
    applyTheme()
    if let s = sessionPtr {
      zhuo_session_set_t9(s, isT9Mode)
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
    applyTheme()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    applyTheme()
  }

  // MARK: - UI Setup

  private func setupUI() {
    let hc = view.heightAnchor.constraint(equalToConstant: Self.idleHeight)
    hc.priority = UILayoutPriority(999)
    hc.isActive = true
    heightConstraint = hc

    let root = UIStackView()
    root.axis = .vertical
    root.spacing = 4
    root.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(root)
    NSLayoutConstraint.activate([
      root.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
      root.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      root.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
    ])

    // Header: compact preedit strip (hidden when idle) + 40pt toolbar/candidate strip
    let headerStack = UIStackView()
    headerStack.axis = .vertical
    headerStack.spacing = 0
    headerStack.translatesAutoresizingMaskIntoConstraints = false
    headerContainer.addSubview(headerStack)
    NSLayoutConstraint.activate([
      headerStack.topAnchor.constraint(equalTo: headerContainer.topAnchor),
      headerStack.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
      headerStack.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
      headerStack.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),
    ])

    preeditContainer.translatesAutoresizingMaskIntoConstraints = false
    preeditContainer.heightAnchor.constraint(equalToConstant: 22).isActive = true
    preeditContainer.setContentHuggingPriority(.required, for: .vertical)
    preeditContainer.isHidden = true

    preeditLabel.font = .systemFont(ofSize: 13, weight: .medium)
    preeditLabel.lineBreakMode = .byTruncatingHead
    preeditLabel.translatesAutoresizingMaskIntoConstraints = false
    preeditContainer.addSubview(preeditLabel)

    preeditSeparator.translatesAutoresizingMaskIntoConstraints = false
    preeditContainer.addSubview(preeditSeparator)

    NSLayoutConstraint.activate([
      preeditLabel.leadingAnchor.constraint(equalTo: preeditContainer.leadingAnchor, constant: 12),
      preeditLabel.trailingAnchor.constraint(equalTo: preeditContainer.trailingAnchor, constant: -12),
      preeditLabel.centerYAnchor.constraint(equalTo: preeditContainer.centerYAnchor),
      preeditSeparator.leadingAnchor.constraint(equalTo: preeditContainer.leadingAnchor),
      preeditSeparator.trailingAnchor.constraint(equalTo: preeditContainer.trailingAnchor),
      preeditSeparator.bottomAnchor.constraint(equalTo: preeditContainer.bottomAnchor),
      preeditSeparator.heightAnchor.constraint(equalToConstant: 0.5),
    ])
    headerStack.addArrangedSubview(preeditContainer)

    topBarContainer.translatesAutoresizingMaskIntoConstraints = false
    topBarContainer.heightAnchor.constraint(equalToConstant: 40).isActive = true
    topBarContainer.setContentHuggingPriority(.required, for: .vertical)

    candidateScroll.showsHorizontalScrollIndicator = false
    candidateScroll.alwaysBounceHorizontal = true
    candidateScroll.translatesAutoresizingMaskIntoConstraints = false
    topBarContainer.addSubview(candidateScroll)

    candidateStack.axis = .horizontal
    candidateStack.spacing = 4
    candidateStack.alignment = .center
    candidateStack.translatesAutoresizingMaskIntoConstraints = false
    candidateScroll.addSubview(candidateStack)

    rightBarButton.translatesAutoresizingMaskIntoConstraints = false
    rightBarButton.addAction(UIAction { [weak self] _ in
      self?.handleRightBarButtonTap()
    }, for: .touchUpInside)
    topBarContainer.addSubview(rightBarButton)

    headerBottomSeparator.translatesAutoresizingMaskIntoConstraints = false
    topBarContainer.addSubview(headerBottomSeparator)

    NSLayoutConstraint.activate([
      candidateScroll.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
      candidateScroll.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
      candidateScroll.leadingAnchor.constraint(equalTo: topBarContainer.leadingAnchor),
      candidateScroll.trailingAnchor.constraint(equalTo: rightBarButton.leadingAnchor),

      candidateStack.topAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.topAnchor),
      candidateStack.bottomAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.bottomAnchor),
      candidateStack.leadingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.leadingAnchor, constant: 8),
      candidateStack.trailingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.trailingAnchor, constant: -8),
      candidateStack.heightAnchor.constraint(equalTo: candidateScroll.frameLayoutGuide.heightAnchor),

      rightBarButton.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
      rightBarButton.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
      rightBarButton.trailingAnchor.constraint(equalTo: topBarContainer.trailingAnchor),
      rightBarButton.widthAnchor.constraint(equalToConstant: 42),

      headerBottomSeparator.leadingAnchor.constraint(equalTo: topBarContainer.leadingAnchor),
      headerBottomSeparator.trailingAnchor.constraint(equalTo: topBarContainer.trailingAnchor),
      headerBottomSeparator.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
      headerBottomSeparator.heightAnchor.constraint(equalToConstant: 0.5),
    ])
    headerStack.addArrangedSubview(topBarContainer)
    root.addArrangedSubview(headerContainer)

    // Key deck wrapper with horizontal 4pt padding
    let deckWrapper = UIView()
    deckWrapper.translatesAutoresizingMaskIntoConstraints = false
    deckWrapper.setContentHuggingPriority(.defaultLow, for: .vertical)
    deckContainer.translatesAutoresizingMaskIntoConstraints = false
    deckWrapper.addSubview(deckContainer)
    NSLayoutConstraint.activate([
      deckContainer.topAnchor.constraint(equalTo: deckWrapper.topAnchor),
      deckContainer.bottomAnchor.constraint(equalTo: deckWrapper.bottomAnchor),
      deckContainer.leadingAnchor.constraint(equalTo: deckWrapper.leadingAnchor, constant: 4),
      deckContainer.trailingAnchor.constraint(equalTo: deckWrapper.trailingAnchor, constant: -4),
    ])
    root.addArrangedSubview(deckWrapper)

    buildQwertyDeck()
    buildT9Deck()
    buildSymbolsDeck()
    buildExpandedDeck()

    for sub in [qwertyStack, t9RootView, symbolsStack, expandedScroll] {
      sub.translatesAutoresizingMaskIntoConstraints = false
      deckContainer.addSubview(sub)
      NSLayoutConstraint.activate([
        sub.topAnchor.constraint(equalTo: deckContainer.topAnchor),
        sub.leadingAnchor.constraint(equalTo: deckContainer.leadingAnchor),
        sub.trailingAnchor.constraint(equalTo: deckContainer.trailingAnchor),
        sub.bottomAnchor.constraint(equalTo: deckContainer.bottomAnchor),
      ])
    }
  }

  // MARK: - 26-Key QWERTY Deck

  private func buildQwertyDeck() {
    qwertyStack.axis = .vertical
    qwertyStack.spacing = 6
    qwertyStack.distribution = .fillEqually

    // Row 1: q..p
    let row1 = UIStackView()
    row1.axis = .horizontal
    row1.spacing = 4
    row1.distribution = .fillEqually
    for ch in ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"] {
      let btn = registerKey(title: ch, fontSize: 19, fontWeight: .regular, style: .primary) { [weak self] in
        self?.handleLetter(ch)
      }
      letterButtons.append(btn)
      row1.addArrangedSubview(btn)
    }
    qwertyStack.addArrangedSubview(row1)

    // Row 2: a..l (inset horizontally like native iOS keyboard)
    let row2Wrap = UIView()
    let row2 = UIStackView()
    row2.axis = .horizontal
    row2.spacing = 4
    row2.distribution = .fillEqually
    row2.translatesAutoresizingMaskIntoConstraints = false
    for ch in ["a", "s", "d", "f", "g", "h", "j", "k", "l"] {
      let btn = registerKey(title: ch, fontSize: 19, fontWeight: .regular, style: .primary) { [weak self] in
        self?.handleLetter(ch)
      }
      letterButtons.append(btn)
      row2.addArrangedSubview(btn)
    }
    row2Wrap.addSubview(row2)
    NSLayoutConstraint.activate([
      row2.topAnchor.constraint(equalTo: row2Wrap.topAnchor),
      row2.bottomAnchor.constraint(equalTo: row2Wrap.bottomAnchor),
      row2.leadingAnchor.constraint(equalTo: row2Wrap.leadingAnchor, constant: 16),
      row2.trailingAnchor.constraint(equalTo: row2Wrap.trailingAnchor, constant: -16),
    ])
    qwertyStack.addArrangedSubview(row2Wrap)

    // Row 3: Shift + z..m + Backspace
    let row3 = UIStackView()
    row3.axis = .horizontal
    row3.spacing = 6
    let shiftBtn = registerKey(symbolName: "shift", fontSize: 17, style: .action) { [weak self] in
      self?.toggleShift()
    }
    shiftBtn.widthAnchor.constraint(equalToConstant: 42).isActive = true
    qwertyShiftButton = shiftBtn
    row3.addArrangedSubview(shiftBtn)

    let letters3 = UIStackView()
    letters3.axis = .horizontal
    letters3.spacing = 4
    letters3.distribution = .fillEqually
    for ch in ["z", "x", "c", "v", "b", "n", "m"] {
      let btn = registerKey(title: ch, fontSize: 19, fontWeight: .regular, style: .primary) { [weak self] in
        self?.handleLetter(ch)
      }
      letterButtons.append(btn)
      letters3.addArrangedSubview(btn)
    }
    row3.addArrangedSubview(letters3)

    let bsBtn = registerKey(symbolName: "delete.left", fontSize: 17, style: .action) { [weak self] in
      self?.handleMobileKey(1)
    }
    attachBackspaceRepeat(to: bsBtn)
    bsBtn.widthAnchor.constraint(equalToConstant: 42).isActive = true
    row3.addArrangedSubview(bsBtn)
    qwertyStack.addArrangedSubview(row3)

    // Row 4: 123 | 中/英 | (🌐) | 空格 | 换行/确定
    let row4 = UIStackView()
    row4.axis = .horizontal
    row4.spacing = 6

    let symBtn = registerKey(title: "123", fontSize: 15, fontWeight: .medium, style: .action) { [weak self] in
      self?.isSymbolsMode = true
      self?.syncDeckVisibility()
    }
    symBtn.widthAnchor.constraint(equalToConstant: 48).isActive = true
    row4.addArrangedSubview(symBtn)

    let langBtn = registerKey(title: "中/英", fontSize: 13, fontWeight: .medium, style: .action) { [weak self] in
      self?.toggleInputMode()
    }
    langBtn.widthAnchor.constraint(equalToConstant: 46).isActive = true
    qwertyLangButton = langBtn
    row4.addArrangedSubview(langBtn)

    if needsInputModeSwitchKey {
      let globe = registerKey(symbolName: "globe", fontSize: 16, style: .action) { [weak self] in
        self?.advanceToNextInputMode()
      }
      globe.widthAnchor.constraint(equalToConstant: 38).isActive = true
      row4.addArrangedSubview(globe)
    }

    let spaceBtn = registerKey(title: "空格", fontSize: 15, fontWeight: .regular, style: .primary) { [weak self] in
      self?.handleMobileKey(6)
    }
    spaceBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
    row4.addArrangedSubview(spaceBtn)

    let confirmBtn = registerKey(title: "换行", fontSize: 15, fontWeight: .semibold, style: .accent) { [weak self] in
      self?.handleConfirmKey()
    }
    confirmBtn.widthAnchor.constraint(equalToConstant: 74).isActive = true
    qwertyConfirmButton = confirmBtn
    row4.addArrangedSubview(confirmBtn)

    qwertyStack.addArrangedSubview(row4)
  }

  // MARK: - 9-Key T9 Deck (Sogou-inspired 4-Row Aligned Layout)

  private func buildT9Deck() {
    let gap: CGFloat = 6

    // Center 4 equal rows
    let centerStack = UIStackView()
    centerStack.axis = .vertical
    centerStack.spacing = gap
    centerStack.distribution = .fillEqually
    centerStack.translatesAutoresizingMaskIntoConstraints = false

    let gridRows: [[(String, String)]] = [
      [("分词", "1"), ("ABC", "2"), ("DEF", "3")],
      [("GHI", "4"), ("JKL", "5"), ("MNO", "6")],
      [("PQRS", "7"), ("TUV", "8"), ("WXYZ", "9")],
    ]
    var rowViews: [UIView] = []
    for row in gridRows {
      let line = UIStackView()
      line.axis = .horizontal
      line.spacing = gap
      line.distribution = .fillEqually
      for (label, digit) in row {
        let isSplit = digit == "1"
        let btn = registerKey(
          title: label,
          cornerText: digit,
          fontSize: isSplit ? 15 : 17,
          fontWeight: .medium,
          style: .primary
        ) { [weak self] in
          self?.handleT9DigitTap(digit)
        }
        line.addArrangedSubview(btn)
      }
      centerStack.addArrangedSubview(line)
      rowViews.append(line)
    }

    // Center Row 4: 123 | (🌐) | 空格 | 中/英
    let centerRow4 = UIStackView()
    centerRow4.axis = .horizontal
    centerRow4.spacing = gap

    let numBtn = registerKey(title: "123", fontSize: 15, fontWeight: .medium, style: .action) { [weak self] in
      self?.isSymbolsMode = true
      self?.syncDeckVisibility()
    }
    numBtn.widthAnchor.constraint(equalToConstant: 48).isActive = true
    centerRow4.addArrangedSubview(numBtn)

    if needsInputModeSwitchKey {
      let globe = registerKey(symbolName: "globe", fontSize: 16, style: .action) { [weak self] in
        self?.advanceToNextInputMode()
      }
      globe.widthAnchor.constraint(equalToConstant: 36).isActive = true
      centerRow4.addArrangedSubview(globe)
    }

    let spaceBtn = registerKey(title: "空格", fontSize: 15, fontWeight: .regular, style: .primary) { [weak self] in
      self?.handleMobileKey(6)
    }
    spaceBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
    t9SpaceButton = spaceBtn
    centerRow4.addArrangedSubview(spaceBtn)

    let langBtn = registerKey(title: "中/英", fontSize: 13, fontWeight: .medium, style: .action) { [weak self] in
      self?.toggleInputMode()
    }
    langBtn.widthAnchor.constraint(equalToConstant: 48).isActive = true
    t9LangButton = langBtn
    centerRow4.addArrangedSubview(langBtn)

    centerStack.addArrangedSubview(centerRow4)
    rowViews.append(centerRow4)

    // Left Column: unified rounded scrollable rail spanning Rows 1..3 + "符" button aligned to Row 4
    t9RailContainer.layer.cornerRadius = 7
    t9RailContainer.clipsToBounds = true
    t9RailContainer.translatesAutoresizingMaskIntoConstraints = false

    t9LeftScroll.showsVerticalScrollIndicator = false
    t9LeftScroll.alwaysBounceVertical = true
    t9LeftScroll.translatesAutoresizingMaskIntoConstraints = false
    t9RailContainer.addSubview(t9LeftScroll)

    t9LeftStack.axis = .vertical
    t9LeftStack.spacing = 0
    t9LeftStack.translatesAutoresizingMaskIntoConstraints = false
    t9LeftScroll.addSubview(t9LeftStack)

    NSLayoutConstraint.activate([
      t9LeftScroll.topAnchor.constraint(equalTo: t9RailContainer.topAnchor),
      t9LeftScroll.bottomAnchor.constraint(equalTo: t9RailContainer.bottomAnchor),
      t9LeftScroll.leadingAnchor.constraint(equalTo: t9RailContainer.leadingAnchor),
      t9LeftScroll.trailingAnchor.constraint(equalTo: t9RailContainer.trailingAnchor),

      t9LeftStack.topAnchor.constraint(equalTo: t9LeftScroll.contentLayoutGuide.topAnchor),
      t9LeftStack.bottomAnchor.constraint(equalTo: t9LeftScroll.contentLayoutGuide.bottomAnchor),
      t9LeftStack.leadingAnchor.constraint(equalTo: t9LeftScroll.contentLayoutGuide.leadingAnchor),
      t9LeftStack.trailingAnchor.constraint(equalTo: t9LeftScroll.contentLayoutGuide.trailingAnchor),
      t9LeftStack.widthAnchor.constraint(equalTo: t9LeftScroll.frameLayoutGuide.widthAnchor),
    ])

    let symLeftBtn = registerKey(title: "符", fontSize: 16, fontWeight: .medium, style: .action) { [weak self] in
      self?.isSymbolsMode = true
      self?.syncDeckVisibility()
    }

    // Right Column: 4 equal rows aligned cleanly with Rows 1..4
    let rightStack = UIStackView()
    rightStack.axis = .vertical
    rightStack.spacing = gap
    rightStack.distribution = .fillEqually
    rightStack.translatesAutoresizingMaskIntoConstraints = false

    let bsBtn = registerKey(symbolName: "delete.left", fontSize: 18, style: .action) { [weak self] in
      self?.handleMobileKey(1)
    }
    attachBackspaceRepeat(to: bsBtn)
    rightStack.addArrangedSubview(bsBtn)

    let clearOrPunctBtn = registerKey(title: "重输", fontSize: 15, fontWeight: .medium, style: .action) { [weak self] in
      self?.handleT9ClearOrPunctTap()
    }
    t9ClearOrPunctButton = clearOrPunctBtn
    rightStack.addArrangedSubview(clearOrPunctBtn)

    let zeroBtn = registerKey(title: "0", fontSize: 17, fontWeight: .regular, style: .action) { [weak self] in
      self?.handleDirectSymbol("0")
    }
    rightStack.addArrangedSubview(zeroBtn)

    let confirmBtn = registerKey(title: "换行", fontSize: 15, fontWeight: .semibold, style: .accent) { [weak self] in
      self?.handleConfirmKey()
    }
    t9ConfirmButton = confirmBtn
    rightStack.addArrangedSubview(confirmBtn)

    t9RootView.addSubview(t9RailContainer)
    t9RootView.addSubview(symLeftBtn)
    t9RootView.addSubview(centerStack)
    t9RootView.addSubview(rightStack)

    let row3 = rowViews[2]
    let row4 = rowViews[3]

    NSLayoutConstraint.activate([
      t9RailContainer.topAnchor.constraint(equalTo: t9RootView.topAnchor),
      t9RailContainer.leadingAnchor.constraint(equalTo: t9RootView.leadingAnchor),
      t9RailContainer.widthAnchor.constraint(equalToConstant: 56),
      t9RailContainer.bottomAnchor.constraint(equalTo: row3.bottomAnchor),

      symLeftBtn.topAnchor.constraint(equalTo: row4.topAnchor),
      symLeftBtn.bottomAnchor.constraint(equalTo: row4.bottomAnchor),
      symLeftBtn.leadingAnchor.constraint(equalTo: t9RootView.leadingAnchor),
      symLeftBtn.widthAnchor.constraint(equalToConstant: 56),

      centerStack.topAnchor.constraint(equalTo: t9RootView.topAnchor),
      centerStack.bottomAnchor.constraint(equalTo: t9RootView.bottomAnchor),
      centerStack.leadingAnchor.constraint(equalTo: t9RailContainer.trailingAnchor, constant: gap),
      centerStack.trailingAnchor.constraint(equalTo: rightStack.leadingAnchor, constant: -gap),

      rightStack.topAnchor.constraint(equalTo: t9RootView.topAnchor),
      rightStack.bottomAnchor.constraint(equalTo: t9RootView.bottomAnchor),
      rightStack.trailingAnchor.constraint(equalTo: t9RootView.trailingAnchor),
      rightStack.widthAnchor.constraint(equalToConstant: 64),
    ])
  }

  // MARK: - Symbols / Numbers Deck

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
          let bs = registerKey(symbolName: "delete.left", fontSize: 16, style: .action) { [weak self] in
            self?.handleMobileKey(1)
          }
          attachBackspaceRepeat(to: bs)
          line.addArrangedSubview(bs)
        } else {
          line.addArrangedSubview(
            registerKey(title: sym, fontSize: 17, fontWeight: .regular, style: .primary) { [weak self] in
              self?.handleDirectSymbol(sym)
            }
          )
        }
      }
      symbolsStack.addArrangedSubview(line)
    }

    let bottom = UIStackView()
    bottom.axis = .horizontal
    bottom.spacing = 6

    let backBtn = registerKey(title: "返回", fontSize: 15, fontWeight: .medium, style: .action) { [weak self] in
      self?.isSymbolsMode = false
      self?.syncDeckVisibility()
    }
    backBtn.widthAnchor.constraint(equalToConstant: 68).isActive = true
    bottom.addArrangedSubview(backBtn)

    let spaceBtn = registerKey(title: "空格", fontSize: 15, fontWeight: .regular, style: .primary) { [weak self] in
      self?.handleMobileKey(6)
    }
    spaceBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
    bottom.addArrangedSubview(spaceBtn)

    let retBtn = registerKey(title: "换行", fontSize: 15, fontWeight: .semibold, style: .accent) { [weak self] in
      self?.handleConfirmKey()
    }
    retBtn.widthAnchor.constraint(equalToConstant: 74).isActive = true
    bottom.addArrangedSubview(retBtn)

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
      expandedStack.leadingAnchor.constraint(equalTo: expandedScroll.contentLayoutGuide.leadingAnchor, constant: 2),
      expandedStack.trailingAnchor.constraint(equalTo: expandedScroll.contentLayoutGuide.trailingAnchor, constant: -2),
      expandedStack.widthAnchor.constraint(equalTo: expandedScroll.frameLayoutGuide.widthAnchor, constant: -4),
    ])
  }

  // MARK: - Theme

  private func resolvedPalette() -> KeyboardPalette {
    switch textDocumentProxy.keyboardAppearance {
    case .dark:
      return .dark
    case .light:
      return .light
    default:
      return traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }
  }

  private func applyTheme() {
    palette = resolvedPalette()
    // Keep root and header transparent so the system keyboard backdrop (including iOS 26 rounded
    // glass sheet and bottom globe dock) flows seamlessly behind the keys without a top color seam.
    view.backgroundColor = .clear
    headerContainer.backgroundColor = .clear
    preeditLabel.textColor = palette.textPrimary
    preeditSeparator.backgroundColor = palette.separator
    headerBottomSeparator.backgroundColor = palette.separator
    rightBarButton.tintColor = palette.textSecondary
    t9RailContainer.backgroundColor = palette.railBackground

    for key in themedKeys {
      key.apply(palette: palette)
    }
    updateRightBarButtonIcon()
    if !isComposing {
      refreshHeaderIdle()
    } else {
      for (idx, sub) in candidateStack.arrangedSubviews.enumerated() {
        if let btn = sub as? UIButton {
          btn.setTitleColor(idx == 0 ? palette.candidateHighlight : palette.textPrimary, for: .normal)
        }
      }
    }
    renderT9LeftRail()
  }

  private func registerKey(
    title: String? = nil,
    cornerText: String? = nil,
    symbolName: String? = nil,
    fontSize: CGFloat = 17,
    fontWeight: UIFont.Weight = .medium,
    style: KeyStyle = .primary,
    action: @escaping () -> Void
  ) -> ThemedKeyButton {
    let btn = ThemedKeyButton(
      title: title,
      cornerText: cornerText,
      symbolName: symbolName,
      fontSize: fontSize,
      fontWeight: fontWeight,
      style: style,
      onTap: action
    )
    btn.apply(palette: palette)
    themedKeys.append(btn)
    return btn
  }

  // MARK: - Deck & Header State

  private func syncDeckVisibility() {
    qwertyStack.isHidden = isSymbolsMode || isExpanded || isT9Mode
    t9RootView.isHidden = isSymbolsMode || isExpanded || !isT9Mode
    symbolsStack.isHidden = !isSymbolsMode || isExpanded
    expandedScroll.isHidden = !isExpanded
  }

  private func syncDynamicKeyLabels() {
    t9ConfirmButton?.setTitle(isComposing ? "确定" : "换行", for: .normal)
    qwertyConfirmButton?.setTitle(isComposing ? "确定" : "换行", for: .normal)
    t9ClearOrPunctButton?.setTitle(isComposing ? "重输" : "。", for: .normal)
    t9SpaceButton?.setTitle(isComposing ? "选词" : "空格", for: .normal)
    let langTitle = isChineseMode ? "中/英" : "英/中"
    t9LangButton?.setTitle(langTitle, for: .normal)
    qwertyLangButton?.setTitle(langTitle, for: .normal)
    updateRightBarButtonIcon()
  }

  private func updateRightBarButtonIcon() {
    let iconName: String
    if isComposing {
      iconName = isExpanded ? "chevron.up" : "chevron.down"
    } else {
      iconName = "keyboard.chevron.compact.down"
    }
    let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
    rightBarButton.setImage(UIImage(systemName: iconName, withConfiguration: cfg), for: .normal)
    rightBarButton.tintColor = palette.textSecondary
  }

  private func handleRightBarButtonTap() {
    if isComposing {
      isExpanded.toggle()
      if isExpanded {
        renderExpandedCandidates()
      }
      updateRightBarButtonIcon()
      syncDeckVisibility()
    } else {
      dismissKeyboard()
    }
  }

  private func refreshHeaderIdle() {
    candidateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    candidateStack.spacing = 8

    candidateStack.addArrangedSubview(
      makeToolbarPill(isT9Mode ? "26键" : "9键", highlighted: isT9Mode) { [weak self] in
        self?.toggleLayoutMode()
      }
    )
    candidateStack.addArrangedSubview(
      makeToolbarPill(isChineseMode ? "中" : "英", highlighted: isChineseMode) { [weak self] in
        self?.toggleInputMode()
      }
    )
    candidateStack.addArrangedSubview(
      makeToolbarPill(isTraditional ? "繁" : "简", highlighted: isTraditional) { [weak self] in
        self?.toggleCharset()
      }
    )
    candidateStack.addArrangedSubview(
      makeToolbarPill("符号", highlighted: isSymbolsMode) { [weak self] in
        guard let self else { return }
        self.isSymbolsMode.toggle()
        self.syncDeckVisibility()
        self.refreshHeaderIdle()
      }
    )
  }

  private func makeToolbarPill(_ title: String, highlighted: Bool, action: @escaping () -> Void) -> UIButton {
    let btn = UIButton(type: .system)
    btn.setTitle(title, for: .normal)
    btn.titleLabel?.font = .systemFont(ofSize: 13, weight: highlighted ? .semibold : .medium)
    btn.setTitleColor(highlighted ? palette.candidateHighlight : palette.textPrimary, for: .normal)
    btn.backgroundColor = palette.actionKeyBackground
    btn.layer.cornerRadius = 6
    btn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
    btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return btn
  }

  private func renderCandidates(_ res: ZhuoKeyResult) {
    candidateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    candidateStack.spacing = 2
    candidateScroll.setContentOffset(.zero, animated: false)

    let count = Int(res.candidate_count)
    guard count > 0, let ptr = res.candidates else { return }
    for i in 0..<count {
      let item = ptr[i]
      let title = item.text != nil ? String(cString: item.text) : ""
      let highlighted = i == Int(res.highlighted_index)
      let btn = UIButton(type: .system)
      btn.setTitle(title, for: .normal)
      btn.titleLabel?.font = .systemFont(ofSize: 18, weight: highlighted ? .semibold : .regular)
      btn.setTitleColor(highlighted ? palette.candidateHighlight : palette.textPrimary, for: .normal)
      btn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 11, bottom: 6, right: 11)
      btn.addAction(UIAction { [weak self] _ in
        guard let self, let s = self.sessionPtr else { return }
        var next = ZhuoKeyResult()
        if zhuo_session_select_candidate(s, UInt32(i), &next) {
          self.applyResult(next)
        }
      }, for: .touchUpInside)
      candidateStack.addArrangedSubview(btn)
    }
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
      let btn = ThemedKeyButton(
        title: title,
        fontSize: 16,
        fontWeight: .regular,
        style: .primary
      ) { [weak self] in
        guard let self, let sess = self.sessionPtr else { return }
        var res = ZhuoKeyResult()
        if zhuo_session_select_candidate_at(sess, UInt32(i), &res) {
          self.isExpanded = false
          self.applyResult(res)
        }
      }
      btn.apply(palette: palette)
      btn.heightAnchor.constraint(equalToConstant: 40).isActive = true
      rowStack?.addArrangedSubview(btn)
    }
  }

  private func renderT9LeftRail() {
    t9LeftStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    t9LeftScroll.setContentOffset(.zero, animated: false)
    guard isT9Mode else { return }

    if isComposing, let s = sessionPtr,
       let jsonPtr = zhuo_session_get_t9_syllables_json(s) {
      defer { zhuo_string_free(jsonPtr) }
      let raw = String(cString: jsonPtr)
      if let data = raw.data(using: .utf8),
         let arr = try? JSONSerialization.jsonObject(with: data) as? [String],
         !arr.isEmpty {
        for (idx, syl) in arr.enumerated() {
          if idx > 0 { addRailDivider() }
          let selected = syl == activeT9Syllable
          let btn = makeRailItem(syl, active: selected, fontSize: 15) { [weak self] in
            guard let self, let sess = self.sessionPtr else { return }
            self.activeT9Syllable = (self.activeT9Syllable == syl) ? nil : syl
            var res = ZhuoKeyResult()
            syl.withCString { cSyl in
              _ = zhuo_session_filter_t9_syllable(sess, cSyl, &res)
            }
            self.applyResult(res)
          }
          t9LeftStack.addArrangedSubview(btn)
        }
        return
      }
    }

    // Idle state: common Chinese punctuation (eliminates left-side blank void)
    for (idx, punct) in Self.idlePuncts.enumerated() {
      if idx > 0 { addRailDivider() }
      let btn = makeRailItem(punct, active: false, fontSize: 16) { [weak self] in
        self?.handleDirectSymbol(punct)
      }
      t9LeftStack.addArrangedSubview(btn)
    }
  }

  private func makeRailItem(_ title: String, active: Bool, fontSize: CGFloat, action: @escaping () -> Void) -> UIButton {
    let btn = UIButton(type: .system)
    btn.setTitle(title, for: .normal)
    btn.titleLabel?.font = .systemFont(ofSize: fontSize, weight: active ? .semibold : .regular)
    btn.setTitleColor(active ? .white : palette.textPrimary, for: .normal)
    btn.backgroundColor = active ? palette.accent : .clear
    btn.heightAnchor.constraint(equalToConstant: 39).isActive = true
    btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return btn
  }

  private func addRailDivider() {
    let line = UIView()
    line.backgroundColor = palette.railDivider
    line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
    t9LeftStack.addArrangedSubview(line)
  }

  // MARK: - Actions & Input Routing

  private func loadPersistedLayoutPreference() {
    if let saved = UserDefaults.standard.object(forKey: Self.layoutPrefKey) as? Bool {
      preferredChineseIsT9 = saved
      if isChineseMode {
        isT9Mode = saved
      }
      userToggledLayout = true
    }
  }

  private func toggleLayoutMode() {
    guard let s = sessionPtr else { return }
    userToggledLayout = true
    isT9Mode.toggle()
    preferredChineseIsT9 = isT9Mode
    UserDefaults.standard.set(preferredChineseIsT9, forKey: Self.layoutPrefKey)
    if isT9Mode && !isChineseMode {
      // Switching to 9-key enters Chinese mode so digits compose pinyin
      var res = ZhuoKeyResult()
      if zhuo_session_toggle_input_mode(s, &res) {
        applyResult(res)
      }
    }
    isSymbolsMode = false
    activeT9Syllable = nil
    zhuo_session_set_t9(s, isT9Mode)
    syncDeckVisibility()
    refreshHeaderIdle()
    renderT9LeftRail()
    syncDynamicKeyLabels()
  }

  private func toggleInputMode() {
    guard let s = sessionPtr else { return }
    var res = ZhuoKeyResult()
    if zhuo_session_toggle_input_mode(s, &res) {
      let nextChinese = res.input_mode == 0
      if !nextChinese && isT9Mode {
        preferredChineseIsT9 = true
        isT9Mode = false
        zhuo_session_set_t9(s, false)
      } else if nextChinese && preferredChineseIsT9 {
        isT9Mode = true
        zhuo_session_set_t9(s, true)
      }
      applyResult(res)
    }
  }

  private func toggleCharset() {
    guard let s = sessionPtr else { return }
    var res = ZhuoKeyResult()
    if zhuo_session_toggle_charset(s, &res) {
      applyResult(res)
    }
  }

  private func toggleShift() {
    isShifted.toggle()
    let icon = isShifted ? "shift.fill" : "shift"
    let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
    qwertyShiftButton?.setImage(UIImage(systemName: icon, withConfiguration: cfg), for: .normal)
    for b in letterButtons {
      let current = b.title(for: .normal) ?? ""
      b.setTitle(isShifted ? current.uppercased() : current.lowercased(), for: .normal)
    }
  }

  private func handleLetter(_ ch: String) {
    let out = isShifted ? ch.uppercased() : ch
    if isShifted {
      toggleShift()
    }
    handleCharacter(out)
  }

  private func handleT9DigitTap(_ digit: String) {
    if digit == "1" {
      if isComposing {
        handleCharacter("1")
      } else {
        isSymbolsMode = true
        syncDeckVisibility()
      }
      return
    }
    handleCharacter(digit)
  }

  private func handleT9ClearOrPunctTap() {
    if isComposing {
      handleMobileKey(4) // Escape -> clear current composition
    } else {
      handleDirectSymbol("。")
    }
  }

  private func handleConfirmKey() {
    if isComposing {
      // Confirm commits the highlighted candidate (never raw T9 digits like "6" / "64426")
      handleMobileKey(6)
    } else {
      textDocumentProxy.insertText("\n")
    }
  }

  private func handleDirectSymbol(_ sym: String) {
    if isComposing, let s = sessionPtr {
      // Commit highlighted candidate first, then append symbol
      var res = ZhuoKeyResult()
      if zhuo_session_select_candidate(s, 0, &res) {
        applyResult(res)
      }
    }
    textDocumentProxy.insertText(sym)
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
    let composingNow = !preedit.isEmpty
    isComposing = composingNow

    if !composingNow {
      preeditContainer.isHidden = true
      preeditLabel.text = nil
      isExpanded = false
      activeT9Syllable = nil
      refreshHeaderIdle()
    } else {
      preeditLabel.text = preedit
      preeditContainer.isHidden = false
      renderCandidates(res)
    }

    let targetHeight = composingNow ? Self.composingHeight : Self.idleHeight
    if heightConstraint?.constant != targetHeight {
      heightConstraint?.constant = targetHeight
    }

    renderT9LeftRail()
    syncDynamicKeyLabels()
    syncDeckVisibility()
  }

  // MARK: - Backspace Hold-to-Repeat

  private func attachBackspaceRepeat(to button: UIButton) {
    let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleBackspaceLongPress(_:)))
    lp.minimumPressDuration = 0.35
    button.addGestureRecognizer(lp)
  }

  @objc private func handleBackspaceLongPress(_ gesture: UILongPressGestureRecognizer) {
    switch gesture.state {
    case .began:
      stopBackspaceRepeat()
      backspaceTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
        self?.handleMobileKey(1)
      }
    case .ended, .cancelled, .failed:
      stopBackspaceRepeat()
    default:
      break
    }
  }

  private func stopBackspaceRepeat() {
    backspaceTimer?.invalidate()
    backspaceTimer = nil
  }

  // MARK: - Engine & Config Sync

  private func initEngineIfNeeded() {
    if enginePtr != nil && sessionPtr != nil { return }
    let userDir = ZhuoSharedPaths.sharedUserDir()
    let sysDict = ZhuoSharedPaths.sharedSystemDictURL()
    let containingSys = ZhuoSharedPaths.containingAppDictURL(named: "system")
    let bundledSeed = Bundle.main.url(forResource: "seed", withExtension: "zdict")
    let dictURL: URL?
    if ZhuoSharedPaths.isValidDict(at: sysDict) {
      dictURL = sysDict
    } else if let appSys = containingSys {
      dictURL = appSys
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
      if let s = sessionPtr {
        zhuo_session_set_t9(s, isT9Mode)
      }
      syncConfigAndPhrases()
    }
  }

  private func syncConfigAndPhrases() {
    guard let eng = enginePtr else { return }
    let userDir = ZhuoSharedPaths.sharedUserDir()
    let cfgURL = userDir.appendingPathComponent("config.json")
    if let raw = try? String(contentsOf: cfgURL, encoding: .utf8), raw != lastConfigRaw {
      lastConfigRaw = raw
      raw.withCString { cJson in
        _ = zhuo_engine_set_config_json(eng, cJson)
      }
      if !userToggledLayout,
         let data = raw.data(using: .utf8),
         let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
         let layout = obj["default_layout"] as? String {
        isT9Mode = (layout == "t9")
        preferredChineseIsT9 = isT9Mode
        UserDefaults.standard.set(preferredChineseIsT9, forKey: Self.layoutPrefKey)
        if let s = sessionPtr {
          zhuo_session_set_t9(s, isT9Mode)
        }
        syncDeckVisibility()
        renderT9LeftRail()
        syncDynamicKeyLabels()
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
          ctrl.userToggledLayout = false
          ctrl.lastConfigRaw = nil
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
