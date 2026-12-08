import UIKit

/// Imperceptible non-zero alpha fill used instead of `.clear` on interactive keyboard surfaces.
/// On iOS 26 out-of-process keyboard extensions, fully transparent (`alpha == 0`) pixels in the
/// composited IOSurface are treated as hit-test transparent by the system window server, causing
/// touches outside opaque glyph strokes (candidate padding, thin symbols, preedit bar) to drop.
private let kHitSurfaceTint = UIColor(white: 0.5, alpha: 0.015)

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

private enum PrimaryKeyboardLayout: String {
  case qwerty
  case t9
  case handwriting
}

private enum KeyStyle {
  case primary
  case action
  case accent
}

private enum DeckOverlay {
  case none
  case symbols
  case numeric
  case emoji
  case expanded
}

private enum ShiftState {
  case off
  case once
  case locked
}

/// Process-wide singleton retaining the live mmap dictionary, session, and config across VC
/// recreations so switching apps/fields reuses the engine in 0 ms without reloading `.zdict`.
private final class SharedKeyboardEngine {
  static let shared = SharedKeyboardEngine()

  var enginePtr: OpaquePointer?
  var sessionPtr: OpaquePointer?
  var loadedDictPath: String?
  var hasHandwritingModel = false
  var configDirty = true
  var lastConfigRaw: String?
  var lastCustomPhrasesRaw: String?
  var activeControllerID: ObjectIdentifier?

  // Cached parsed config values so newly instantiated VCs apply them without re-reading JSON.
  var enableHaptics = true
  var enableKeyPopup = true
  var handwritingStrokeWidth: CGFloat = 5.0
  var handwritingAutoCommitMs = 950
  var handwritingInkColorName = "theme"
  var defaultLayout: PrimaryKeyboardLayout?

  let walQueue = DispatchQueue(label: "com.youdroid.zhuo.walflush", qos: .utility)

  private init() {}

  private func resolveBestDictURL() -> URL? {
    let sysDict = ZhuoSharedPaths.sharedSystemDictURL()
    if ZhuoSharedPaths.isValidDict(at: sysDict) {
      return sysDict
    }
    if let appSys = ZhuoSharedPaths.containingAppDictURL(named: "system") {
      return appSys
    }
    if let seed = ZhuoSharedPaths.containingAppDictURL(named: "seed") {
      return seed
    }
    if let bundledSeed = Bundle.main.url(forResource: "seed", withExtension: "zdict"),
       ZhuoSharedPaths.isValidDict(at: bundledSeed) {
      return bundledSeed
    }
    return nil
  }

  func ensureEngine(isT9Mode: Bool) {
    if enginePtr != nil && sessionPtr != nil { return }
    guard let chosenDict = resolveBestDictURL() else { return }
    let userDir = ZhuoSharedPaths.sharedUserDir()
    enginePtr = chosenDict.path.withCString { cDict in
      userDir.path.withCString { cDir in
        zhuo_engine_new(cDict, cDir)
      }
    }
    if let eng = enginePtr {
      loadedDictPath = chosenDict.path
      sessionPtr = zhuo_session_new(eng)
      if let s = sessionPtr {
        zhuo_session_set_t9(s, isT9Mode)
      }
      configDirty = true
    }
  }

  func hotUpgradeSystemDictIfAvailable(isT9Mode: Bool) -> Bool {
    guard enginePtr != nil else { return false }
    if loadedDictPath?.hasSuffix("/system.zdict") == true {
      return false
    }
    let sysDict = ZhuoSharedPaths.sharedSystemDictURL()
    let targetURL: URL?
    if ZhuoSharedPaths.isValidDict(at: sysDict) {
      targetURL = sysDict
    } else if let appSys = ZhuoSharedPaths.containingAppDictURL(named: "system") {
      targetURL = appSys
    } else {
      targetURL = nil
    }
    guard let newDict = targetURL, newDict.path != loadedDictPath else {
      return false
    }

    if let s = sessionPtr {
      if let ptr = zhuo_session_deactivate(s) {
        zhuo_string_free(ptr)
      }
      zhuo_session_free(s)
      sessionPtr = nil
    }
    walQueue.sync {}
    if let oldEng = enginePtr {
      _ = zhuo_engine_flush_wal(oldEng)
      zhuo_engine_free(oldEng)
      enginePtr = nil
    }
    loadedDictPath = nil
    hasHandwritingModel = false
    lastConfigRaw = nil
    lastCustomPhrasesRaw = nil
    configDirty = true
    ensureEngine(isT9Mode: isT9Mode)
    return enginePtr != nil
  }

  func ensureHandwritingModelLoaded() -> Bool {
    if hasHandwritingModel { return true }
    guard let eng = enginePtr else { return false }
    let hwCandidates: [URL?] = [
      ZhuoSharedPaths.sharedHandwritingModelURL(),
      ZhuoSharedPaths.containingAppHandwritingURL(),
      Bundle.main.url(forResource: "handwriting", withExtension: "zhand"),
    ]
    for cand in hwCandidates {
      if let url = cand, ZhuoSharedPaths.isValidHandwritingModel(at: url) {
        let loaded = url.path.withCString { cPath in
          zhuo_engine_load_handwriting_model(eng, cPath)
        }
        if loaded {
          hasHandwritingModel = true
          return true
        }
      }
    }
    return false
  }

  func dispatchAsyncWalFlush() {
    guard let eng = enginePtr else { return }
    walQueue.async {
      _ = zhuo_engine_flush_wal(eng)
    }
  }

  func deactivateAndFlushIfActive(controllerID: ObjectIdentifier) {
    guard activeControllerID == controllerID else { return }
    activeControllerID = nil
    if let s = sessionPtr, let ptr = zhuo_session_deactivate(s) {
      zhuo_string_free(ptr)
    }
    dispatchAsyncWalFlush()
  }
}

/// Container view that caches `layer.shadowPath` keyed by `bounds.size` to avoid offscreen shadow passes.
private final class ShadowContainerView: UIView {
  private var lastShadowBounds: CGSize = .zero

  override func layoutSubviews() {
    super.layoutSubviews()
    updateShadowPathIfNeeded()
  }

  func updateShadowPathIfNeeded() {
    guard bounds.width > 0, bounds.height > 0, bounds.size != lastShadowBounds else { return }
    lastShadowBounds = bounds.size
    layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
  }
}

/// Reusable tactile keyboard keycap with adaptive dark/light theming, cached `shadowPath`, and optional corner digit.
private final class ThemedKeyButton: UIButton {
  var keyStyle: KeyStyle {
    didSet {
      if keyStyle != oldValue {
        apply(palette: currentPalette)
      }
    }
  }
  private var currentPalette: KeyboardPalette = .dark
  private var appliedPaletteIsDark: Bool?
  private var cornerLabel: UILabel?
  var onTap: (() -> Void)?
  var onPressDown: ((ThemedKeyButton) -> Void)?
  var onPressEnd: (() -> Void)?
  /// When placed inside a scroll view (e.g., expanded candidate grid), cancel tap if finger
  /// drifts beyond this threshold or if the enclosing `KeyboardScrollView` is scrolling.
  var maxTapDrift: CGFloat?
  var candidateGlobalIndex: Int = 0
  var didTriggerLongPress = false
  private var touchDownWindowPoint: CGPoint?
  private var didCancelByDrag = false
  private var lastShadowBounds: CGSize = .zero
  private var cachedTitle: String?
  private var cachedFontSize: CGFloat = 0

  init(
    title: String? = nil,
    cornerText: String? = nil,
    symbolName: String? = nil,
    fontSize: CGFloat = 17,
    fontWeight: UIFont.Weight = .medium,
    style: KeyStyle = .primary,
    translatesAutoresizing: Bool = false,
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
    translatesAutoresizingMaskIntoConstraints = translatesAutoresizing

    if let symbolName {
      let cfg = UIImage.SymbolConfiguration(pointSize: fontSize, weight: .medium)
      setImage(UIImage(systemName: symbolName, withConfiguration: cfg), for: .normal)
    } else if let title {
      cachedTitle = title
      cachedFontSize = fontSize
      setTitle(title, for: .normal)
      titleLabel?.font = .systemFont(ofSize: fontSize, weight: fontWeight)
      titleLabel?.adjustsFontSizeToFitWidth = true
      titleLabel?.minimumScaleFactor = 0.75
    } else {
      cachedFontSize = fontSize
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
      guard let self else { return }
      self.didTriggerLongPress = false
      self.onPressDown?(self)
    }, for: .touchDown)
    addAction(UIAction { [weak self] _ in
      guard let self else { return }
      self.onPressEnd?()
      if self.didTriggerLongPress {
        self.didTriggerLongPress = false
        return
      }
      if self.didCancelByDrag {
        self.didCancelByDrag = false
        return
      }
      if self.maxTapDrift != nil, self.enclosingKeyboardScrollView()?.shouldSuppressChildTap == true {
        return
      }
      self.onTap?()
    }, for: .touchUpInside)
    for ev: UIControl.Event in [.touchUpOutside, .touchCancel, .touchDragExit] {
      addAction(UIAction { [weak self] _ in
        self?.onPressEnd?()
      }, for: ev)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.width > 0, bounds.height > 0, bounds.size != lastShadowBounds {
      lastShadowBounds = bounds.size
      layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
    }
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    if maxTapDrift == nil {
      return bounds.inset(by: UIEdgeInsets(top: -3, left: -2, bottom: -3, right: -2)).contains(point)
    }
    return super.point(inside: point, with: event)
  }

  override var isHighlighted: Bool {
    didSet {
      updateFillColor()
    }
  }

  override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
    didCancelByDrag = false
    didTriggerLongPress = false
    touchDownWindowPoint = touch.location(in: nil)
    return super.beginTracking(touch, with: event)
  }

  override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
    if let limit = maxTapDrift, let start = touchDownWindowPoint {
      let cur = touch.location(in: nil)
      if hypot(cur.x - start.x, cur.y - start.y) > limit {
        didCancelByDrag = true
        isHighlighted = false
        onPressEnd?()
        cancelTracking(with: event)
        return false
      }
    }
    return super.continueTracking(touch, with: event)
  }

  override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
    if let limit = maxTapDrift, let start = touchDownWindowPoint, let cur = touch?.location(in: nil) {
      if hypot(cur.x - start.x, cur.y - start.y) > limit {
        didCancelByDrag = true
      }
    }
    touchDownWindowPoint = nil
    super.endTracking(touch, with: event)
  }

  private func enclosingKeyboardScrollView() -> KeyboardScrollView? {
    var v = superview
    while let cur = v {
      if let sv = cur as? KeyboardScrollView { return sv }
      v = cur.superview
    }
    return nil
  }

  func configureExpandedCell(
    globalIndex: Int,
    title: String,
    fontSize: CGFloat,
    palette: KeyboardPalette,
    isDark: Bool
  ) {
    candidateGlobalIndex = globalIndex
    tag = globalIndex
    if cachedTitle != title {
      cachedTitle = title
      setTitle(title, for: .normal)
    }
    if cachedFontSize != fontSize {
      cachedFontSize = fontSize
      titleLabel?.font = .systemFont(ofSize: fontSize, weight: .regular)
    }
    if appliedPaletteIsDark != isDark {
      appliedPaletteIsDark = isDark
      apply(palette: palette)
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

private struct EmojiCategory {
  let icon: String
  let title: String
  let emojis: [String]
}

private enum EmojiCatalog {
  static let frequentDefault: [String] = [
    "😂", "🤣", "😊", "😍", "😘", "😭", "😅",
    "🙏", "👍", "👌", "👏", "❤️", "🔥", "🎉",
    "🤔", "😎", "🥳", "😴", "🥺", "😤", "🤝",
  ]

  static let categories: [EmojiCategory] = [
    EmojiCategory(icon: "🕒", title: "常用", emojis: frequentDefault),
    EmojiCategory(
      icon: "😀",
      title: "表情",
      emojis: [
        "😀", "😃", "😄", "😁", "😆", "😅", "🤣",
        "😂", "🙂", "😉", "😊", "😇", "🥰", "😍",
        "🤩", "😘", "😋", "😜", "🤪", "🤨", "🧐",
        "🤓", "😎", "🥳", "😏", "😒", "😞", "😔",
        "😟", "😕", "🙁", "😣", "😖", "😫", "😩",
        "🥺", "😢", "😭", "😤", "😠", "😡", "🤬",
        "🤯", "😳", "🥵", "🥶", "😱", "😨", "😰",
        "😓", "🤗", "🤔", "🤭", "🤫", "🤥", "😶",
        "😐", "😑", "😬", "🙄", "😯", "😮", "😲",
        "🥱", "😴", "🤤", "😪", "😵", "🤐", "🤢",
        "🤮", "🤧", "😷", "🤒", "🤕", "🤑", "🤠",
      ]
    ),
    EmojiCategory(
      icon: "👍",
      title: "手势",
      emojis: [
        "👍", "👎", "👌", "✌️", "🤞", "🤟", "🤘",
        "🤙", "👈", "👉", "👆", "👇", "☝️", "✋",
        "🤚", "🖐️", "🖖", "👋", "👏", "🙌", "👐",
        "🤲", "🤝", "🙏", "✍️", "💪", "🫶", "🫡",
        "🤦", "🤷", "🙇", "🙋", "💁", "🙆", "🙅",
      ]
    ),
    EmojiCategory(
      icon: "🐱",
      title: "动物",
      emojis: [
        "🐶", "🐱", "🐭", "🐹", "🐰", "🦊", "🐻",
        "🐼", "🐨", "🐯", "🦁", "🐮", "🐷", "🐸",
        "🐵", "🙈", "🙉", "🙊", "🐔", "🐧", "🐦",
        "🦆", "🦅", "🦉", "🐺", "🐴", "🦄", "🐝",
        "🦋", "🐌", "🐞", "🐢", "🐍", "🐙", "🐬",
        "🐳", "🦈", "🌸", "🌹", "🌻", "🍀", "🌈",
      ]
    ),
    EmojiCategory(
      icon: "🍔",
      title: "食物",
      emojis: [
        "🍎", "🍐", "🍊", "🍋", "🍉", "🍇", "🍓",
        "🍒", "🍑", "🥭", "🍍", "🥑", "🌽", "🍔",
        "🍟", "🍕", "🌭", "🥪", "🌮", "🍜", "🍣",
        "🍱", "🥟", "🍚", "🍙", "🍰", "🎂", "🍩",
        "🍪", "🍫", "🍿", "☕", "🍵", "🧋", "🍺",
        "🍻", "🥂", "🍷", "🥤", "🍦", "🍧", "🍨",
      ]
    ),
    EmojiCategory(
      icon: "⚽",
      title: "活动",
      emojis: [
        "⚽", "🏀", "🏈", "⚾", "🎾", "🏐", "🏓",
        "🏸", "🥊", "🎱", "🎮", "🎲", "🎯", "🎳",
        "🎸", "🎹", "🎤", "🎧", "🎬", "🎨", "✈️",
        "🚀", "🚗", "🚲", "⛵", "🏖️", "🏔️", "🏕️",
        "🎉", "🎊", "🎁", "🎈", "🏆", "🥇", "🎵",
      ]
    ),
    EmojiCategory(
      icon: "❤️",
      title: "心与物",
      emojis: [
        "❤️", "🧡", "💛", "💚", "💙", "💜", "🖤",
        "🤍", "💔", "❤️‍🔥", "💕", "💖", "💗", "💓",
        "✨", "⭐", "🌟", "💫", "🔥", "💥", "💯",
        "✅", "❌", "⚠️", "❓", "❗", "💡", "📌",
        "📎", "📝", "📅", "⏰", "📱", "💻", "🔒",
      ]
    ),
  ]
}

/// Thread-safe weak bridge so C Darwin notification callbacks never dereference a deallocated VC.
private final class DarwinConfigObserverRegistry {
  static let shared = DarwinConfigObserverRegistry()
  private let lock = NSLock()
  private final class WeakBox {
    weak var value: KeyboardViewController?
    init(_ value: KeyboardViewController) { self.value = value }
  }
  private var boxes: [ObjectIdentifier: WeakBox] = [:]

  func register(_ controller: KeyboardViewController) -> UnsafeMutableRawPointer {
    let key = ObjectIdentifier(controller)
    lock.lock()
    boxes[key] = WeakBox(controller)
    lock.unlock()
    return Unmanaged.passUnretained(controller).toOpaque()
  }

  func unregister(_ controller: KeyboardViewController) -> UnsafeMutableRawPointer {
    let key = ObjectIdentifier(controller)
    lock.lock()
    boxes.removeValue(forKey: key)
    lock.unlock()
    return Unmanaged.passUnretained(controller).toOpaque()
  }

  func notifyAllOnMain() {
    lock.lock()
    let live = boxes.values.compactMap { $0.value }
    boxes = boxes.filter { $0.value.value != nil }
    lock.unlock()
    DispatchQueue.main.async {
      for ctrl in live {
        ctrl.handleDarwinConfigNotification()
      }
    }
  }
}

private struct SymbolItem {
  let text: String
  let badge: String?

  init(_ text: String, badge: String? = nil) {
    self.text = text
    self.badge = badge
  }
}

private struct SymbolCategory {
  let title: String
  let items: [SymbolItem]
}

private enum SymbolCatalog {
  static let frequentCurated: [SymbolItem] = [
    SymbolItem("，"), SymbolItem("。"), SymbolItem("？"), SymbolItem("！"),
    SymbolItem("："), SymbolItem("#", badge: "英"), SymbolItem("《"), SymbolItem("》"),
    SymbolItem("“"), SymbolItem("”"), SymbolItem("+", badge: "英"), SymbolItem("-", badge: "英"),
    SymbolItem(":", badge: "英"), SymbolItem("[", badge: "英"), SymbolItem("]", badge: "英"), SymbolItem("/", badge: "英"),
    SymbolItem("(", badge: "英"), SymbolItem(")", badge: "英"), SymbolItem("$", badge: "英"), SymbolItem("￥"),
    SymbolItem("（"), SymbolItem("）"), SymbolItem("【"), SymbolItem("】"),
    SymbolItem("、"), SymbolItem("；"), SymbolItem("……"), SymbolItem("~", badge: "英"),
    SymbolItem("—"), SymbolItem("@", badge: "英"), SymbolItem("%", badge: "英"), SymbolItem("=", badge: "英"),
    SymbolItem("_", badge: "英"), SymbolItem("·"), SymbolItem("×"), SymbolItem("÷"),
  ]

  static let categories: [SymbolCategory] = [
    SymbolCategory(title: "常用", items: frequentCurated),
    SymbolCategory(
      title: "中文",
      items: [
        "，", "。", "？", "！", "、", "：", "；", "“",
        "”", "‘", "’", "（", "）", "【", "】", "《",
        "》", "「", "」", "『", "』", "〈", "〉", "〔",
        "〕", "〖", "〗", "……", "——", "—", "～", "·",
        "￥", "•", "‧", "﹏", "＿", "＋", "－", "＝",
        "／", "＼", "｜", "＠", "＃", "％", "＆", "＊",
      ].map { SymbolItem($0) }
    ),
    SymbolCategory(
      title: "英文",
      items: [
        ",", ".", "?", "!", ":", ";", "'", "\"",
        "(", ")", "[", "]", "{", "}", "<", ">",
        "/", "\\", "|", "@", "#", "$", "%", "^",
        "&", "*", "-", "_", "+", "=", "~", "`",
        "€", "£", "¥", "¢", "§", "©", "®", "™",
      ].map { SymbolItem($0) }
    ),
    SymbolCategory(
      title: "网络",
      items: [
        ".com", ".cn", ".net", ".org",
        "www.", "https://", "http://", "://",
        "@qq.com", "@163.com", "@gmail.com", "@icloud.com",
        "@outlook.com", ".io", ".dev", ".top",
        ".me", ".edu", ".gov", ".app",
        "/", "_", "-", "#",
      ].map { SymbolItem($0) }
    ),
    SymbolCategory(
      title: "数学",
      items: [
        "+", "-", "×", "÷", "=", "≠", "≈", "±",
        "<", ">", "≤", "≥", "%", "‰", "∞", "√",
        "∛", "²", "³", "ⁿ", "π", "∑", "∏", "∫",
        "∂", "∆", "∠", "⊥", "∥", "°", "′", "″",
        "∵", "∴", "∈", "∉", "∪", "∩", "⊂", "∅",
      ].map { SymbolItem($0) }
    ),
    SymbolCategory(
      title: "序号",
      items: [
        "①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧",
        "⑨", "⑩", "⑪", "⑫", "⑴", "⑵", "⑶", "⑷",
        "⑸", "⑹", "⑺", "⑻", "⑼", "⑽", "⒈", "⒉",
        "⒊", "⒋", "⒌", "⒍", "⒎", "⒏", "⒐", "⒑",
        "Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ", "Ⅴ", "Ⅵ", "Ⅶ", "Ⅷ",
        "Ⅸ", "Ⅹ", "㈠", "㈡", "㈢", "㈣", "㈤", "㈥",
      ].map { SymbolItem($0) }
    ),
    SymbolCategory(
      title: "箭头",
      items: [
        "←", "→", "↑", "↓", "↖", "↗", "↘", "↙",
        "↔", "↕", "⇐", "⇒", "⇑", "⇓", "⇔", "↩",
        "↪", "↻", "↺", "➔", "➜", "➤", "➢", "▶",
        "◀", "▲", "▼", "⇄",
      ].map { SymbolItem($0) }
    ),
    SymbolCategory(
      title: "特殊",
      items: [
        "★", "☆", "●", "○", "◆", "◇", "■", "□",
        "▲", "△", "▼", "▽", "♥", "♡", "♠", "♣",
        "♦", "✓", "✔", "✕", "✖", "✗", "☀", "☁",
        "☂", "❄", "⚡", "♪", "♫", "©", "®", "™",
        "§", "℃", "℉", "¥", "$", "€", "£", "※",
      ].map { SymbolItem($0) }
    ),
    SymbolCategory(
      title: "拼音",
      items: [
        "ā", "á", "ǎ", "à", "ō", "ó", "ǒ", "ò",
        "ē", "é", "ě", "è", "ī", "í", "ǐ", "ì",
        "ū", "ú", "ǔ", "ù", "ǖ", "ǘ", "ǚ", "ǜ",
        "ü", "ê", "ń", "ň", "ǹ", "ɑ", "ɡ", "ˉ",
      ].map { SymbolItem($0) }
    ),
    SymbolCategory(
      title: "注音",
      items: [
        "ㄅ", "ㄆ", "ㄇ", "ㄈ", "ㄉ", "ㄊ", "ㄋ", "ㄌ",
        "ㄍ", "ㄎ", "ㄏ", "ㄐ", "ㄑ", "ㄒ", "ㄓ", "ㄔ",
        "ㄕ", "ㄖ", "ㄗ", "ㄘ", "ㄙ", "ㄧ", "ㄨ", "ㄩ",
        "ㄚ", "ㄛ", "ㄜ", "ㄝ", "ㄞ", "ㄟ", "ㄠ", "ㄡ",
        "ㄢ", "ㄣ", "ㄤ", "ㄥ", "ㄦ", "ˊ", "ˇ", "ˋ",
      ].map { SymbolItem($0) }
    ),
    SymbolCategory(
      title: "希腊",
      items: [
        "α", "β", "γ", "δ", "ε", "ζ", "η", "θ",
        "λ", "μ", "ν", "ξ", "π", "ρ", "σ", "τ",
        "φ", "χ", "ψ", "ω", "Δ", "Θ", "Λ", "Ξ",
        "Π", "Σ", "Φ", "Ω",
      ].map { SymbolItem($0) }
    ),
  ]

  static func isAsciiLookalike(_ text: String) -> Bool {
    guard text.count == 1, let scalar = text.unicodeScalars.first else { return false }
    return scalar.isASCII && !scalar.properties.isAlphabetic && !CharacterSet.decimalDigits.contains(scalar)
  }
}

/// Pooled grid cell for the Sogou-style categorized symbol panel with hairline borders and optional `英` badge.
private final class SymbolGridCellButton: UIButton {
  private var currentPalette: KeyboardPalette = .dark
  private let badgeLabel = UILabel()
  private let rightBorder = UIView()
  private let bottomBorder = UIView()
  var symbolText: String = ""
  var onSelectSymbol: ((String) -> Void)?
  private var touchDownWindowPoint: CGPoint?
  private var didCancelByDrag = false
  private var lastTitle: String?
  private var lastFontSize: CGFloat = 0
  private var lastBadge: String?
  private var lastAppliedIsDark: Bool?

  init(onSelect: @escaping (String) -> Void) {
    self.onSelectSymbol = onSelect
    super.init(frame: .zero)

    titleLabel?.adjustsFontSizeToFitWidth = true
    titleLabel?.minimumScaleFactor = 0.72
    titleLabel?.lineBreakMode = .byClipping

    badgeLabel.font = .systemFont(ofSize: 9, weight: .regular)
    badgeLabel.textAlignment = .right
    badgeLabel.isUserInteractionEnabled = false
    badgeLabel.isHidden = true
    addSubview(badgeLabel)

    rightBorder.isUserInteractionEnabled = false
    addSubview(rightBorder)

    bottomBorder.isUserInteractionEnabled = false
    addSubview(bottomBorder)

    addAction(UIAction { [weak self] _ in
      guard let self else { return }
      if self.didCancelByDrag {
        self.didCancelByDrag = false
        return
      }
      var v = self.superview
      while let cur = v {
        if let sv = cur as? KeyboardScrollView, sv.shouldSuppressChildTap { return }
        v = cur.superview
      }
      self.onSelectSymbol?(self.symbolText)
    }, for: .touchUpInside)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let w = bounds.width
    let h = bounds.height
    rightBorder.frame = CGRect(x: w - 0.5, y: 0, width: 0.5, height: h)
    bottomBorder.frame = CGRect(x: 0, y: h - 0.5, width: w, height: 0.5)
    if !badgeLabel.isHidden {
      badgeLabel.frame = CGRect(x: w - 18, y: 3, width: 13, height: 12)
    }
  }

  func configure(item: SymbolItem, showRightBorder: Bool, palette: KeyboardPalette, isDark: Bool) {
    symbolText = item.text
    if lastTitle != item.text {
      lastTitle = item.text
      setTitle(item.text, for: .normal)
    }
    let fontSize: CGFloat = item.text.count >= 5 ? 12 : (item.text.count >= 2 ? 14 : 18)
    if lastFontSize != fontSize {
      lastFontSize = fontSize
      titleLabel?.font = .systemFont(ofSize: fontSize, weight: .regular)
    }
    if lastBadge != item.badge {
      lastBadge = item.badge
      if let b = item.badge {
        badgeLabel.text = b
        badgeLabel.isHidden = false
      } else {
        badgeLabel.isHidden = true
      }
    }
    rightBorder.isHidden = !showRightBorder
    if lastAppliedIsDark != isDark {
      lastAppliedIsDark = isDark
      apply(palette: palette)
    }
  }

  override var isHighlighted: Bool {
    didSet {
      backgroundColor = isHighlighted ? currentPalette.keyHighlighted : kHitSurfaceTint
    }
  }

  override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
    didCancelByDrag = false
    touchDownWindowPoint = touch.location(in: nil)
    return super.beginTracking(touch, with: event)
  }

  override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
    if let start = touchDownWindowPoint {
      let cur = touch.location(in: nil)
      if hypot(cur.x - start.x, cur.y - start.y) > 10 {
        didCancelByDrag = true
        isHighlighted = false
        cancelTracking(with: event)
        return false
      }
    }
    return super.continueTracking(touch, with: event)
  }

  override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
    if let start = touchDownWindowPoint, let cur = touch?.location(in: nil) {
      if hypot(cur.x - start.x, cur.y - start.y) > 10 {
        didCancelByDrag = true
      }
    }
    touchDownWindowPoint = nil
    super.endTracking(touch, with: event)
  }

  func apply(palette: KeyboardPalette) {
    currentPalette = palette
    setTitleColor(palette.textPrimary, for: .normal)
    badgeLabel.textColor = palette.textSecondary
    rightBorder.backgroundColor = palette.separator
    bottomBorder.backgroundColor = palette.separator
    backgroundColor = isHighlighted ? palette.keyHighlighted : kHitSurfaceTint
  }
}

private enum KeyboardScrollAxis {
  case horizontal
  case vertical
}

/// `UIScrollView` tuned for keyboard grids, rails, and candidate strips:
/// - Vertical scrollable lists/grids default to `delaysContentTouches = true` (like native iOS
///   tables/collections) so swiping never accidentally highlights or triggers child buttons.
/// - Tracks active pan/deceleration state (`shouldSuppressChildTap`) to prevent scroll-lift misfires.
/// - Optional edge/gap hit snapping (`snapContainer`) so touches in leading padding or inter-item
///   gaps inside the candidate bar or T9 rail still land on the intended item on a clean tap.
private final class KeyboardScrollView: UIScrollView {
  let scrollAxis: KeyboardScrollAxis
  weak var snapContainer: UIView?
  var snapLeadingEdge = false
  private var lastPanActiveTime: CFTimeInterval = 0

  var shouldSuppressChildTap: Bool {
    isDragging || isDecelerating || (CACurrentMediaTime() - lastPanActiveTime < 0.18)
  }

  init(axis: KeyboardScrollAxis = .vertical, delaysTouches: Bool? = nil) {
    self.scrollAxis = axis
    super.init(frame: .zero)
    delaysContentTouches = delaysTouches ?? (axis == .vertical)
    canCancelContentTouches = true
    panGestureRecognizer.addTarget(self, action: #selector(handleScrollPanActivity(_:)))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  @objc private func handleScrollPanActivity(_ pan: UIPanGestureRecognizer) {
    switch pan.state {
    case .began, .changed, .ended:
      lastPanActiveTime = CACurrentMediaTime()
    default:
      break
    }
  }

  override func touchesShouldCancel(in view: UIView) -> Bool {
    true
  }

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if gestureRecognizer === panGestureRecognizer {
      let t = panGestureRecognizer.translation(in: self)
      let v = panGestureRecognizer.velocity(in: self)
      let dx = abs(t.x) > 0.5 ? abs(t.x) : abs(v.x)
      let dy = abs(t.y) > 0.5 ? abs(t.y) : abs(v.y)
      switch scrollAxis {
      case .horizontal:
        if !alwaysBounceHorizontal && contentSize.width <= bounds.width + 1 {
          return false
        }
        if dx < dy * 1.15 {
          return false
        }
      case .vertical:
        if !alwaysBounceVertical && contentSize.height <= bounds.height + 1 {
          return false
        }
      }
    }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    let hit = super.hitTest(point, with: event)
    guard let container = snapContainer,
          self.point(inside: point, with: event),
          hit == nil || hit === self || hit === container else {
      return hit
    }
    let ptInContainer = convert(point, to: container)
    var firstCtrl: UIControl?
    var firstMinCoord = CGFloat.greatestFiniteMagnitude
    var bestCtrl: UIControl?
    var bestDist: CGFloat = (scrollAxis == .horizontal) ? 12 : 8

    for sub in container.subviews {
      guard let ctrl = sub as? UIControl, !ctrl.isHidden, ctrl.isUserInteractionEnabled else {
        continue
      }
      let f = ctrl.frame
      if scrollAxis == .horizontal {
        if f.minX < firstMinCoord {
          firstMinCoord = f.minX
          firstCtrl = ctrl
        }
        let dist: CGFloat
        if ptInContainer.x < f.minX {
          dist = f.minX - ptInContainer.x
        } else if ptInContainer.x > f.maxX {
          dist = ptInContainer.x - f.maxX
        } else {
          dist = 0
        }
        if dist < bestDist {
          bestDist = dist
          bestCtrl = ctrl
        }
      } else {
        if f.minY < firstMinCoord {
          firstMinCoord = f.minY
          firstCtrl = ctrl
        }
        let dist: CGFloat
        if ptInContainer.y < f.minY {
          dist = f.minY - ptInContainer.y
        } else if ptInContainer.y > f.maxY {
          dist = ptInContainer.y - f.maxY
        } else {
          dist = 0
        }
        if dist < bestDist {
          bestDist = dist
          bestCtrl = ctrl
        }
      }
    }

    if snapLeadingEdge, let first = firstCtrl {
      if scrollAxis == .horizontal && ptInContainer.x <= first.frame.minX {
        return first
      }
      if scrollAxis == .vertical && ptInContainer.y <= first.frame.minY {
        return first
      }
    }
    return bestCtrl ?? hit
  }
}

/// Scroll-safe pooled button used in the T9 left rail, numeric rail, and Emoji grid so vertical/horizontal
/// scrolling over buttons never misfires a tap when the finger moves more than `10pt`.
private final class ScrollSafeButton: UIButton {
  var payload: String = ""
  var onTapPayload: ((String) -> Void)?
  var onTap: (() -> Void)?
  private var touchDownWindowPoint: CGPoint?
  private var didCancelByDrag = false

  init(onTapPayload: ((String) -> Void)? = nil, onTap: (() -> Void)? = nil) {
    self.onTapPayload = onTapPayload
    self.onTap = onTap
    super.init(frame: .zero)
    addAction(UIAction { [weak self] _ in
      guard let self else { return }
      if self.didCancelByDrag {
        self.didCancelByDrag = false
        return
      }
      var v = self.superview
      while let cur = v {
        if let sv = cur as? KeyboardScrollView, sv.shouldSuppressChildTap { return }
        v = cur.superview
      }
      if let onTapPayload = self.onTapPayload {
        onTapPayload(self.payload)
      } else {
        self.onTap?()
      }
    }, for: .touchUpInside)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
    didCancelByDrag = false
    touchDownWindowPoint = touch.location(in: nil)
    return super.beginTracking(touch, with: event)
  }

  override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
    if let start = touchDownWindowPoint {
      let cur = touch.location(in: nil)
      if hypot(cur.x - start.x, cur.y - start.y) > 10 {
        didCancelByDrag = true
        isHighlighted = false
        cancelTracking(with: event)
        return false
      }
    }
    return super.continueTracking(touch, with: event)
  }

  override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
    if let start = touchDownWindowPoint, let cur = touch?.location(in: nil) {
      if hypot(cur.x - start.x, cur.y - start.y) > 10 {
        didCancelByDrag = true
      }
    }
    touchDownWindowPoint = nil
    super.endTracking(touch, with: event)
  }
}

/// Pooled candidate strip button with generous tap target, instant press highlight,
/// and reliable tap/long-press separation inside `KeyboardScrollView`.
private final class CandidateBarButton: UIButton {
  private var highlightedFill: UIColor = .clear
  private var normalTextColor: UIColor = .white
  private var cachedTitle: String?
  private var cachedComment: String?
  private var cachedHighlighted: Bool?
  private var cachedIsDark: Bool?
  var hitInsets = UIEdgeInsets(top: -8, left: -4, bottom: -4, right: -4)
  var candidateIndex: Int = 0
  var didTriggerLongPress = false

  init() {
    super.init(frame: .zero)
    layer.cornerRadius = 6
    titleLabel?.lineBreakMode = .byClipping
    contentHorizontalAlignment = .center
    backgroundColor = kHitSurfaceTint
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    bounds.inset(by: hitInsets).contains(point)
  }

  func configure(
    index: Int,
    title: String,
    comment: String,
    highlighted: Bool,
    palette: KeyboardPalette,
    isDark: Bool
  ) {
    candidateIndex = index
    tag = index
    hitInsets = (index == 0)
      ? UIEdgeInsets(top: -10, left: -16, bottom: -4, right: -4)
      : UIEdgeInsets(top: -8, left: -4, bottom: -4, right: -4)

    if cachedTitle == title && cachedComment == comment && cachedHighlighted == highlighted && cachedIsDark == isDark {
      return
    }
    cachedTitle = title
    cachedComment = comment
    cachedHighlighted = highlighted
    cachedIsDark = isDark
    applyStyle(title: title, comment: comment, highlighted: highlighted, palette: palette)
  }

  private func applyStyle(title: String, comment: String, highlighted: Bool, palette: KeyboardPalette) {
    normalTextColor = highlighted ? palette.candidateHighlight : palette.textPrimary
    highlightedFill = palette.actionKeyHighlighted
    let mainFont = UIFont.systemFont(ofSize: 18, weight: highlighted ? .semibold : .regular)
    if comment.isEmpty {
      setAttributedTitle(nil, for: .normal)
      setAttributedTitle(nil, for: .highlighted)
      setTitle(title, for: .normal)
      titleLabel?.font = mainFont
      setTitleColor(normalTextColor, for: .normal)
      setTitleColor(normalTextColor, for: .highlighted)
    } else {
      let attr = NSMutableAttributedString(
        string: title,
        attributes: [.font: mainFont, .foregroundColor: normalTextColor]
      )
      attr.append(
        NSAttributedString(
          string: " \(comment)",
          attributes: [
            .font: UIFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: palette.textSecondary,
          ]
        )
      )
      setTitle(nil, for: .normal)
      setAttributedTitle(attr, for: .normal)
      setAttributedTitle(attr, for: .highlighted)
    }
    backgroundColor = isHighlighted ? highlightedFill : kHitSurfaceTint
  }

  override var isHighlighted: Bool {
    didSet {
      backgroundColor = isHighlighted ? highlightedFill : kHitSurfaceTint
    }
  }
}

/// Zero-alloc virtualized candidate strip managing a ~14-button `CandidateBarButton` pool,
/// bounded width cache, manual `CGRect` frames, and lazy `16..64` candidate paging.
private final class CandidateStripView: NSObject {
  private struct Entry {
    let text: String
    let comment: String
  }

  private static let initialPeekLimit: UInt32 = 16
  private static let maxPeekLimit: Int = 64
  private static let widthCacheLimit: Int = 2048
  private static let normalFont = UIFont.systemFont(ofSize: 18, weight: .regular)
  private static let boldFont = UIFont.systemFont(ofSize: 18, weight: .semibold)
  private static let commentFont = UIFont.systemFont(ofSize: 11, weight: .regular)

  let scrollView = KeyboardScrollView(axis: .horizontal)
  let contentView = UIView()

  private var pool: [CandidateBarButton] = []
  private var entries: [Entry] = []
  private var itemFrames: [CGRect] = []
  private var widthCache: [String: CGFloat] = [:]
  private var highlightedIndex: Int = 0
  private var totalContentWidth: CGFloat = 14
  private var isUsingDirectPage = false
  private var reachedEnd = false
  private var isLoadingMore = false
  private var currentPalette: KeyboardPalette = .dark
  private var currentIsDark = true
  private var currentRowHeight: CGFloat = 42

  var onSelectCandidate: ((_ index: Int, _ isDirectPage: Bool) -> Void)?
  var onLongPressCandidate: ((_ index: Int, _ button: CandidateBarButton) -> Void)?
  var onPeekRange: ((_ offset: UInt32, _ limit: UInt32) -> [(String, String)])?

  override init() {
    super.init()
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.alwaysBounceHorizontal = false
    scrollView.snapContainer = contentView
    scrollView.snapLeadingEdge = true
    scrollView.backgroundColor = kHitSurfaceTint
    contentView.backgroundColor = kHitSurfaceTint
    scrollView.addSubview(contentView)

    // Pre-warm ~14 pooled buttons once for zero keystroke allocations.
    pool.reserveCapacity(16)
    for _ in 0..<14 {
      let btn = createPooledButton()
      btn.isHidden = true
      pool.append(btn)
      contentView.addSubview(btn)
    }
  }

  private func createPooledButton() -> CandidateBarButton {
    let btn = CandidateBarButton()
    btn.addAction(UIAction { [weak btn] _ in
      btn?.didTriggerLongPress = false
    }, for: .touchDown)
    btn.addAction(UIAction { [weak self, weak btn] _ in
      guard let self, let btn else { return }
      if btn.didTriggerLongPress {
        btn.didTriggerLongPress = false
        return
      }
      self.onSelectCandidate?(btn.candidateIndex, self.isUsingDirectPage)
    }, for: .touchUpInside)
    let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleButtonLongPress(_:)))
    lp.minimumPressDuration = 0.45
    btn.addGestureRecognizer(lp)
    return btn
  }

  @objc private func handleButtonLongPress(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began,
          let btn = gesture.view as? CandidateBarButton else { return }
    onLongPressCandidate?(btn.candidateIndex, btn)
  }

  func setTheme(palette: KeyboardPalette, isDark: Bool) {
    currentPalette = palette
    currentIsDark = isDark
    scrollView.backgroundColor = kHitSurfaceTint
    updateVisibleCells(forceReconfigure: true)
  }

  func updateRowHeightIfNeeded(_ height: CGFloat) {
    let h = max(28, height)
    guard abs(h - currentRowHeight) > 0.5 else { return }
    currentRowHeight = h
    for i in 0..<itemFrames.count {
      itemFrames[i].size.height = h
    }
    contentView.frame = CGRect(x: 0, y: 0, width: totalContentWidth, height: h)
    scrollView.contentSize = CGSize(width: totalContentWidth, height: h)
    updateVisibleCells()
  }

  func reload(session: OpaquePointer?, result: ZhuoKeyResult, palette: KeyboardPalette, isDark: Bool) {
    currentPalette = palette
    currentIsDark = isDark
    currentRowHeight = scrollView.bounds.height > 0 ? scrollView.bounds.height : currentRowHeight
    entries.removeAll(keepingCapacity: true)
    itemFrames.removeAll(keepingCapacity: true)
    scrollView.setContentOffset(.zero, animated: false)
    highlightedIndex = Int(result.highlighted_index)
    isUsingDirectPage = false
    reachedEnd = false
    isLoadingMore = false
    totalContentWidth = 14

    if let s = session {
      var peekCount: UInt32 = 0
      if let ptr = zhuo_session_peek_candidates(s, 0, Self.initialPeekLimit, &peekCount), peekCount > 0 {
        let count = Int(peekCount)
        entries.reserveCapacity(count)
        itemFrames.reserveCapacity(count)
        for i in 0..<count {
          let item = ptr[i]
          let title = item.text != nil ? String(cString: item.text) : ""
          let comment = item.comment != nil ? String(cString: item.comment) : ""
          appendEntry(text: title, comment: comment)
        }
        if count < Int(Self.initialPeekLimit) {
          reachedEnd = true
        }
        finalizeLayout()
        updateVisibleCells(forceReconfigure: true)
        return
      }
    }

    // Fallback: direct current-page candidates from `ZhuoKeyResult`
    isUsingDirectPage = true
    reachedEnd = true
    let count = Int(result.candidate_count)
    if count > 0, let ptr = result.candidates {
      entries.reserveCapacity(count)
      itemFrames.reserveCapacity(count)
      for i in 0..<count {
        let item = ptr[i]
        let title = item.text != nil ? String(cString: item.text) : ""
        appendEntry(text: title, comment: "")
      }
    }
    finalizeLayout()
    updateVisibleCells(forceReconfigure: true)
  }

  private func measureWidth(index: Int, text: String, comment: String, highlighted: Bool) -> CGFloat {
    let minWidth: CGFloat = (index == 0) ? 56 : 46
    let cacheKey: String
    if comment.isEmpty {
      cacheKey = highlighted ? "\(text)\u{0}H" : text
    } else {
      cacheKey = "\(text)\u{0}\(comment)\u{0}\(highlighted ? 1 : 0)"
    }
    if let cached = widthCache[cacheKey] {
      return max(minWidth, cached)
    }
    let font = highlighted ? Self.boldFont : Self.normalFont
    var textWidth = (text as NSString).size(withAttributes: [.font: font]).width
    if !comment.isEmpty {
      textWidth += (" \(comment)" as NSString).size(withAttributes: [.font: Self.commentFont]).width
    }
    let computed = ceil(textWidth) + 24
    if widthCache.count >= Self.widthCacheLimit {
      widthCache.removeAll(keepingCapacity: true)
    }
    widthCache[cacheKey] = computed
    return max(minWidth, computed)
  }

  private func appendEntry(text: String, comment: String) {
    let idx = entries.count
    let w = measureWidth(index: idx, text: text, comment: comment, highlighted: idx == highlightedIndex)
    let x = totalContentWidth
    itemFrames.append(CGRect(x: x, y: 0, width: w, height: currentRowHeight))
    totalContentWidth = x + w + 2
    entries.append(Entry(text: text, comment: comment))
  }

  private func finalizeLayout() {
    let contentWidth = max(scrollView.bounds.width, totalContentWidth + 6)
    contentView.frame = CGRect(x: 0, y: 0, width: contentWidth, height: currentRowHeight)
    scrollView.contentSize = CGSize(width: contentWidth, height: currentRowHeight)
  }

  func handleScroll(session: OpaquePointer?) {
    if !isLoadingMore && !reachedEnd && !isUsingDirectPage && entries.count < Self.maxPeekLimit {
      let viewportRight = scrollView.contentOffset.x + scrollView.bounds.width
      if viewportRight >= totalContentWidth - 120 {
        loadMore(session: session)
      }
    }
    updateVisibleCells()
  }

  private func loadMore(session: OpaquePointer?) {
    guard let s = session, !isLoadingMore, !reachedEnd, entries.count < Self.maxPeekLimit else { return }
    isLoadingMore = true
    defer { isLoadingMore = false }
    let offset = UInt32(entries.count)
    let remaining = UInt32(Self.maxPeekLimit - entries.count)
    let batch = min(16, remaining)
    var peekCount: UInt32 = 0
    guard let ptr = zhuo_session_peek_candidates(s, offset, batch, &peekCount), peekCount > 0 else {
      reachedEnd = true
      return
    }
    let count = Int(peekCount)
    for i in 0..<count {
      let item = ptr[i]
      let title = item.text != nil ? String(cString: item.text) : ""
      let comment = item.comment != nil ? String(cString: item.comment) : ""
      appendEntry(text: title, comment: comment)
    }
    if count < Int(batch) || entries.count >= Self.maxPeekLimit {
      reachedEnd = true
    }
    finalizeLayout()
  }

  func updateVisibleCells(forceReconfigure: Bool = false) {
    guard !itemFrames.isEmpty else {
      for btn in pool {
        btn.isHidden = true
      }
      return
    }
    let viewportW = scrollView.bounds.width > 0 ? scrollView.bounds.width : 375
    let minX = scrollView.contentOffset.x - 40
    let maxX = scrollView.contentOffset.x + viewportW + 40

    // Binary search for first frame with maxX >= minX
    var lo = 0
    var hi = itemFrames.count - 1
    var firstIdx = itemFrames.count
    while lo <= hi {
      let mid = (lo + hi) >> 1
      if itemFrames[mid].maxX >= minX {
        firstIdx = mid
        hi = mid - 1
      } else {
        lo = mid + 1
      }
    }
    if firstIdx >= itemFrames.count {
      for btn in pool { btn.isHidden = true }
      return
    }

    var lastIdx = firstIdx
    while lastIdx + 1 < itemFrames.count && itemFrames[lastIdx + 1].minX <= maxX {
      lastIdx += 1
    }

    let needed = lastIdx - firstIdx + 1
    while pool.count < needed {
      let btn = createPooledButton()
      pool.append(btn)
      contentView.addSubview(btn)
    }

    for slot in 0..<needed {
      let candIdx = firstIdx + slot
      let btn = pool[slot]
      let entry = entries[candIdx]
      let frame = itemFrames[candIdx]
      if forceReconfigure || btn.isHidden || btn.candidateIndex != candIdx {
        btn.configure(
          index: candIdx,
          title: entry.text,
          comment: entry.comment,
          highlighted: candIdx == highlightedIndex,
          palette: currentPalette,
          isDark: currentIsDark
        )
      }
      if btn.frame != frame {
        btn.frame = frame
      }
      btn.isHidden = false
    }
    for slot in needed..<pool.count {
      pool[slot].isHidden = true
    }
  }
}

/// Header container that forwards slightly-high taps on the lower edge of the preedit strip
/// directly into the candidate strip below, while preserving caret sliding on the preedit text.
private final class CandidateHeaderView: UIView {
  weak var preeditContainer: UIView?
  weak var topBarContainer: UIView?
  var isComposingProvider: (() -> Bool)?

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    if isComposingProvider?() == true,
       let preedit = preeditContainer,
       !preedit.isHidden,
       let topBar = topBarContainer,
       !topBar.isHidden {
      let ptInPreedit = convert(point, to: preedit)
      if ptInPreedit.y >= preedit.bounds.height - 8 && ptInPreedit.y <= preedit.bounds.height {
        let ptInTopBar = CGPoint(x: convert(point, to: topBar).x, y: 4)
        if let candidateHit = topBar.hitTest(ptInTopBar, with: event) {
          return candidateHit
        }
      }
    }
    return super.hitTest(point, with: event)
  }
}

final class KeyboardViewController: UIInputViewController, UIScrollViewDelegate {
  private static let portraitHeight: CGFloat = 286
  private static let landscapeHeight: CGFloat = 216
  private static let ipadHeight: CGFloat = 334
  private static let portraitHeaderHeight: CGFloat = 62
  private static let landscapeHeaderHeight: CGFloat = 52
  // 16 highest-frequency Chinese/chat punctuation symbols (4 scrollable pages, paired quotes/brackets).
  private static let idlePuncts: [String] = [
    "，", "。", "？", "！",
    "、", "：", "~", "……",
    "“", "”", "（", "）",
    "；", "-", "/", "@",
  ]
  private static let numericRailSymbols: [String] = ["+", "-", "*", "/", ".", ":", "%", "@", "#", "="]
  private static let legacyLayoutPrefKey = "zhuo.keyboard.preferredChineseIsT9"
  private static let layoutPrefKey = "zhuo.keyboard.preferredChineseLayout"
  private static let charsetPrefKey = "zhuo.keyboard.isTraditional"
  private static let recentSymbolsPrefKey = "zhuo.keyboard.recentSymbols"
  private static let recentEmojisPrefKey = "zhuo.keyboard.recentEmojis"

  private var enginePtr: OpaquePointer? { SharedKeyboardEngine.shared.enginePtr }
  private var sessionPtr: OpaquePointer? { SharedKeyboardEngine.shared.sessionPtr }
  private var hasHandwritingModel: Bool { SharedKeyboardEngine.shared.hasHandwritingModel }

  private var primaryLayout: PrimaryKeyboardLayout = .qwerty
  private var preferredChineseLayout: PrimaryKeyboardLayout = .qwerty
  private var isT9Mode: Bool { primaryLayout == .t9 }
  private var isHandwritingMode: Bool { primaryLayout == .handwriting }
  private var isHandwritingCandidatesActive = false
  private var isAssociativeCandidatesActive = false
  private var hasFadedPendingCommit = false
  private var handwritingFadeWorkItem: DispatchWorkItem?
  private var handwritingStrokeWidth: CGFloat = 5.0
  private var handwritingAutoCommitMs: Int = 950
  private var handwritingInkColorName: String = "theme"
  private var userToggledLayout = false
  private var forcedAsciiForField = false
  private var lastObservedKeyboardType: UIKeyboardType?
  private var lastObservedSecure: Bool?

  private var shiftState: ShiftState = .off
  private var lastShiftTapTime: TimeInterval = 0
  private var deckOverlay: DeckOverlay = .none
  private var isChineseMode = true
  private var isTraditional = false
  private var preferredTraditional = false
  private var isComposing = false
  private var activeT9Syllable: String?
  private var enableHaptics = true
  private var enableKeyPopup = true
  private var cachedTzOffsetMinutes: Int16 = Int16(TimeZone.current.secondsFromGMT() / 60)

  // Lazy deck construction flags
  private var didBuildQwerty = false
  private var didBuildT9 = false
  private var didBuildHandwriting = false
  private var didBuildSymbols = false
  private var didBuildNumeric = false
  private var didBuildEmoji = false
  private var didBuildExpanded = false

  // Haptics
  private let impactLight = UIImpactFeedbackGenerator(style: .light)
  private let impactMedium = UIImpactFeedbackGenerator(style: .medium)
  private let selectionHaptic = UISelectionFeedbackGenerator()

  // Spacebar cursor-slide & preedit caret-slide tracking
  private var spacePanAnchorX: CGFloat = 0
  private var spacePanDidMove = false
  private var preeditPanAnchorX: CGFloat = 0

  // Symbol panel state & pool
  private var selectedSymbolCategoryIndex = 0
  private var isSymbolLocked = false
  private var recentSymbols: [String] = []
  private var symbolCategoryButtons: [UIButton] = []
  private var symbolCategoryItems: [SymbolItem] = []
  private var symbolGridPool: [SymbolGridCellButton] = []
  private var lastSymbolGridWidth: CGFloat = 0
  private var lastSymbolLockIconName: String?

  // Emoji panel state & pool
  private var selectedEmojiCategoryIndex = 0
  private var recentEmojis: [String] = []
  private var emojiTabButtons: [UIButton] = []
  private var emojiItems: [String] = []
  private var emojiGridPool: [ScrollSafeButton] = []
  private var lastEmojiGridWidth: CGFloat = 0

  private var palette: KeyboardPalette = .dark
  private var lastAppliedDark: Bool?
  private var themedKeys: [ThemedKeyButton] = []
  private var letterButtons: [ThemedKeyButton] = []
  private var lastShiftIconName: String?
  private var lastRightBarIconName: String?

  // Floating 26-key press popup preview
  private let keyPopupView = ShadowContainerView()
  private let keyPopupLabel = UILabel()

  // Dynamic action buttons that adapt labels between idle and composing states
  private var t9ConfirmButton: ThemedKeyButton?
  private var t9ClearOrPunctButton: ThemedKeyButton?
  private var t9LangButton: ThemedKeyButton?
  private var t9SpaceButton: ThemedKeyButton?
  private var qwertyConfirmButton: ThemedKeyButton?
  private var qwertyLangButton: ThemedKeyButton?
  private var qwertyShiftButton: ThemedKeyButton?
  private var qwertySpaceButton: ThemedKeyButton?
  private var numericConfirmButton: ThemedKeyButton?
  private var hwBackspaceButton: ThemedKeyButton?
  private var hwClearOrPunctButton: ThemedKeyButton?
  private var hwSpaceButton: ThemedKeyButton?
  private var hwConfirmButton: ThemedKeyButton?
  private var hwLangOrPinyinButton: ThemedKeyButton?

  // Header UI (fixed height 62pt / 52pt landscape)
  private let headerContainer = CandidateHeaderView()
  private var headerHeightConstraint: NSLayoutConstraint?
  private let idleToolbarContainer = UIView()
  private let idleToolbarScroll = UIScrollView()
  private let idleToolbarContent = UIView()
  private let idleDismissButton = UIButton(type: .system)
  private var idlePillT9 = UIButton(type: .system)
  private var idlePillQwerty = UIButton(type: .system)
  private var idlePillHandwriting = UIButton(type: .system)
  private var idlePillLang = UIButton(type: .system)
  private var idlePillCharset = UIButton(type: .system)
  private var idlePillSymbols = UIButton(type: .system)
  private var idlePillEmoji = UIButton(type: .system)
  private var idleLayoutDirty = true

  private let preeditContainer = UIView()
  private var preeditHeightConstraint: NSLayoutConstraint?
  private let preeditLabel = UILabel()
  private let preeditSeparator = UIView()
  private let topBarContainer = UIView()
  private let candidateStrip = CandidateStripView()
  private var candidateScroll: KeyboardScrollView { candidateStrip.scrollView }
  private let rightBarButton = UIButton(type: .system)
  private let headerBottomSeparator = UIView()

  // Decks
  private let deckContainer = UIView()
  private let qwertyStack = UIStackView()

  private let t9RootView = UIView()
  private let t9RailContainer = UIView()
  private let t9LeftScroll = KeyboardScrollView(axis: .vertical)
  private let t9LeftContentView = UIView()
  private var t9RailButtons: [ScrollSafeButton] = []
  private var t9RailDividers: [UIView] = []
  private var lastT9RailLabels: [String] = []

  // Sogou-style categorized symbol panel
  private let symbolsRootView = UIView()
  private let symbolCategoryScroll = KeyboardScrollView(axis: .vertical)
  private let symbolCategoryContent = UIView()
  private let symbolVerticalDivider = UIView()
  private let symbolGridScroll = KeyboardScrollView(axis: .vertical)
  private let symbolGridContent = UIView()
  private let symbolBottomDivider = UIView()
  private let symbolReturnButton = UIButton(type: .system)
  private let symbolLockButton = UIButton(type: .system)
  private let symbolBackspaceButton = UIButton(type: .system)

  // Dedicated 9-key numeric pad (`123`)
  private let numericRootView = UIView()
  private let numericRailContainer = UIView()
  private let numericRailScroll = KeyboardScrollView(axis: .vertical)
  private let numericRailContent = UIView()
  private var numericRailButtons: [ScrollSafeButton] = []
  private var numericRailDividers: [UIView] = []

  // Handwriting deck
  private let handwritingRootView = UIView()
  private let hwRailContainer = UIView()
  private let hwLeftScroll = KeyboardScrollView(axis: .vertical)
  private let hwLeftContent = UIView()
  private var hwRailButtons: [ScrollSafeButton] = []
  private var hwRailDividers: [UIView] = []
  private let hwCanvasContainer = ShadowContainerView()
  private let hwCanvasView = HandwritingCanvasView()

  // Categorized Emoji panel
  private let emojiRootView = UIView()
  private let emojiGridScroll = KeyboardScrollView(axis: .vertical)
  private let emojiGridContent = UIView()
  private let emojiBottomDivider = UIView()
  private let emojiReturnButton = UIButton(type: .system)
  private let emojiTabScroll = KeyboardScrollView(axis: .horizontal)
  private let emojiTabContent = UIView()
  private let emojiBackspaceButton = UIButton(type: .system)

  // Virtualized Expanded Candidate Grid
  private let expandedRootView = UIView()
  private let expandedFilterBar = UIView()
  private var expandedFilterHeightConstraint: NSLayoutConstraint?
  private lazy var expandedAllFilterButton: ThemedKeyButton = {
    let b = ThemedKeyButton(title: "全部", fontSize: 13, fontWeight: .semibold, style: .accent, translatesAutoresizing: true) { [weak self] in
      guard let self, self.expandedSingleCharOnly else { return }
      self.triggerKeyHaptic()
      self.expandedSingleCharOnly = false
      self.applyExpandedFilterSelection()
    }
    return b
  }()
  private lazy var expandedSingleFilterButton: ThemedKeyButton = {
    let b = ThemedKeyButton(title: "单字", fontSize: 13, fontWeight: .regular, style: .action, translatesAutoresizing: true) { [weak self] in
      guard let self, !self.expandedSingleCharOnly else { return }
      self.triggerKeyHaptic()
      self.expandedSingleCharOnly = true
      self.applyExpandedFilterSelection()
    }
    return b
  }()
  private let expandedScroll = KeyboardScrollView(axis: .vertical)
  private let expandedContentView = UIView()
  private var expandedAllItems: [(globalIndex: Int, text: String)] = []
  private var expandedSingleItems: [(globalIndex: Int, text: String)] = []
  private var expandedDisplayItems: [(globalIndex: Int, text: String)] = []
  private var expandedPool: [ThemedKeyButton] = []
  private var expandedCols: Int = 4
  private var expandedSingleCharOnly: Bool = false
  private var lastExpandedWidth: CGFloat = 0

  private var heightConstraint: NSLayoutConstraint?
  private var backspaceTimer: Timer?

  override func viewDidLoad() {
    super.viewDidLoad()
    loadPersistedPreferences()
    loadRecentSymbols()
    loadRecentEmojis()
    palette = resolvedPalette()
    setupUI()
    initEngineIfNeeded()
    if isHandwritingMode {
      _ = SharedKeyboardEngine.shared.ensureHandwritingModelLoaded()
    }
    registerDarwinObserver()
    applyTheme(force: true)
    refreshHeaderIdle()
    syncDynamicKeyLabels()
    syncDeckVisibility()
  }

  deinit {
    stopBackspaceRepeat()
    cancelHandwritingFadeTimer()
    unregisterDarwinObserver()
    SharedKeyboardEngine.shared.deactivateAndFlushIfActive(controllerID: ObjectIdentifier(self))
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    cachedTzOffsetMinutes = Int16(TimeZone.current.secondsFromGMT() / 60)
    SharedKeyboardEngine.shared.activeControllerID = ObjectIdentifier(self)
    loadPersistedPreferences()
    initEngineIfNeeded()
    if isHandwritingMode {
      _ = SharedKeyboardEngine.shared.ensureHandwritingModelLoaded()
    }
    syncConfigAndPhrasesIfNeeded()
    if enableHaptics {
      impactLight.prepare()
    }
    applyTheme()
    if let s = sessionPtr {
      zhuo_session_set_t9(s, isT9Mode)
      var res = ZhuoKeyResult()
      let appId = "com.apple.UIKit.KeyboardExtension"
      appId.withCString { cApp in
        _ = zhuo_session_activate(s, cApp, &res)
      }
      applyResult(res)
      applyPersistedCharsetIfNeeded()
    }
    adaptToTextInputTraits(force: true)
    updateKeyboardHeight()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    stopBackspaceRepeat()
    cancelHandwritingFadeTimer()
    hideKeyPopup()
    SharedKeyboardEngine.shared.deactivateAndFlushIfActive(controllerID: ObjectIdentifier(self))
  }

  override func didReceiveMemoryWarning() {
    super.didReceiveMemoryWarning()
    SharedKeyboardEngine.shared.dispatchAsyncWalFlush()
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    updateKeyboardHeight()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    layoutIdleToolbarIfNeeded()
    let barH = topBarContainer.bounds.height
    if barH > 0 {
      candidateStrip.updateRowHeightIfNeeded(barH)
    }
    if didBuildT9, !t9RootView.isHidden {
      layoutRailContent(
        scroll: t9LeftScroll,
        content: t9LeftContentView,
        buttons: t9RailButtons,
        dividers: t9RailDividers,
        activeCount: lastT9RailLabels.count
      )
    }
    if didBuildHandwriting, !handwritingRootView.isHidden {
      layoutRailContent(
        scroll: hwLeftScroll,
        content: hwLeftContent,
        buttons: hwRailButtons,
        dividers: hwRailDividers,
        activeCount: Self.idlePuncts.count
      )
      hwCanvasContainer.updateShadowPathIfNeeded()
    }
    if didBuildNumeric, !numericRootView.isHidden {
      layoutRailContent(
        scroll: numericRailScroll,
        content: numericRailContent,
        buttons: numericRailButtons,
        dividers: numericRailDividers,
        activeCount: Self.numericRailSymbols.count
      )
    }
    if didBuildSymbols, !symbolsRootView.isHidden,
       abs(symbolGridScroll.bounds.width - lastSymbolGridWidth) > 0.5 {
      updateSymbolVisibleCells()
    }
    if didBuildEmoji, !emojiRootView.isHidden,
       abs(emojiGridScroll.bounds.width - lastEmojiGridWidth) > 0.5 {
      updateEmojiVisibleCells()
    }
    if didBuildExpanded, !expandedRootView.isHidden,
       abs(expandedScroll.bounds.width - lastExpandedWidth) > 0.5 {
      layoutExpandedFilterButtons()
      updateExpandedVisibleCells()
    }
  }

  override func viewWillTransition(
    to size: CGSize,
    with coordinator: UIViewControllerTransitionCoordinator
  ) {
    super.viewWillTransition(to: size, with: coordinator)
    coordinator.animate(alongsideTransition: { [weak self] _ in
      self?.updateKeyboardHeight(forWidth: size.width, height: size.height)
      self?.view.layoutIfNeeded()
    })
  }

  override func textDidChange(_ textInput: UITextInput?) {
    super.textDidChange(textInput)
    applyTheme()
    adaptToTextInputTraits(force: false)
    syncDynamicKeyLabels()
    applyAutoCapitalizationIfNeeded()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    applyTheme()
  }

  // MARK: - UIScrollViewDelegate

  func scrollViewDidScroll(_ scrollView: UIScrollView) {
    if scrollView === candidateScroll {
      candidateStrip.handleScroll(session: sessionPtr)
    } else if scrollView === expandedScroll {
      updateExpandedVisibleCells()
    } else if scrollView === symbolGridScroll {
      updateSymbolVisibleCells()
    } else if scrollView === emojiGridScroll {
      updateEmojiVisibleCells()
    }
  }

  // MARK: - UI Setup

  private func setupUI() {
    let initialHeight = resolvedKeyboardHeight()
    let hc = view.heightAnchor.constraint(equalToConstant: initialHeight)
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

    // Fixed-height header (62pt portrait/iPad, 52pt landscape) preventing XPC resize and thumb bounce.
    headerContainer.translatesAutoresizingMaskIntoConstraints = false
    let headerH = headerContainer.heightAnchor.constraint(equalToConstant: resolvedHeaderHeight())
    headerH.isActive = true
    headerHeightConstraint = headerH

    headerContainer.preeditContainer = preeditContainer
    headerContainer.topBarContainer = topBarContainer
    headerContainer.isComposingProvider = { [weak self] in
      self?.isComposing ?? false
    }

    setupIdleToolbar()
    setupComposingHeader()

    headerBottomSeparator.translatesAutoresizingMaskIntoConstraints = false
    headerContainer.addSubview(headerBottomSeparator)
    NSLayoutConstraint.activate([
      headerBottomSeparator.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
      headerBottomSeparator.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
      headerBottomSeparator.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),
      headerBottomSeparator.heightAnchor.constraint(equalToConstant: 0.5),
    ])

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

    // Lazy Deck Construction: build ONLY the active primary layout at startup.
    ensurePrimaryDeckBuilt(primaryLayout)

    // Floating 26-key press popup preview
    keyPopupView.layer.cornerRadius = 10
    keyPopupView.layer.shadowOffset = CGSize(width: 0, height: 3)
    keyPopupView.layer.shadowRadius = 6
    keyPopupView.layer.shadowOpacity = 0.35
    keyPopupView.isUserInteractionEnabled = false
    keyPopupView.isHidden = true
    keyPopupLabel.font = .systemFont(ofSize: 28, weight: .medium)
    keyPopupLabel.textAlignment = .center
    keyPopupLabel.translatesAutoresizingMaskIntoConstraints = false
    keyPopupView.addSubview(keyPopupLabel)
    NSLayoutConstraint.activate([
      keyPopupLabel.topAnchor.constraint(equalTo: keyPopupView.topAnchor),
      keyPopupLabel.bottomAnchor.constraint(equalTo: keyPopupView.bottomAnchor),
      keyPopupLabel.leadingAnchor.constraint(equalTo: keyPopupView.leadingAnchor),
      keyPopupLabel.trailingAnchor.constraint(equalTo: keyPopupView.trailingAnchor),
    ])
    view.addSubview(keyPopupView)
  }

  private func setupIdleToolbar() {
    idleToolbarContainer.backgroundColor = kHitSurfaceTint
    idleToolbarContainer.translatesAutoresizingMaskIntoConstraints = false
    headerContainer.addSubview(idleToolbarContainer)

    idleToolbarScroll.showsHorizontalScrollIndicator = false
    idleToolbarScroll.alwaysBounceHorizontal = false
    idleToolbarScroll.backgroundColor = kHitSurfaceTint
    idleToolbarScroll.translatesAutoresizingMaskIntoConstraints = false
    idleToolbarContainer.addSubview(idleToolbarScroll)

    idleToolbarContent.backgroundColor = kHitSurfaceTint
    idleToolbarScroll.addSubview(idleToolbarContent)

    idleDismissButton.backgroundColor = kHitSurfaceTint
    idleDismissButton.translatesAutoresizingMaskIntoConstraints = false
    let dismissCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
    idleDismissButton.setImage(UIImage(systemName: "keyboard.chevron.compact.down", withConfiguration: dismissCfg), for: .normal)
    idleDismissButton.addAction(UIAction { [weak self] _ in
      self?.dismissKeyboard()
    }, for: .touchUpInside)
    idleToolbarContainer.addSubview(idleDismissButton)

    NSLayoutConstraint.activate([
      idleToolbarContainer.topAnchor.constraint(equalTo: headerContainer.topAnchor),
      idleToolbarContainer.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),
      idleToolbarContainer.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
      idleToolbarContainer.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),

      idleDismissButton.topAnchor.constraint(equalTo: idleToolbarContainer.topAnchor),
      idleDismissButton.bottomAnchor.constraint(equalTo: idleToolbarContainer.bottomAnchor),
      idleDismissButton.trailingAnchor.constraint(equalTo: idleToolbarContainer.trailingAnchor),
      idleDismissButton.widthAnchor.constraint(equalToConstant: 42),

      idleToolbarScroll.topAnchor.constraint(equalTo: idleToolbarContainer.topAnchor),
      idleToolbarScroll.bottomAnchor.constraint(equalTo: idleToolbarContainer.bottomAnchor),
      idleToolbarScroll.leadingAnchor.constraint(equalTo: idleToolbarContainer.leadingAnchor),
      idleToolbarScroll.trailingAnchor.constraint(equalTo: idleDismissButton.leadingAnchor),
    ])

    idlePillT9 = makeLightweightIdlePill(title: "9键") { [weak self] in
      self?.setPrimaryLayout(.t9)
    }
    idlePillQwerty = makeLightweightIdlePill(title: "26键") { [weak self] in
      self?.setPrimaryLayout(.qwerty)
    }
    idlePillHandwriting = makeLightweightIdlePill(title: "手写") { [weak self] in
      self?.setPrimaryLayout(.handwriting)
    }
    idlePillLang = makeLightweightIdlePill(title: "中") { [weak self] in
      self?.toggleInputMode()
    }
    idlePillCharset = makeLightweightIdlePill(title: "简") { [weak self] in
      self?.toggleCharset()
    }
    idlePillSymbols = makeLightweightIdlePill(title: "符号") { [weak self] in
      guard let self else { return }
      self.openDeckOverlay(self.deckOverlay == .symbols ? .none : .symbols)
    }
    idlePillEmoji = makeLightweightIdlePill(symbolName: "face.smiling") { [weak self] in
      guard let self else { return }
      self.openDeckOverlay(self.deckOverlay == .emoji ? .none : .emoji)
    }

    for btn in [idlePillT9, idlePillQwerty, idlePillHandwriting, idlePillLang, idlePillCharset, idlePillSymbols, idlePillEmoji] {
      idleToolbarContent.addSubview(btn)
    }
  }

  private func makeLightweightIdlePill(
    title: String? = nil,
    symbolName: String? = nil,
    action: @escaping () -> Void
  ) -> UIButton {
    let btn = UIButton(type: .system)
    btn.layer.cornerRadius = 6
    if let title {
      btn.setTitle(title, for: .normal)
      btn.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
    } else if let symbolName {
      let symCfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
      btn.setImage(UIImage(systemName: symbolName, withConfiguration: symCfg), for: .normal)
    }
    btn.addAction(UIAction { [weak self] _ in
      self?.triggerKeyHaptic()
      action()
    }, for: .touchUpInside)
    return btn
  }

  private func setupComposingHeader() {
    preeditContainer.translatesAutoresizingMaskIntoConstraints = false
    let preH = preeditContainer.heightAnchor.constraint(equalToConstant: 20)
    preH.isActive = true
    preeditHeightConstraint = preH
    preeditContainer.isHidden = true
    let preeditPan = UIPanGestureRecognizer(target: self, action: #selector(handlePreeditPan(_:)))
    preeditContainer.addGestureRecognizer(preeditPan)
    let preeditTap = UITapGestureRecognizer(target: self, action: #selector(handlePreeditTap(_:)))
    preeditContainer.addGestureRecognizer(preeditTap)
    headerContainer.addSubview(preeditContainer)

    preeditLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
    preeditLabel.lineBreakMode = .byTruncatingHead
    preeditLabel.translatesAutoresizingMaskIntoConstraints = false
    preeditContainer.addSubview(preeditLabel)

    preeditSeparator.translatesAutoresizingMaskIntoConstraints = false
    preeditContainer.addSubview(preeditSeparator)

    topBarContainer.translatesAutoresizingMaskIntoConstraints = false
    topBarContainer.isHidden = true
    headerContainer.addSubview(topBarContainer)

    candidateScroll.delegate = self
    candidateScroll.translatesAutoresizingMaskIntoConstraints = false
    candidateStrip.onSelectCandidate = { [weak self] idx, isDirectPage in
      guard let self, let sess = self.sessionPtr else { return }
      self.triggerKeyHaptic()
      if isDirectPage {
        var next = ZhuoKeyResult()
        if zhuo_session_select_candidate(sess, UInt32(idx), &next) {
          self.applyResult(next)
        }
        return
      }
      if self.isHandwritingCandidatesActive || self.isAssociativeCandidatesActive {
        self.commitHandwritingCandidate(at: UInt32(idx))
        return
      }
      var next = ZhuoKeyResult()
      if zhuo_session_select_candidate_at(sess, UInt32(idx), &next) {
        self.applyResult(next)
      }
    }
    candidateStrip.onLongPressCandidate = { [weak self] idx, btn in
      self?.suppressCandidate(at: idx, barButton: btn, expandedButton: nil)
    }
    topBarContainer.addSubview(candidateScroll)

    rightBarButton.translatesAutoresizingMaskIntoConstraints = false
    rightBarButton.addAction(UIAction { [weak self] _ in
      self?.handleRightBarButtonTap()
    }, for: .touchUpInside)
    topBarContainer.addSubview(rightBarButton)

    NSLayoutConstraint.activate([
      preeditContainer.topAnchor.constraint(equalTo: headerContainer.topAnchor),
      preeditContainer.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
      preeditContainer.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),

      preeditLabel.leadingAnchor.constraint(equalTo: preeditContainer.leadingAnchor, constant: 14),
      preeditLabel.trailingAnchor.constraint(equalTo: preeditContainer.trailingAnchor, constant: -12),
      preeditLabel.centerYAnchor.constraint(equalTo: preeditContainer.centerYAnchor),

      preeditSeparator.leadingAnchor.constraint(equalTo: preeditContainer.leadingAnchor),
      preeditSeparator.trailingAnchor.constraint(equalTo: preeditContainer.trailingAnchor),
      preeditSeparator.bottomAnchor.constraint(equalTo: preeditContainer.bottomAnchor),
      preeditSeparator.heightAnchor.constraint(equalToConstant: 0.5),

      topBarContainer.topAnchor.constraint(equalTo: preeditContainer.bottomAnchor),
      topBarContainer.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
      topBarContainer.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
      topBarContainer.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),

      candidateScroll.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
      candidateScroll.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
      candidateScroll.leadingAnchor.constraint(equalTo: topBarContainer.leadingAnchor),
      candidateScroll.trailingAnchor.constraint(equalTo: rightBarButton.leadingAnchor),

      rightBarButton.topAnchor.constraint(equalTo: topBarContainer.topAnchor),
      rightBarButton.bottomAnchor.constraint(equalTo: topBarContainer.bottomAnchor),
      rightBarButton.trailingAnchor.constraint(equalTo: topBarContainer.trailingAnchor),
      rightBarButton.widthAnchor.constraint(equalToConstant: 42),
    ])
  }

  private func pinDeckSubview(_ sub: UIView) {
    sub.translatesAutoresizingMaskIntoConstraints = false
    deckContainer.addSubview(sub)
    NSLayoutConstraint.activate([
      sub.topAnchor.constraint(equalTo: deckContainer.topAnchor),
      sub.leadingAnchor.constraint(equalTo: deckContainer.leadingAnchor),
      sub.trailingAnchor.constraint(equalTo: deckContainer.trailingAnchor),
      sub.bottomAnchor.constraint(equalTo: deckContainer.bottomAnchor),
    ])
  }

  private func ensurePrimaryDeckBuilt(_ layout: PrimaryKeyboardLayout) {
    switch layout {
    case .qwerty:
      ensureQwertyDeckBuilt()
    case .t9:
      ensureT9DeckBuilt()
    case .handwriting:
      ensureHandwritingDeckBuilt()
    }
  }

  private func ensureQwertyDeckBuilt() {
    guard !didBuildQwerty else { return }
    didBuildQwerty = true
    pinDeckSubview(qwertyStack)
    buildQwertyDeck()
    if shiftState != .off {
      let upper = true
      for b in letterButtons {
        let current = b.title(for: .normal) ?? ""
        b.setTitle(upper ? current.uppercased() : current.lowercased(), for: .normal)
      }
      updateShiftButtonAppearance()
    }
    syncDynamicKeyLabels()
  }

  private func ensureT9DeckBuilt() {
    guard !didBuildT9 else { return }
    didBuildT9 = true
    pinDeckSubview(t9RootView)
    buildT9Deck()
    t9RailContainer.backgroundColor = palette.railBackground
    renderT9LeftRail()
    syncDynamicKeyLabels()
  }

  private func ensureHandwritingDeckBuilt() {
    guard !didBuildHandwriting else { return }
    didBuildHandwriting = true
    pinDeckSubview(handwritingRootView)
    buildHandwritingDeck()
    applyHandwritingThemeProperties()
    renderHandwritingLeftRail()
    syncDynamicKeyLabels()
  }

  private func ensureSymbolsDeckBuilt() {
    guard !didBuildSymbols else { return }
    didBuildSymbols = true
    pinDeckSubview(symbolsRootView)
    buildSymbolsDeck()
    applySymbolsThemeProperties()
  }

  private func ensureNumericDeckBuilt() {
    guard !didBuildNumeric else { return }
    didBuildNumeric = true
    pinDeckSubview(numericRootView)
    buildNumericDeck()
    numericRailContainer.backgroundColor = palette.railBackground
    renderNumericLeftRail()
    syncDynamicKeyLabels()
  }

  private func ensureEmojiDeckBuilt() {
    guard !didBuildEmoji else { return }
    didBuildEmoji = true
    pinDeckSubview(emojiRootView)
    buildEmojiDeck()
    applyEmojiThemeProperties()
  }

  private func ensureExpandedDeckBuilt() {
    guard !didBuildExpanded else { return }
    didBuildExpanded = true
    pinDeckSubview(expandedRootView)
    buildExpandedDeck()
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
      attachKeyPopup(to: btn)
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
      attachKeyPopup(to: btn)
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
      attachKeyPopup(to: btn)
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
      self?.openDeckOverlay(.numeric)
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
      self?.handleSpaceTap()
    }
    spaceBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
    attachSpaceCursorPan(to: spaceBtn)
    qwertySpaceButton = spaceBtn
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

    let centerRow4 = UIStackView()
    centerRow4.axis = .horizontal
    centerRow4.spacing = gap

    let numBtn = registerKey(title: "123", fontSize: 15, fontWeight: .medium, style: .action) { [weak self] in
      self?.openDeckOverlay(.numeric)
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
      self?.handleSpaceTap()
    }
    spaceBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
    attachSpaceCursorPan(to: spaceBtn)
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

    t9RailContainer.layer.cornerRadius = 7
    t9RailContainer.clipsToBounds = true
    t9RailContainer.translatesAutoresizingMaskIntoConstraints = false

    t9LeftScroll.showsVerticalScrollIndicator = true
    t9LeftScroll.alwaysBounceVertical = true
    t9LeftScroll.snapContainer = t9LeftContentView
    t9LeftScroll.snapLeadingEdge = true
    t9LeftScroll.translatesAutoresizingMaskIntoConstraints = false
    t9RailContainer.addSubview(t9LeftScroll)

    t9LeftContentView.backgroundColor = kHitSurfaceTint
    t9LeftScroll.addSubview(t9LeftContentView)

    NSLayoutConstraint.activate([
      t9LeftScroll.topAnchor.constraint(equalTo: t9RailContainer.topAnchor),
      t9LeftScroll.bottomAnchor.constraint(equalTo: t9RailContainer.bottomAnchor),
      t9LeftScroll.leadingAnchor.constraint(equalTo: t9RailContainer.leadingAnchor),
      t9LeftScroll.trailingAnchor.constraint(equalTo: t9RailContainer.trailingAnchor),
    ])

    let symLeftBtn = registerKey(title: "符", fontSize: 16, fontWeight: .medium, style: .action) { [weak self] in
      self?.openDeckOverlay(.symbols)
    }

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

  // MARK: - Sogou-Style Categorized Symbol Panel (`符` / `符号`)

  private func buildSymbolsDeck() {
    let bodyView = UIView()
    bodyView.translatesAutoresizingMaskIntoConstraints = false
    symbolsRootView.addSubview(bodyView)

    symbolCategoryScroll.showsVerticalScrollIndicator = false
    symbolCategoryScroll.alwaysBounceVertical = true
    symbolCategoryScroll.translatesAutoresizingMaskIntoConstraints = false
    bodyView.addSubview(symbolCategoryScroll)

    symbolCategoryContent.backgroundColor = kHitSurfaceTint
    symbolCategoryScroll.addSubview(symbolCategoryContent)

    symbolVerticalDivider.translatesAutoresizingMaskIntoConstraints = false
    bodyView.addSubview(symbolVerticalDivider)

    symbolGridScroll.showsVerticalScrollIndicator = false
    symbolGridScroll.alwaysBounceVertical = true
    symbolGridScroll.delegate = self
    symbolGridScroll.translatesAutoresizingMaskIntoConstraints = false
    bodyView.addSubview(symbolGridScroll)

    symbolGridContent.backgroundColor = kHitSurfaceTint
    symbolGridScroll.addSubview(symbolGridContent)

    // Bottom bar: 返回 | 🔒(lock) | ⌫
    symbolBottomDivider.translatesAutoresizingMaskIntoConstraints = false
    symbolsRootView.addSubview(symbolBottomDivider)

    let bottomBar = UIView()
    bottomBar.translatesAutoresizingMaskIntoConstraints = false
    symbolsRootView.addSubview(bottomBar)

    symbolReturnButton.setTitle("返回", for: .normal)
    symbolReturnButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
    symbolReturnButton.translatesAutoresizingMaskIntoConstraints = false
    symbolReturnButton.addAction(UIAction { [weak self] _ in
      self?.openDeckOverlay(.none)
    }, for: .touchUpInside)
    bottomBar.addSubview(symbolReturnButton)

    symbolLockButton.translatesAutoresizingMaskIntoConstraints = false
    symbolLockButton.addAction(UIAction { [weak self] _ in
      self?.toggleSymbolLock()
    }, for: .touchUpInside)
    bottomBar.addSubview(symbolLockButton)

    let bsCfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    symbolBackspaceButton.setImage(UIImage(systemName: "delete.left", withConfiguration: bsCfg), for: .normal)
    symbolBackspaceButton.translatesAutoresizingMaskIntoConstraints = false
    symbolBackspaceButton.addAction(UIAction { [weak self] _ in
      self?.handleMobileKey(1)
    }, for: .touchUpInside)
    attachBackspaceRepeat(to: symbolBackspaceButton)
    bottomBar.addSubview(symbolBackspaceButton)

    NSLayoutConstraint.activate([
      bodyView.topAnchor.constraint(equalTo: symbolsRootView.topAnchor),
      bodyView.leadingAnchor.constraint(equalTo: symbolsRootView.leadingAnchor),
      bodyView.trailingAnchor.constraint(equalTo: symbolsRootView.trailingAnchor),
      bodyView.bottomAnchor.constraint(equalTo: symbolBottomDivider.topAnchor),

      symbolCategoryScroll.topAnchor.constraint(equalTo: bodyView.topAnchor),
      symbolCategoryScroll.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor),
      symbolCategoryScroll.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
      symbolCategoryScroll.widthAnchor.constraint(equalToConstant: 72),

      symbolVerticalDivider.topAnchor.constraint(equalTo: bodyView.topAnchor),
      symbolVerticalDivider.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor),
      symbolVerticalDivider.leadingAnchor.constraint(equalTo: symbolCategoryScroll.trailingAnchor),
      symbolVerticalDivider.widthAnchor.constraint(equalToConstant: 0.5),

      symbolGridScroll.topAnchor.constraint(equalTo: bodyView.topAnchor),
      symbolGridScroll.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor),
      symbolGridScroll.leadingAnchor.constraint(equalTo: symbolVerticalDivider.trailingAnchor),
      symbolGridScroll.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),

      symbolBottomDivider.leadingAnchor.constraint(equalTo: symbolsRootView.leadingAnchor),
      symbolBottomDivider.trailingAnchor.constraint(equalTo: symbolsRootView.trailingAnchor),
      symbolBottomDivider.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
      symbolBottomDivider.heightAnchor.constraint(equalToConstant: 0.5),

      bottomBar.leadingAnchor.constraint(equalTo: symbolsRootView.leadingAnchor),
      bottomBar.trailingAnchor.constraint(equalTo: symbolsRootView.trailingAnchor),
      bottomBar.bottomAnchor.constraint(equalTo: symbolsRootView.bottomAnchor),
      bottomBar.heightAnchor.constraint(equalToConstant: 40),

      symbolReturnButton.topAnchor.constraint(equalTo: bottomBar.topAnchor),
      symbolReturnButton.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
      symbolReturnButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
      symbolReturnButton.widthAnchor.constraint(equalToConstant: 72),

      symbolLockButton.topAnchor.constraint(equalTo: bottomBar.topAnchor),
      symbolLockButton.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
      symbolLockButton.centerXAnchor.constraint(equalTo: bottomBar.centerXAnchor),
      symbolLockButton.widthAnchor.constraint(equalToConstant: 64),

      symbolBackspaceButton.topAnchor.constraint(equalTo: bottomBar.topAnchor),
      symbolBackspaceButton.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
      symbolBackspaceButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
      symbolBackspaceButton.widthAnchor.constraint(equalToConstant: 64),
    ])

    symbolCategoryButtons.removeAll()
    let catHeight: CGFloat = 43
    for (idx, cat) in SymbolCatalog.categories.enumerated() {
      let btn = UIButton(type: .system)
      btn.setTitle(cat.title, for: .normal)
      btn.titleLabel?.font = .systemFont(ofSize: 15, weight: .regular)
      btn.frame = CGRect(x: 0, y: CGFloat(idx) * catHeight, width: 72, height: catHeight)
      btn.addAction(UIAction { [weak self] _ in
        self?.selectSymbolCategory(idx)
      }, for: .touchUpInside)
      symbolCategoryContent.addSubview(btn)
      symbolCategoryButtons.append(btn)
    }
    let catTotalH = CGFloat(SymbolCatalog.categories.count) * catHeight
    symbolCategoryContent.frame = CGRect(x: 0, y: 0, width: 72, height: catTotalH)
    symbolCategoryScroll.contentSize = CGSize(width: 72, height: catTotalH)

    // Pre-allocate pooled symbol grid cells (0 UIStackViews)
    symbolGridPool.reserveCapacity(32)
    for _ in 0..<28 {
      let cell = createPooledSymbolCell()
      cell.isHidden = true
      symbolGridPool.append(cell)
      symbolGridContent.addSubview(cell)
    }

    renderSymbolGrid()
    updateSymbolLockAppearance()
  }

  private func createPooledSymbolCell() -> SymbolGridCellButton {
    SymbolGridCellButton { [weak self] sym in
      self?.handleSymbolGridTap(sym)
    }
  }

  private func selectSymbolCategory(_ index: Int) {
    guard index >= 0 && index < SymbolCatalog.categories.count else { return }
    selectedSymbolCategoryIndex = index
    updateSymbolCategoryAppearance()
    renderSymbolGrid()
  }

  private func itemsForSelectedSymbolCategory() -> [SymbolItem] {
    if selectedSymbolCategoryIndex == 0 {
      var seen = Set<String>()
      var combined: [SymbolItem] = []
      for raw in recentSymbols {
        if seen.insert(raw).inserted {
          let badge = SymbolCatalog.isAsciiLookalike(raw) ? "英" : nil
          combined.append(SymbolItem(raw, badge: badge))
        }
      }
      for item in SymbolCatalog.frequentCurated {
        if seen.insert(item.text).inserted {
          combined.append(item)
        }
      }
      return combined
    }
    return SymbolCatalog.categories[selectedSymbolCategoryIndex].items
  }

  private func renderSymbolGrid() {
    guard didBuildSymbols else { return }
    symbolCategoryItems = itemsForSelectedSymbolCategory()
    symbolGridScroll.setContentOffset(.zero, animated: false)
    updateSymbolVisibleCells()
  }

  private func updateSymbolVisibleCells() {
    guard didBuildSymbols else { return }
    let items = symbolCategoryItems
    let cols = 4
    let rowH: CGFloat = 43
    let totalRows = (items.count + cols - 1) / cols
    let gridW = symbolGridScroll.bounds.width > 0 ? symbolGridScroll.bounds.width : 290
    lastSymbolGridWidth = gridW
    let contentH = CGFloat(totalRows) * rowH
    symbolGridContent.frame = CGRect(x: 0, y: 0, width: gridW, height: contentH)
    symbolGridScroll.contentSize = CGSize(width: gridW, height: contentH)

    guard !items.isEmpty else {
      for cell in symbolGridPool { cell.isHidden = true }
      return
    }

    let viewportH = symbolGridScroll.bounds.height > 0 ? symbolGridScroll.bounds.height : 220
    let offsetY = symbolGridScroll.contentOffset.y
    let firstRow = max(0, Int(floor(offsetY / rowH)) - 1)
    let lastRow = min(totalRows - 1, Int(ceil((offsetY + viewportH) / rowH)) + 1)
    guard firstRow <= lastRow else {
      for cell in symbolGridPool { cell.isHidden = true }
      return
    }

    let startIdx = firstRow * cols
    let endIdx = min(items.count - 1, lastRow * cols + (cols - 1))
    let needed = endIdx - startIdx + 1
    while symbolGridPool.count < needed {
      let cell = createPooledSymbolCell()
      symbolGridPool.append(cell)
      symbolGridContent.addSubview(cell)
    }

    let cellW = gridW / CGFloat(cols)
    let isDark = lastAppliedDark ?? isDarkAppearance()
    for slot in 0..<needed {
      let idx = startIdx + slot
      let r = idx / cols
      let c = idx % cols
      let cell = symbolGridPool[slot]
      cell.configure(item: items[idx], showRightBorder: c < cols - 1, palette: palette, isDark: isDark)
      cell.frame = CGRect(x: CGFloat(c) * cellW, y: CGFloat(r) * rowH, width: cellW, height: rowH)
      cell.isHidden = false
    }
    for slot in needed..<symbolGridPool.count {
      symbolGridPool[slot].isHidden = true
    }
  }

  private func updateSymbolCategoryAppearance() {
    guard didBuildSymbols else { return }
    for (idx, btn) in symbolCategoryButtons.enumerated() {
      let active = idx == selectedSymbolCategoryIndex
      btn.titleLabel?.font = .systemFont(ofSize: 15, weight: active ? .semibold : .regular)
      btn.setTitleColor(active ? palette.textPrimary : palette.textSecondary, for: .normal)
      btn.backgroundColor = active ? palette.actionKeyHighlighted : .clear
    }
  }

  private func toggleSymbolLock() {
    isSymbolLocked.toggle()
    updateSymbolLockAppearance()
  }

  private func updateSymbolLockAppearance() {
    guard didBuildSymbols else { return }
    let icon = isSymbolLocked ? "lock.fill" : "lock.open"
    if lastSymbolLockIconName != icon {
      lastSymbolLockIconName = icon
      let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
      symbolLockButton.setImage(UIImage(systemName: icon, withConfiguration: cfg), for: .normal)
    }
    symbolLockButton.tintColor = isSymbolLocked ? palette.candidateHighlight : palette.textSecondary
  }

  private func handleSymbolGridTap(_ sym: String) {
    handleDirectSymbol(sym)
    recordRecentSymbol(sym)
    if !isSymbolLocked {
      openDeckOverlay(.none)
    }
  }

  private func loadRecentSymbols() {
    if let saved = UserDefaults.standard.stringArray(forKey: Self.recentSymbolsPrefKey) {
      recentSymbols = Array(saved.prefix(12))
    }
  }

  private func recordRecentSymbol(_ sym: String) {
    recentSymbols.removeAll { $0 == sym }
    recentSymbols.insert(sym, at: 0)
    if recentSymbols.count > 12 {
      recentSymbols = Array(recentSymbols.prefix(12))
    }
    UserDefaults.standard.set(recentSymbols, forKey: Self.recentSymbolsPrefKey)
  }

  // MARK: - Dedicated 9-Key Numeric Pad (`123`)

  private func buildNumericDeck() {
    let gap: CGFloat = 6

    let centerStack = UIStackView()
    centerStack.axis = .vertical
    centerStack.spacing = gap
    centerStack.distribution = .fillEqually
    centerStack.translatesAutoresizingMaskIntoConstraints = false

    let digitRows = [
      ["1", "2", "3"],
      ["4", "5", "6"],
      ["7", "8", "9"],
    ]
    var rowViews: [UIView] = []
    for row in digitRows {
      let line = UIStackView()
      line.axis = .horizontal
      line.spacing = gap
      line.distribution = .fillEqually
      for d in row {
        line.addArrangedSubview(
          registerKey(title: d, fontSize: 20, fontWeight: .regular, style: .primary) { [weak self] in
            self?.handleDirectSymbol(d)
          }
        )
      }
      centerStack.addArrangedSubview(line)
      rowViews.append(line)
    }

    let row4 = UIStackView()
    row4.axis = .horizontal
    row4.spacing = gap

    let backBtn = registerKey(title: "返回", fontSize: 15, fontWeight: .medium, style: .action) { [weak self] in
      self?.openDeckOverlay(.none)
    }
    backBtn.widthAnchor.constraint(equalToConstant: 56).isActive = true
    row4.addArrangedSubview(backBtn)

    let zeroBtn = registerKey(title: "0", fontSize: 20, fontWeight: .regular, style: .primary) { [weak self] in
      self?.handleDirectSymbol("0")
    }
    zeroBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
    row4.addArrangedSubview(zeroBtn)

    let dotBtn = registerKey(title: ".", fontSize: 20, fontWeight: .semibold, style: .action) { [weak self] in
      self?.handleDirectSymbol(".")
    }
    dotBtn.widthAnchor.constraint(equalToConstant: 48).isActive = true
    row4.addArrangedSubview(dotBtn)

    centerStack.addArrangedSubview(row4)
    rowViews.append(row4)

    numericRailContainer.layer.cornerRadius = 7
    numericRailContainer.clipsToBounds = true
    numericRailContainer.translatesAutoresizingMaskIntoConstraints = false

    numericRailScroll.showsVerticalScrollIndicator = true
    numericRailScroll.alwaysBounceVertical = true
    numericRailScroll.snapContainer = numericRailContent
    numericRailScroll.snapLeadingEdge = true
    numericRailScroll.translatesAutoresizingMaskIntoConstraints = false
    numericRailContainer.addSubview(numericRailScroll)

    numericRailContent.backgroundColor = kHitSurfaceTint
    numericRailScroll.addSubview(numericRailContent)

    NSLayoutConstraint.activate([
      numericRailScroll.topAnchor.constraint(equalTo: numericRailContainer.topAnchor),
      numericRailScroll.bottomAnchor.constraint(equalTo: numericRailContainer.bottomAnchor),
      numericRailScroll.leadingAnchor.constraint(equalTo: numericRailContainer.leadingAnchor),
      numericRailScroll.trailingAnchor.constraint(equalTo: numericRailContainer.trailingAnchor),
    ])

    let toSymBtn = registerKey(title: "符", fontSize: 16, fontWeight: .medium, style: .action) { [weak self] in
      self?.openDeckOverlay(.symbols)
    }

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

    rightStack.addArrangedSubview(
      registerKey(title: "空格", fontSize: 15, fontWeight: .regular, style: .action) { [weak self] in
        self?.handleDirectSymbol(" ")
      }
    )

    rightStack.addArrangedSubview(
      registerKey(title: ":", fontSize: 18, fontWeight: .medium, style: .action) { [weak self] in
        self?.handleDirectSymbol(":")
      }
    )

    let numConfirm = registerKey(title: "换行", fontSize: 15, fontWeight: .semibold, style: .accent) { [weak self] in
      self?.handleConfirmKey()
    }
    numericConfirmButton = numConfirm
    rightStack.addArrangedSubview(numConfirm)

    numericRootView.addSubview(numericRailContainer)
    numericRootView.addSubview(toSymBtn)
    numericRootView.addSubview(centerStack)
    numericRootView.addSubview(rightStack)

    let row3 = rowViews[2]
    NSLayoutConstraint.activate([
      numericRailContainer.topAnchor.constraint(equalTo: numericRootView.topAnchor),
      numericRailContainer.leadingAnchor.constraint(equalTo: numericRootView.leadingAnchor),
      numericRailContainer.widthAnchor.constraint(equalToConstant: 56),
      numericRailContainer.bottomAnchor.constraint(equalTo: row3.bottomAnchor),

      toSymBtn.topAnchor.constraint(equalTo: row4.topAnchor),
      toSymBtn.bottomAnchor.constraint(equalTo: row4.bottomAnchor),
      toSymBtn.leadingAnchor.constraint(equalTo: numericRootView.leadingAnchor),
      toSymBtn.widthAnchor.constraint(equalToConstant: 56),

      centerStack.topAnchor.constraint(equalTo: numericRootView.topAnchor),
      centerStack.bottomAnchor.constraint(equalTo: numericRootView.bottomAnchor),
      centerStack.leadingAnchor.constraint(equalTo: numericRailContainer.trailingAnchor, constant: gap),
      centerStack.trailingAnchor.constraint(equalTo: rightStack.leadingAnchor, constant: -gap),

      rightStack.topAnchor.constraint(equalTo: numericRootView.topAnchor),
      rightStack.bottomAnchor.constraint(equalTo: numericRootView.bottomAnchor),
      rightStack.trailingAnchor.constraint(equalTo: numericRootView.trailingAnchor),
      rightStack.widthAnchor.constraint(equalToConstant: 64),
    ])
  }

  // MARK: - Handwriting Deck

  private func buildHandwritingDeck() {
    let gap: CGFloat = 6

    hwRailContainer.layer.cornerRadius = 7
    hwRailContainer.clipsToBounds = true
    hwRailContainer.translatesAutoresizingMaskIntoConstraints = false

    hwLeftScroll.showsVerticalScrollIndicator = true
    hwLeftScroll.alwaysBounceVertical = true
    hwLeftScroll.snapContainer = hwLeftContent
    hwLeftScroll.snapLeadingEdge = true
    hwLeftScroll.translatesAutoresizingMaskIntoConstraints = false
    hwRailContainer.addSubview(hwLeftScroll)

    hwLeftContent.backgroundColor = kHitSurfaceTint
    hwLeftScroll.addSubview(hwLeftContent)

    NSLayoutConstraint.activate([
      hwLeftScroll.topAnchor.constraint(equalTo: hwRailContainer.topAnchor),
      hwLeftScroll.bottomAnchor.constraint(equalTo: hwRailContainer.bottomAnchor),
      hwLeftScroll.leadingAnchor.constraint(equalTo: hwRailContainer.leadingAnchor),
      hwLeftScroll.trailingAnchor.constraint(equalTo: hwRailContainer.trailingAnchor),
    ])

    let symLeftBtn = registerKey(title: "符", fontSize: 16, fontWeight: .medium, style: .action) { [weak self] in
      self?.openDeckOverlay(.symbols)
    }

    hwCanvasContainer.layer.cornerRadius = 9
    hwCanvasContainer.layer.shadowOffset = CGSize(width: 0, height: 1)
    hwCanvasContainer.layer.shadowRadius = 0.5
    hwCanvasContainer.layer.shadowOpacity = 1
    hwCanvasContainer.translatesAutoresizingMaskIntoConstraints = false

    hwCanvasView.translatesAutoresizingMaskIntoConstraints = false
    hwCanvasView.onStrokeBegan = { [weak self] in
      self?.handleHandwritingStrokeBegan()
    }
    hwCanvasView.onStrokesChanged = { [weak self] strokes in
      self?.handleHandwritingStrokesChanged(strokes)
    }
    hwCanvasContainer.addSubview(hwCanvasView)
    NSLayoutConstraint.activate([
      hwCanvasView.topAnchor.constraint(equalTo: hwCanvasContainer.topAnchor),
      hwCanvasView.bottomAnchor.constraint(equalTo: hwCanvasContainer.bottomAnchor),
      hwCanvasView.leadingAnchor.constraint(equalTo: hwCanvasContainer.leadingAnchor),
      hwCanvasView.trailingAnchor.constraint(equalTo: hwCanvasContainer.trailingAnchor),
    ])

    let bottomRow = UIStackView()
    bottomRow.axis = .horizontal
    bottomRow.spacing = gap
    bottomRow.translatesAutoresizingMaskIntoConstraints = false

    let numBtn = registerKey(title: "123", fontSize: 15, fontWeight: .medium, style: .action) { [weak self] in
      self?.openDeckOverlay(.numeric)
    }
    numBtn.widthAnchor.constraint(equalToConstant: 48).isActive = true
    bottomRow.addArrangedSubview(numBtn)

    if needsInputModeSwitchKey {
      let globe = registerKey(symbolName: "globe", fontSize: 16, style: .action) { [weak self] in
        self?.advanceToNextInputMode()
      }
      globe.widthAnchor.constraint(equalToConstant: 36).isActive = true
      bottomRow.addArrangedSubview(globe)
    }

    let spaceBtn = registerKey(title: "空格", fontSize: 15, fontWeight: .regular, style: .primary) { [weak self] in
      self?.handleHandwritingSpaceTap()
    }
    spaceBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
    attachSpaceCursorPan(to: spaceBtn)
    hwSpaceButton = spaceBtn
    bottomRow.addArrangedSubview(spaceBtn)

    let rightStack = UIStackView()
    rightStack.axis = .vertical
    rightStack.spacing = gap
    rightStack.distribution = .fillEqually
    rightStack.translatesAutoresizingMaskIntoConstraints = false

    let bsBtn = registerKey(symbolName: "delete.left", fontSize: 18, style: .action) { [weak self] in
      self?.handleHandwritingBackspaceTap()
    }
    attachBackspaceRepeat(to: bsBtn)
    hwBackspaceButton = bsBtn
    rightStack.addArrangedSubview(bsBtn)

    let clearBtn = registerKey(title: "。", fontSize: 16, fontWeight: .medium, style: .action) { [weak self] in
      self?.handleHandwritingClearOrPunctTap()
    }
    hwClearOrPunctButton = clearBtn
    rightStack.addArrangedSubview(clearBtn)

    let pinyinBtn = registerKey(title: "拼音", fontSize: 14, fontWeight: .medium, style: .action) { [weak self] in
      self?.setPrimaryLayout(.qwerty)
    }
    hwLangOrPinyinButton = pinyinBtn
    rightStack.addArrangedSubview(pinyinBtn)

    let confirmBtn = registerKey(title: "换行", fontSize: 15, fontWeight: .semibold, style: .accent) { [weak self] in
      self?.handleHandwritingConfirmTap()
    }
    hwConfirmButton = confirmBtn
    rightStack.addArrangedSubview(confirmBtn)

    handwritingRootView.addSubview(hwRailContainer)
    handwritingRootView.addSubview(symLeftBtn)
    handwritingRootView.addSubview(hwCanvasContainer)
    handwritingRootView.addSubview(bottomRow)
    handwritingRootView.addSubview(rightStack)

    NSLayoutConstraint.activate([
      rightStack.topAnchor.constraint(equalTo: handwritingRootView.topAnchor),
      rightStack.bottomAnchor.constraint(equalTo: handwritingRootView.bottomAnchor),
      rightStack.trailingAnchor.constraint(equalTo: handwritingRootView.trailingAnchor),
      rightStack.widthAnchor.constraint(equalToConstant: 64),

      bottomRow.leadingAnchor.constraint(equalTo: symLeftBtn.trailingAnchor, constant: gap),
      bottomRow.trailingAnchor.constraint(equalTo: rightStack.leadingAnchor, constant: -gap),
      bottomRow.bottomAnchor.constraint(equalTo: handwritingRootView.bottomAnchor),
      bottomRow.heightAnchor.constraint(equalTo: confirmBtn.heightAnchor),

      symLeftBtn.topAnchor.constraint(equalTo: bottomRow.topAnchor),
      symLeftBtn.bottomAnchor.constraint(equalTo: bottomRow.bottomAnchor),
      symLeftBtn.leadingAnchor.constraint(equalTo: handwritingRootView.leadingAnchor),
      symLeftBtn.widthAnchor.constraint(equalToConstant: 52),

      hwRailContainer.topAnchor.constraint(equalTo: handwritingRootView.topAnchor),
      hwRailContainer.leadingAnchor.constraint(equalTo: handwritingRootView.leadingAnchor),
      hwRailContainer.widthAnchor.constraint(equalToConstant: 52),
      hwRailContainer.bottomAnchor.constraint(equalTo: bottomRow.topAnchor, constant: -gap),

      hwCanvasContainer.topAnchor.constraint(equalTo: handwritingRootView.topAnchor),
      hwCanvasContainer.leadingAnchor.constraint(equalTo: hwRailContainer.trailingAnchor, constant: gap),
      hwCanvasContainer.trailingAnchor.constraint(equalTo: rightStack.leadingAnchor, constant: -gap),
      hwCanvasContainer.bottomAnchor.constraint(equalTo: bottomRow.topAnchor, constant: -gap),
    ])
  }

  private func populateStaticRail(
    items: [String],
    fontSize: CGFloat,
    scroll: KeyboardScrollView,
    content: UIView,
    buttons: inout [ScrollSafeButton],
    dividers: inout [UIView]
  ) {
    if buttons.isEmpty {
      for _ in items {
        let btn = ScrollSafeButton(onTapPayload: { [weak self] sym in
          self?.triggerKeyHaptic()
          self?.handleDirectSymbol(sym)
        })
        btn.titleLabel?.font = .systemFont(ofSize: fontSize, weight: .regular)
        btn.backgroundColor = kHitSurfaceTint
        buttons.append(btn)
        content.addSubview(btn)
      }
      for _ in 0..<max(0, items.count - 1) {
        let div = UIView()
        dividers.append(div)
        content.addSubview(div)
      }
    }

    for (idx, item) in items.enumerated() {
      let btn = buttons[idx]
      btn.payload = item
      if btn.title(for: .normal) != item {
        btn.setTitle(item, for: .normal)
      }
      btn.setTitleColor(palette.textPrimary, for: .normal)
      btn.isHidden = false
    }
    for div in dividers {
      div.backgroundColor = palette.railDivider
      div.isHidden = false
    }
    scroll.alwaysBounceVertical = items.count > 4
    layoutRailContent(scroll: scroll, content: content, buttons: buttons, dividers: dividers, activeCount: items.count)
  }

  private func layoutRailContent(
    scroll: KeyboardScrollView,
    content: UIView,
    buttons: [ScrollSafeButton],
    dividers: [UIView],
    activeCount: Int
  ) {
    guard activeCount > 0 else {
      content.frame = .zero
      scroll.contentSize = .zero
      return
    }
    let width = scroll.bounds.width > 0 ? scroll.bounds.width : 56
    let rowH: CGFloat = 36
    let divH: CGFloat = 0.5
    var y: CGFloat = 0
    for i in 0..<activeCount {
      if i > 0, (i - 1) < dividers.count {
        dividers[i - 1].frame = CGRect(x: 0, y: y, width: width, height: divH)
        y += divH
      }
      if i < buttons.count {
        buttons[i].frame = CGRect(x: 0, y: y, width: width, height: rowH)
        y += rowH
      }
    }
    content.frame = CGRect(x: 0, y: 0, width: width, height: y)
    scroll.contentSize = CGSize(width: width, height: y)
  }

  private func renderHandwritingLeftRail() {
    guard didBuildHandwriting else { return }
    populateStaticRail(
      items: Self.idlePuncts,
      fontSize: 16,
      scroll: hwLeftScroll,
      content: hwLeftContent,
      buttons: &hwRailButtons,
      dividers: &hwRailDividers
    )
  }

  private func renderNumericLeftRail() {
    guard didBuildNumeric else { return }
    populateStaticRail(
      items: Self.numericRailSymbols,
      fontSize: 17,
      scroll: numericRailScroll,
      content: numericRailContent,
      buttons: &numericRailButtons,
      dividers: &numericRailDividers
    )
  }

  // MARK: - Categorized Emoji Panel

  private func buildEmojiDeck() {
    emojiGridScroll.showsVerticalScrollIndicator = false
    emojiGridScroll.alwaysBounceVertical = true
    emojiGridScroll.delegate = self
    emojiGridScroll.translatesAutoresizingMaskIntoConstraints = false
    emojiRootView.addSubview(emojiGridScroll)

    emojiGridContent.backgroundColor = kHitSurfaceTint
    emojiGridScroll.addSubview(emojiGridContent)

    emojiBottomDivider.translatesAutoresizingMaskIntoConstraints = false
    emojiRootView.addSubview(emojiBottomDivider)

    let bottomBar = UIView()
    bottomBar.translatesAutoresizingMaskIntoConstraints = false
    emojiRootView.addSubview(bottomBar)

    emojiReturnButton.setTitle("返回", for: .normal)
    emojiReturnButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
    emojiReturnButton.translatesAutoresizingMaskIntoConstraints = false
    emojiReturnButton.addAction(UIAction { [weak self] _ in
      self?.openDeckOverlay(.none)
    }, for: .touchUpInside)
    bottomBar.addSubview(emojiReturnButton)

    emojiTabScroll.showsHorizontalScrollIndicator = false
    emojiTabScroll.translatesAutoresizingMaskIntoConstraints = false
    bottomBar.addSubview(emojiTabScroll)

    emojiTabContent.backgroundColor = kHitSurfaceTint
    emojiTabScroll.addSubview(emojiTabContent)

    let bsCfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    emojiBackspaceButton.setImage(UIImage(systemName: "delete.left", withConfiguration: bsCfg), for: .normal)
    emojiBackspaceButton.translatesAutoresizingMaskIntoConstraints = false
    emojiBackspaceButton.addAction(UIAction { [weak self] _ in
      self?.handleMobileKey(1)
    }, for: .touchUpInside)
    attachBackspaceRepeat(to: emojiBackspaceButton)
    bottomBar.addSubview(emojiBackspaceButton)

    NSLayoutConstraint.activate([
      emojiGridScroll.topAnchor.constraint(equalTo: emojiRootView.topAnchor, constant: 2),
      emojiGridScroll.leadingAnchor.constraint(equalTo: emojiRootView.leadingAnchor),
      emojiGridScroll.trailingAnchor.constraint(equalTo: emojiRootView.trailingAnchor),
      emojiGridScroll.bottomAnchor.constraint(equalTo: emojiBottomDivider.topAnchor, constant: -2),

      emojiBottomDivider.leadingAnchor.constraint(equalTo: emojiRootView.leadingAnchor),
      emojiBottomDivider.trailingAnchor.constraint(equalTo: emojiRootView.trailingAnchor),
      emojiBottomDivider.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
      emojiBottomDivider.heightAnchor.constraint(equalToConstant: 0.5),

      bottomBar.leadingAnchor.constraint(equalTo: emojiRootView.leadingAnchor),
      bottomBar.trailingAnchor.constraint(equalTo: emojiRootView.trailingAnchor),
      bottomBar.bottomAnchor.constraint(equalTo: emojiRootView.bottomAnchor),
      bottomBar.heightAnchor.constraint(equalToConstant: 40),

      emojiReturnButton.topAnchor.constraint(equalTo: bottomBar.topAnchor),
      emojiReturnButton.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
      emojiReturnButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
      emojiReturnButton.widthAnchor.constraint(equalToConstant: 56),

      emojiTabScroll.topAnchor.constraint(equalTo: bottomBar.topAnchor),
      emojiTabScroll.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
      emojiTabScroll.leadingAnchor.constraint(equalTo: emojiReturnButton.trailingAnchor, constant: 4),
      emojiTabScroll.trailingAnchor.constraint(equalTo: emojiBackspaceButton.leadingAnchor, constant: -4),

      emojiBackspaceButton.topAnchor.constraint(equalTo: bottomBar.topAnchor),
      emojiBackspaceButton.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
      emojiBackspaceButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
      emojiBackspaceButton.widthAnchor.constraint(equalToConstant: 56),
    ])

    emojiTabButtons.removeAll()
    var tabX: CGFloat = 0
    for (idx, cat) in EmojiCatalog.categories.enumerated() {
      let btn = UIButton(type: .system)
      btn.setTitle(cat.icon, for: .normal)
      btn.titleLabel?.font = .systemFont(ofSize: 18)
      btn.layer.cornerRadius = 6
      btn.frame = CGRect(x: tabX, y: 4, width: 36, height: 32)
      tabX += 40
      btn.addAction(UIAction { [weak self] _ in
        self?.selectEmojiCategory(idx)
      }, for: .touchUpInside)
      emojiTabContent.addSubview(btn)
      emojiTabButtons.append(btn)
    }
    let tabTotalW = max(0, tabX - 4)
    emojiTabContent.frame = CGRect(x: 0, y: 0, width: tabTotalW, height: 40)
    emojiTabScroll.contentSize = CGSize(width: tabTotalW, height: 40)

    // Pre-allocate pooled emoji grid buttons (0 UIStackViews)
    emojiGridPool.reserveCapacity(49)
    for _ in 0..<42 {
      let btn = createPooledEmojiButton()
      btn.isHidden = true
      emojiGridPool.append(btn)
      emojiGridContent.addSubview(btn)
    }

    renderEmojiGrid()
  }

  private func createPooledEmojiButton() -> ScrollSafeButton {
    let btn = ScrollSafeButton(onTapPayload: { [weak self] emoji in
      self?.handleEmojiTap(emoji)
    })
    btn.titleLabel?.font = .systemFont(ofSize: 26)
    btn.backgroundColor = kHitSurfaceTint
    return btn
  }

  private func selectEmojiCategory(_ index: Int) {
    guard index >= 0 && index < EmojiCatalog.categories.count else { return }
    selectedEmojiCategoryIndex = index
    if enableHaptics { selectionHaptic.selectionChanged() }
    updateEmojiTabAppearance()
    renderEmojiGrid()
  }

  private func emojisForSelectedCategory() -> [String] {
    if selectedEmojiCategoryIndex == 0 {
      var seen = Set<String>()
      var out: [String] = []
      for e in recentEmojis where seen.insert(e).inserted { out.append(e) }
      for e in EmojiCatalog.frequentDefault where seen.insert(e).inserted { out.append(e) }
      return out
    }
    return EmojiCatalog.categories[selectedEmojiCategoryIndex].emojis
  }

  private func renderEmojiGrid() {
    guard didBuildEmoji else { return }
    emojiItems = emojisForSelectedCategory()
    emojiGridScroll.setContentOffset(.zero, animated: false)
    updateEmojiVisibleCells()
  }

  private func updateEmojiVisibleCells() {
    guard didBuildEmoji else { return }
    let items = emojiItems
    let cols = 7
    let rowH: CGFloat = 40
    let spacing: CGFloat = 2
    let stepY = rowH + spacing
    let rows = (items.count + cols - 1) / cols
    let gridW = emojiGridScroll.bounds.width > 0 ? emojiGridScroll.bounds.width : 360
    lastEmojiGridWidth = gridW
    let contentH = rows > 0 ? CGFloat(rows) * rowH + CGFloat(rows - 1) * spacing : 0
    emojiGridContent.frame = CGRect(x: 0, y: 0, width: gridW, height: contentH)
    emojiGridScroll.contentSize = CGSize(width: gridW, height: contentH)

    guard !items.isEmpty else {
      for btn in emojiGridPool { btn.isHidden = true }
      return
    }

    let viewportH = emojiGridScroll.bounds.height > 0 ? emojiGridScroll.bounds.height : 175
    let offsetY = emojiGridScroll.contentOffset.y
    let firstRow = max(0, Int(floor(offsetY / stepY)) - 1)
    let lastRow = min(rows - 1, Int(ceil((offsetY + viewportH) / stepY)) + 1)
    guard firstRow <= lastRow else {
      for btn in emojiGridPool { btn.isHidden = true }
      return
    }

    let startIdx = firstRow * cols
    let endIdx = min(items.count - 1, lastRow * cols + (cols - 1))
    let needed = endIdx - startIdx + 1
    while emojiGridPool.count < needed {
      let btn = createPooledEmojiButton()
      emojiGridPool.append(btn)
      emojiGridContent.addSubview(btn)
    }

    let cellW = (gridW - CGFloat(cols - 1) * spacing) / CGFloat(cols)
    for slot in 0..<needed {
      let idx = startIdx + slot
      let r = idx / cols
      let c = idx % cols
      let emoji = items[idx]
      let btn = emojiGridPool[slot]
      if btn.payload != emoji {
        btn.payload = emoji
        btn.setTitle(emoji, for: .normal)
      }
      btn.frame = CGRect(
        x: CGFloat(c) * (cellW + spacing),
        y: CGFloat(r) * stepY,
        width: cellW,
        height: rowH
      )
      btn.isHidden = false
    }
    for slot in needed..<emojiGridPool.count {
      emojiGridPool[slot].isHidden = true
    }
  }

  private func updateEmojiTabAppearance() {
    guard didBuildEmoji else { return }
    for (idx, btn) in emojiTabButtons.enumerated() {
      let active = idx == selectedEmojiCategoryIndex
      btn.backgroundColor = active ? palette.actionKeyHighlighted : .clear
    }
  }

  private func handleEmojiTap(_ emoji: String) {
    triggerKeyHaptic()
    handleDirectSymbol(emoji)
    recentEmojis.removeAll { $0 == emoji }
    recentEmojis.insert(emoji, at: 0)
    if recentEmojis.count > 21 {
      recentEmojis = Array(recentEmojis.prefix(21))
    }
    UserDefaults.standard.set(recentEmojis, forKey: Self.recentEmojisPrefKey)
  }

  private func loadRecentEmojis() {
    if let saved = UserDefaults.standard.stringArray(forKey: Self.recentEmojisPrefKey) {
      recentEmojis = Array(saved.prefix(21))
    }
  }

  // MARK: - Virtualized Expanded Candidate Grid

  private func buildExpandedDeck() {
    expandedRootView.backgroundColor = kHitSurfaceTint

    expandedFilterBar.backgroundColor = kHitSurfaceTint
    expandedFilterBar.translatesAutoresizingMaskIntoConstraints = false
    let filterH = expandedFilterBar.heightAnchor.constraint(equalToConstant: 36)
    filterH.isActive = true
    expandedFilterHeightConstraint = filterH
    expandedRootView.addSubview(expandedFilterBar)

    expandedFilterBar.addSubview(expandedAllFilterButton)
    expandedFilterBar.addSubview(expandedSingleFilterButton)

    expandedScroll.showsVerticalScrollIndicator = true
    expandedScroll.alwaysBounceVertical = true
    expandedScroll.backgroundColor = kHitSurfaceTint
    expandedScroll.delegate = self
    expandedScroll.translatesAutoresizingMaskIntoConstraints = false
    expandedRootView.addSubview(expandedScroll)

    expandedContentView.backgroundColor = kHitSurfaceTint
    expandedScroll.addSubview(expandedContentView)

    NSLayoutConstraint.activate([
      expandedFilterBar.topAnchor.constraint(equalTo: expandedRootView.topAnchor),
      expandedFilterBar.leadingAnchor.constraint(equalTo: expandedRootView.leadingAnchor),
      expandedFilterBar.trailingAnchor.constraint(equalTo: expandedRootView.trailingAnchor),

      expandedScroll.topAnchor.constraint(equalTo: expandedFilterBar.bottomAnchor),
      expandedScroll.leadingAnchor.constraint(equalTo: expandedRootView.leadingAnchor),
      expandedScroll.trailingAnchor.constraint(equalTo: expandedRootView.trailingAnchor),
      expandedScroll.bottomAnchor.constraint(equalTo: expandedRootView.bottomAnchor),
    ])

    // Pre-allocate ~35 pooled cell buttons
    expandedPool.reserveCapacity(35)
    for _ in 0..<35 {
      let btn = createPooledExpandedButton()
      btn.isHidden = true
      expandedPool.append(btn)
      expandedContentView.addSubview(btn)
    }
  }

  private func createPooledExpandedButton() -> ThemedKeyButton {
    var btnRef: ThemedKeyButton?
    let btn = ThemedKeyButton(
      title: "",
      fontSize: 16,
      fontWeight: .regular,
      style: .primary,
      translatesAutoresizing: true
    ) { [weak self] in
      guard let self, let sess = self.sessionPtr, let b = btnRef else { return }
      let globalIdx = b.candidateGlobalIndex
      self.triggerKeyHaptic()
      if self.isHandwritingCandidatesActive || self.isAssociativeCandidatesActive {
        self.deckOverlay = .none
        self.expandedSingleCharOnly = false
        self.commitHandwritingCandidate(at: UInt32(globalIdx))
        return
      }
      var res = ZhuoKeyResult()
      if zhuo_session_select_candidate_at(sess, UInt32(globalIdx), &res) {
        self.deckOverlay = .none
        self.expandedSingleCharOnly = false
        self.applyResult(res)
      }
    }
    btnRef = btn
    btn.maxTapDrift = 10
    btn.apply(palette: palette)
    let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleCandidateLongPress(_:)))
    lp.minimumPressDuration = 0.45
    btn.addGestureRecognizer(lp)
    return btn
  }

  private func layoutExpandedFilterButtons() {
    guard didBuildExpanded, !expandedFilterBar.isHidden else { return }
    let w = expandedFilterBar.bounds.width > 0 ? expandedFilterBar.bounds.width : (expandedRootView.bounds.width > 0 ? expandedRootView.bounds.width : 360)
    let pad: CGFloat = 2
    let gap: CGFloat = 6
    let btnW = max(60, (w - pad * 2 - gap) * 0.5)
    expandedAllFilterButton.frame = CGRect(x: pad, y: 2, width: btnW, height: 32)
    expandedSingleFilterButton.frame = CGRect(x: pad + btnW + gap, y: 2, width: btnW, height: 32)
  }

  private func applyExpandedFilterSelection() {
    expandedDisplayItems = (expandedSingleCharOnly && !expandedSingleItems.isEmpty) ? expandedSingleItems : expandedAllItems
    expandedCols = (expandedSingleCharOnly || expandedAllItems.allSatisfy { $0.text.count == 1 }) ? 5 : 4
    expandedScroll.setContentOffset(.zero, animated: false)
    updateExpandedFilterButtonsAppearance()
    updateExpandedVisibleCells(forceReconfigure: true)
  }

  private func updateExpandedFilterButtonsAppearance() {
    let allActive = !expandedSingleCharOnly
    expandedAllFilterButton.keyStyle = allActive ? .accent : .action
    expandedAllFilterButton.apply(palette: palette)
    expandedAllFilterButton.titleLabel?.font = .systemFont(ofSize: 13, weight: allActive ? .semibold : .regular)

    expandedSingleFilterButton.keyStyle = allActive ? .action : .accent
    expandedSingleFilterButton.apply(palette: palette)
    expandedSingleFilterButton.titleLabel?.font = .systemFont(ofSize: 13, weight: allActive ? .regular : .semibold)
  }

  // MARK: - Theme

  private func isDarkAppearance() -> Bool {
    switch textDocumentProxy.keyboardAppearance {
    case .dark:
      return true
    case .light:
      return false
    default:
      return traitCollection.userInterfaceStyle == .dark
    }
  }

  private func resolvedPalette() -> KeyboardPalette {
    isDarkAppearance() ? .dark : .light
  }

  private func applyTheme(force: Bool = false) {
    let dark = isDarkAppearance()
    if !force && lastAppliedDark == dark {
      return
    }
    lastAppliedDark = dark
    palette = dark ? .dark : .light
    // Use an imperceptible non-zero alpha tint (`kHitSurfaceTint`) instead of `.clear` so the
    // iOS 26 rounded glass backdrop flows through seamlessly while ensuring every interactive
    // pixel in the out-of-process keyboard extension receives touches (not just opaque glyphs).
    view.backgroundColor = kHitSurfaceTint
    headerContainer.backgroundColor = kHitSurfaceTint
    idleToolbarContainer.backgroundColor = kHitSurfaceTint
    idleDismissButton.tintColor = palette.textSecondary
    preeditContainer.backgroundColor = kHitSurfaceTint
    topBarContainer.backgroundColor = kHitSurfaceTint
    rightBarButton.backgroundColor = kHitSurfaceTint
    preeditLabel.textColor = palette.textPrimary
    preeditSeparator.backgroundColor = palette.separator
    headerBottomSeparator.backgroundColor = palette.separator
    rightBarButton.tintColor = palette.textSecondary
    keyPopupView.backgroundColor = palette.keyHighlighted
    keyPopupView.layer.shadowColor = palette.shadowColor.cgColor
    keyPopupLabel.textColor = palette.textPrimary

    for key in themedKeys {
      key.apply(palette: palette)
    }

    if didBuildT9 {
      t9RailContainer.backgroundColor = palette.railBackground
      renderT9LeftRail()
    }
    if didBuildHandwriting {
      applyHandwritingThemeProperties()
      renderHandwritingLeftRail()
    }
    if didBuildNumeric {
      numericRailContainer.backgroundColor = palette.railBackground
      renderNumericLeftRail()
    }
    if didBuildSymbols {
      applySymbolsThemeProperties()
    }
    if didBuildEmoji {
      applyEmojiThemeProperties()
    }
    if didBuildExpanded {
      updateExpandedFilterButtonsAppearance()
      updateExpandedVisibleCells(forceReconfigure: true)
    }

    updateShiftButtonAppearance()
    updateRightBarButtonIcon()
    candidateStrip.setTheme(palette: palette, isDark: dark)
    idleLayoutDirty = true
    refreshHeaderIdle()
  }

  private func applyHandwritingThemeProperties() {
    hwRailContainer.backgroundColor = palette.railBackground
    hwCanvasContainer.backgroundColor = palette.keyBackground
    hwCanvasContainer.layer.shadowColor = palette.shadowColor.cgColor
    hwCanvasView.baseStrokeWidth = handwritingStrokeWidth
    hwCanvasView.inkColor = resolvedHandwritingInkColor()
    hwCanvasView.guideColor = palette.textSecondary.withAlphaComponent(0.20)
    hwCanvasView.placeholderColor = palette.textSecondary
    hwCanvasView.placeholderText = hasHandwritingModel ? "手写区 · 支持连笔/叠写" : "未加载手写字库"
  }

  private func applySymbolsThemeProperties() {
    symbolGridScroll.backgroundColor = kHitSurfaceTint
    symbolCategoryScroll.backgroundColor = palette.railBackground
    symbolVerticalDivider.backgroundColor = palette.separator
    symbolBottomDivider.backgroundColor = palette.separator
    symbolReturnButton.setTitleColor(palette.textPrimary, for: .normal)
    symbolBackspaceButton.tintColor = palette.textPrimary
    updateSymbolCategoryAppearance()
    updateSymbolLockAppearance()
    updateSymbolVisibleCells()
  }

  private func applyEmojiThemeProperties() {
    emojiGridScroll.backgroundColor = kHitSurfaceTint
    emojiTabScroll.backgroundColor = kHitSurfaceTint
    emojiBottomDivider.backgroundColor = palette.separator
    emojiReturnButton.setTitleColor(palette.textPrimary, for: .normal)
    emojiBackspaceButton.tintColor = palette.textPrimary
    updateEmojiTabAppearance()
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
      onTap: { [weak self] in
        self?.triggerKeyHaptic()
        action()
      }
    )
    btn.apply(palette: palette)
    themedKeys.append(btn)
    return btn
  }

  // MARK: - Deck & Header State

  private func openDeckOverlay(_ overlay: DeckOverlay) {
    deckOverlay = overlay
    hideKeyPopup()
    if overlay == .symbols {
      ensureSymbolsDeckBuilt()
      updateSymbolCategoryAppearance()
      renderSymbolGrid()
    } else if overlay == .numeric {
      ensureNumericDeckBuilt()
    } else if overlay == .emoji {
      ensureEmojiDeckBuilt()
      updateEmojiTabAppearance()
      renderEmojiGrid()
    } else if overlay == .expanded {
      ensureExpandedDeckBuilt()
      expandedSingleCharOnly = false
      renderExpandedCandidates()
    } else {
      expandedSingleCharOnly = false
    }
    syncDeckVisibility()
    updateRightBarButtonIcon()
    if !isComposing && !isHandwritingCandidatesActive && !isAssociativeCandidatesActive {
      refreshHeaderIdle()
    }
  }

  private func syncDeckVisibility() {
    if didBuildQwerty {
      qwertyStack.isHidden = deckOverlay != .none || primaryLayout != .qwerty
    }
    if didBuildT9 {
      t9RootView.isHidden = deckOverlay != .none || primaryLayout != .t9
    }
    if didBuildHandwriting {
      handwritingRootView.isHidden = deckOverlay != .none || primaryLayout != .handwriting
    }
    if didBuildSymbols {
      symbolsRootView.isHidden = deckOverlay != .symbols
    }
    if didBuildNumeric {
      numericRootView.isHidden = deckOverlay != .numeric
    }
    if didBuildEmoji {
      emojiRootView.isHidden = deckOverlay != .emoji
    }
    if didBuildExpanded {
      expandedRootView.isHidden = deckOverlay != .expanded
    }
  }

  private func resolvedReturnKeyTitle() -> String {
    switch textDocumentProxy.returnKeyType {
    case .send:
      return "发送"
    case .search, .google, .yahoo:
      return "搜索"
    case .go:
      return "前往"
    case .done:
      return "完成"
    case .next:
      return "下一项"
    case .join:
      return "加入"
    case .route:
      return "路线"
    case .continue:
      return "继续"
    default:
      return "换行"
    }
  }

  private func setButtonTitleIfNeeded(_ button: UIButton?, _ title: String) {
    guard let button else { return }
    if button.title(for: .normal) != title {
      button.setTitle(title, for: .normal)
    }
  }

  private func syncDynamicKeyLabels() {
    let retTitle = resolvedReturnKeyTitle()
    let hasHwPending = isHandwritingCandidatesActive
    let hasHwStrokes = hwCanvasView.hasVisibleStrokes
    if didBuildT9 {
      setButtonTitleIfNeeded(t9ConfirmButton, isComposing ? "确定" : retTitle)
      setButtonTitleIfNeeded(t9ClearOrPunctButton, isComposing ? "重输" : "。")
      setButtonTitleIfNeeded(t9SpaceButton, isComposing ? "选词" : "空格")
      setButtonTitleIfNeeded(t9LangButton, isChineseMode ? "中/英" : "英/中")
    }
    if didBuildQwerty {
      setButtonTitleIfNeeded(qwertyConfirmButton, isComposing ? "确定" : retTitle)
      setButtonTitleIfNeeded(qwertyLangButton, isChineseMode ? "中/英" : "英/中")
    }
    if didBuildNumeric {
      setButtonTitleIfNeeded(numericConfirmButton, retTitle)
    }
    if didBuildHandwriting {
      setButtonTitleIfNeeded(hwConfirmButton, hasHwPending ? "确定" : retTitle)
      setButtonTitleIfNeeded(hwSpaceButton, hasHwPending ? "确认" : "空格")
      setButtonTitleIfNeeded(hwClearOrPunctButton, (hasHwStrokes || hasHwPending) ? "重写" : "。")
    }
    updateRightBarButtonIcon()
  }

  private func updateRightBarButtonIcon() {
    let iconName: String
    if isComposing || isHandwritingCandidatesActive || isAssociativeCandidatesActive {
      iconName = (deckOverlay == .expanded) ? "chevron.up" : "chevron.down"
    } else {
      iconName = "keyboard.chevron.compact.down"
    }
    if lastRightBarIconName != iconName {
      lastRightBarIconName = iconName
      let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
      rightBarButton.setImage(UIImage(systemName: iconName, withConfiguration: cfg), for: .normal)
    }
    rightBarButton.tintColor = palette.textSecondary
  }

  private func handleRightBarButtonTap() {
    if isComposing || isHandwritingCandidatesActive || isAssociativeCandidatesActive {
      openDeckOverlay(deckOverlay == .expanded ? .none : .expanded)
    } else {
      dismissKeyboard()
    }
  }

  private func refreshHeaderIdle() {
    idleToolbarContainer.isHidden = false
    preeditContainer.isHidden = true
    topBarContainer.isHidden = true

    idlePillT9.isHidden = (primaryLayout == .t9)
    idlePillQwerty.isHidden = (primaryLayout == .qwerty)
    idlePillHandwriting.isHidden = (primaryLayout == .handwriting)

    let langTitle = isChineseMode ? "中" : "英"
    if idlePillLang.title(for: .normal) != langTitle {
      idlePillLang.setTitle(langTitle, for: .normal)
    }
    let charsetTitle = isTraditional ? "繁" : "简"
    if idlePillCharset.title(for: .normal) != charsetTitle {
      idlePillCharset.setTitle(charsetTitle, for: .normal)
    }

    styleIdlePill(idlePillT9, highlighted: false)
    styleIdlePill(idlePillQwerty, highlighted: false)
    styleIdlePill(idlePillHandwriting, highlighted: false)
    styleIdlePill(idlePillLang, highlighted: isChineseMode)
    styleIdlePill(idlePillCharset, highlighted: isTraditional)
    styleIdlePill(idlePillSymbols, highlighted: deckOverlay == .symbols)
    styleIdlePill(idlePillEmoji, highlighted: deckOverlay == .emoji)

    idleLayoutDirty = true
    layoutIdleToolbarIfNeeded()
  }

  private func styleIdlePill(_ btn: UIButton, highlighted: Bool) {
    let fg = highlighted ? palette.candidateHighlight : palette.textPrimary
    btn.tintColor = fg
    btn.setTitleColor(fg, for: .normal)
    btn.backgroundColor = palette.actionKeyBackground
    if let lbl = btn.titleLabel {
      let targetWeight: UIFont.Weight = highlighted ? .semibold : .medium
      lbl.font = .systemFont(ofSize: 13, weight: targetWeight)
    }
  }

  private func layoutIdleToolbarIfNeeded() {
    let scrollW = idleToolbarScroll.bounds.width
    let scrollH = idleToolbarScroll.bounds.height
    guard scrollW > 0, scrollH > 0 else { return }
    guard idleLayoutDirty || abs(idleToolbarContent.bounds.height - scrollH) > 0.5 else { return }
    idleLayoutDirty = false

    let pills = [
      idlePillT9,
      idlePillQwerty,
      idlePillHandwriting,
      idlePillLang,
      idlePillCharset,
      idlePillSymbols,
      idlePillEmoji,
    ]
    let pillH: CGFloat = min(32, max(26, scrollH - 10))
    let y = floor((scrollH - pillH) * 0.5)
    var x: CGFloat = 14
    for btn in pills where !btn.isHidden {
      let w: CGFloat
      if btn === idlePillEmoji {
        w = 36
      } else {
        let title = btn.title(for: .normal) ?? ""
        let textW = (title as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 13, weight: .semibold)]).width
        w = max(32, ceil(textW) + 20)
      }
      btn.frame = CGRect(x: x, y: y, width: w, height: pillH)
      x += w + 8
    }
    let totalW = max(scrollW, x)
    idleToolbarContent.frame = CGRect(x: 0, y: 0, width: totalW, height: scrollH)
    idleToolbarScroll.contentSize = CGSize(width: totalW, height: scrollH)
  }

  private func renderCandidates(_ res: ZhuoKeyResult) {
    idleToolbarContainer.isHidden = true
    topBarContainer.isHidden = false
    let dark = lastAppliedDark ?? isDarkAppearance()
    candidateStrip.reload(session: sessionPtr, result: res, palette: palette, isDark: dark)
  }

  @objc private func handleCandidateLongPress(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began else { return }
    if let barBtn = gesture.view as? CandidateBarButton {
      suppressCandidate(at: barBtn.candidateIndex, barButton: barBtn, expandedButton: nil)
    } else if let keyBtn = gesture.view as? ThemedKeyButton {
      suppressCandidate(at: keyBtn.candidateGlobalIndex, barButton: nil, expandedButton: keyBtn)
    }
  }

  private func suppressCandidate(at idx: Int, barButton: CandidateBarButton?, expandedButton: ThemedKeyButton?) {
    guard let s = sessionPtr else { return }
    barButton?.didTriggerLongPress = true
    expandedButton?.didTriggerLongPress = true
    if enableHaptics { impactMedium.impactOccurred() }
    var next = ZhuoKeyResult()
    if zhuo_session_suppress_candidate_at(s, UInt32(idx), &next) {
      applyResult(next)
      if deckOverlay == .expanded {
        renderExpandedCandidates()
      }
    }
  }

  private func renderExpandedCandidates() {
    guard didBuildExpanded else { return }
    expandedScroll.setContentOffset(.zero, animated: false)
    guard let s = sessionPtr else { return }
    var count: UInt32 = 0
    guard let ptr = zhuo_session_peek_candidates(s, 0, 256, &count), count > 0 else {
      expandedAllItems.removeAll(keepingCapacity: true)
      expandedSingleItems.removeAll(keepingCapacity: true)
      expandedDisplayItems.removeAll(keepingCapacity: true)
      updateExpandedVisibleCells(forceReconfigure: true)
      return
    }

    expandedAllItems.removeAll(keepingCapacity: true)
    expandedSingleItems.removeAll(keepingCapacity: true)
    expandedAllItems.reserveCapacity(Int(count))
    for i in 0..<Int(count) {
      let title = ptr[i].text != nil ? String(cString: ptr[i].text) : ""
      let entry = (i, title)
      expandedAllItems.append(entry)
      if title.count == 1 {
        expandedSingleItems.append(entry)
      }
    }

    let showFilterRow = !expandedSingleItems.isEmpty && expandedSingleItems.count < expandedAllItems.count
    if !showFilterRow {
      expandedSingleCharOnly = false
    }
    expandedFilterBar.isHidden = !showFilterRow
    expandedFilterHeightConstraint?.constant = showFilterRow ? 36 : 0
    if showFilterRow {
      expandedAllFilterButton.setTitle("全部 (\(expandedAllItems.count))", for: .normal)
      expandedSingleFilterButton.setTitle("单字 (\(expandedSingleItems.count))", for: .normal)
      layoutExpandedFilterButtons()
    }
    applyExpandedFilterSelection()
  }

  private func updateExpandedVisibleCells(forceReconfigure: Bool = false) {
    guard didBuildExpanded else { return }
    let items = expandedDisplayItems
    let cols = expandedCols
    let rowH: CGFloat = 40
    let spacing: CGFloat = 6
    let stepY = rowH + spacing
    let totalRows = (items.count + cols - 1) / cols
    let viewW = expandedScroll.bounds.width > 0 ? expandedScroll.bounds.width : (expandedRootView.bounds.width > 0 ? expandedRootView.bounds.width : 360)
    lastExpandedWidth = viewW
    let contentH = totalRows > 0 ? 8 + CGFloat(totalRows) * rowH + CGFloat(totalRows - 1) * spacing : 0
    expandedContentView.frame = CGRect(x: 0, y: 0, width: viewW, height: contentH)
    expandedScroll.contentSize = CGSize(width: viewW, height: contentH)

    guard !items.isEmpty else {
      for btn in expandedPool { btn.isHidden = true }
      return
    }

    let viewportH = expandedScroll.bounds.height > 0 ? expandedScroll.bounds.height : 180
    let offsetY = expandedScroll.contentOffset.y
    let firstRow = max(0, Int(floor((offsetY - 4) / stepY)) - 1)
    let lastRow = min(totalRows - 1, Int(ceil((offsetY + viewportH) / stepY)) + 1)
    guard firstRow <= lastRow else {
      for btn in expandedPool { btn.isHidden = true }
      return
    }

    let startIdx = firstRow * cols
    let endIdx = min(items.count - 1, lastRow * cols + (cols - 1))
    let needed = endIdx - startIdx + 1
    while expandedPool.count < needed {
      let btn = createPooledExpandedButton()
      expandedPool.append(btn)
      expandedContentView.addSubview(btn)
    }

    let cellW = (viewW - 4 - CGFloat(cols - 1) * spacing) / CGFloat(cols)
    let fontSize: CGFloat = (cols == 5) ? 18 : 16
    let isDark = lastAppliedDark ?? isDarkAppearance()
    for slot in 0..<needed {
      let idx = startIdx + slot
      let r = idx / cols
      let c = idx % cols
      let item = items[idx]
      let btn = expandedPool[slot]
      btn.configureExpandedCell(
        globalIndex: item.globalIndex,
        title: item.text,
        fontSize: fontSize,
        palette: palette,
        isDark: isDark
      )
      if forceReconfigure {
        btn.apply(palette: palette)
      }
      btn.frame = CGRect(
        x: 2 + CGFloat(c) * (cellW + spacing),
        y: 4 + CGFloat(r) * stepY,
        width: cellW,
        height: rowH
      )
      btn.isHidden = false
    }
    for slot in needed..<expandedPool.count {
      expandedPool[slot].isHidden = true
    }
  }

  private func renderT9LeftRail() {
    guard didBuildT9, isT9Mode else { return }

    var items: [String] = []
    var showingSyllables = false
    if isComposing, let s = sessionPtr {
      var count: UInt32 = 0
      if let ptr = zhuo_session_peek_t9_syllables(s, &count), count > 0 {
        showingSyllables = true
        items.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
          if let cStr = ptr[i] {
            items.append(String(cString: cStr))
          }
        }
      }
    }

    if !showingSyllables {
      items = Self.idlePuncts
    }

    let listChanged = (items != lastT9RailLabels)
    lastT9RailLabels = items
    if listChanged {
      t9LeftScroll.setContentOffset(.zero, animated: false)
    }

    t9LeftScroll.alwaysBounceVertical = showingSyllables ? (items.count > 4) : true

    while t9RailButtons.count < items.count {
      let btn = ScrollSafeButton(onTapPayload: { [weak self] payload in
        guard let self else { return }
        self.triggerKeyHaptic()
        if self.isComposing, let sess = self.sessionPtr {
          self.activeT9Syllable = (self.activeT9Syllable == payload) ? nil : payload
          var res = ZhuoKeyResult()
          payload.withCString { cSyl in
            _ = zhuo_session_filter_t9_syllable(sess, cSyl, &res)
          }
          self.applyResult(res)
        } else {
          self.handleDirectSymbol(payload)
        }
      })
      btn.backgroundColor = kHitSurfaceTint
      t9RailButtons.append(btn)
      t9LeftContentView.addSubview(btn)
    }
    let neededDividers = max(0, items.count - 1)
    while t9RailDividers.count < neededDividers {
      let div = UIView()
      t9RailDividers.append(div)
      t9LeftContentView.addSubview(div)
    }

    let fontSize: CGFloat = showingSyllables ? 15 : 16
    for (idx, item) in items.enumerated() {
      let btn = t9RailButtons[idx]
      let selected = showingSyllables && (item == activeT9Syllable)
      btn.payload = item
      if btn.title(for: .normal) != item {
        btn.setTitle(item, for: .normal)
      }
      btn.titleLabel?.font = .systemFont(ofSize: fontSize, weight: selected ? .semibold : .regular)
      btn.setTitleColor(selected ? .white : palette.textPrimary, for: .normal)
      btn.backgroundColor = selected ? palette.accent : kHitSurfaceTint
      btn.isHidden = false
    }
    for idx in items.count..<t9RailButtons.count {
      t9RailButtons[idx].isHidden = true
    }

    for idx in 0..<neededDividers {
      t9RailDividers[idx].backgroundColor = palette.railDivider
      t9RailDividers[idx].isHidden = false
    }
    for idx in neededDividers..<t9RailDividers.count {
      t9RailDividers[idx].isHidden = true
    }

    layoutRailContent(
      scroll: t9LeftScroll,
      content: t9LeftContentView,
      buttons: t9RailButtons,
      dividers: t9RailDividers,
      activeCount: items.count
    )
  }

  // MARK: - Actions & Input Routing

  private func loadPersistedPreferences() {
    if let rawLayout = UserDefaults.standard.string(forKey: Self.layoutPrefKey),
       let parsed = PrimaryKeyboardLayout(rawValue: rawLayout) {
      preferredChineseLayout = parsed
      if isChineseMode && !forcedAsciiForField {
        primaryLayout = parsed
      }
      userToggledLayout = true
    } else if let saved = UserDefaults.standard.object(forKey: Self.legacyLayoutPrefKey) as? Bool {
      preferredChineseLayout = saved ? .t9 : .qwerty
      if isChineseMode && !forcedAsciiForField {
        primaryLayout = preferredChineseLayout
      }
      userToggledLayout = true
    }
    if let savedTrad = UserDefaults.standard.object(forKey: Self.charsetPrefKey) as? Bool {
      preferredTraditional = savedTrad
    }
  }

  private func applyPersistedCharsetIfNeeded() {
    guard let s = sessionPtr else { return }
    if isTraditional != preferredTraditional {
      var res = ZhuoKeyResult()
      if zhuo_session_toggle_charset(s, &res) {
        applyResult(res)
      }
    }
  }

  private func isLandscapeLayout(forWidth width: CGFloat? = nil, height: CGFloat? = nil) -> Bool {
    if traitCollection.userInterfaceIdiom == .pad {
      return false
    }
    let w = width ?? view.bounds.width
    let h = height ?? view.bounds.height
    if w > 0 && h > 0 {
      return w > h && w > 500
    }
    return traitCollection.verticalSizeClass == .compact
  }

  private func resolvedKeyboardHeight(forWidth width: CGFloat? = nil, height: CGFloat? = nil) -> CGFloat {
    if traitCollection.userInterfaceIdiom == .pad {
      return Self.ipadHeight
    }
    return isLandscapeLayout(forWidth: width, height: height) ? Self.landscapeHeight : Self.portraitHeight
  }

  private func resolvedHeaderHeight(forWidth width: CGFloat? = nil, height: CGFloat? = nil) -> CGFloat {
    isLandscapeLayout(forWidth: width, height: height) ? Self.landscapeHeaderHeight : Self.portraitHeaderHeight
  }

  private func updateKeyboardHeight(forWidth width: CGFloat? = nil, height: CGFloat? = nil) {
    let target = resolvedKeyboardHeight(forWidth: width, height: height)
    if heightConstraint?.constant != target {
      heightConstraint?.constant = target
    }
    let targetHeader = resolvedHeaderHeight(forWidth: width, height: height)
    if headerHeightConstraint?.constant != targetHeader {
      headerHeightConstraint?.constant = targetHeader
      idleLayoutDirty = true
    }
    let targetPreedit: CGFloat = isLandscapeLayout(forWidth: width, height: height) ? 18 : 20
    if preeditHeightConstraint?.constant != targetPreedit {
      preeditHeightConstraint?.constant = targetPreedit
    }
  }

  private func adaptToTextInputTraits(force: Bool) {
    let kbType = textDocumentProxy.keyboardType ?? .default
    let secure = textDocumentProxy.isSecureTextEntry ?? false
    if !force && kbType == lastObservedKeyboardType && secure == lastObservedSecure {
      return
    }
    lastObservedKeyboardType = kbType
    lastObservedSecure = secure

    switch kbType {
    case .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad, .numbersAndPunctuation:
      openDeckOverlay(.numeric)
      return
    case .emailAddress, .URL, .asciiCapable:
      enterForcedAsciiMode()
      return
    default:
      break
    }

    if secure {
      enterForcedAsciiMode()
      return
    }

    if forcedAsciiForField {
      forcedAsciiForField = false
      if let s = sessionPtr {
        if !isChineseMode {
          var res = ZhuoKeyResult()
          if zhuo_session_toggle_input_mode(s, &res) {
            isChineseMode = res.input_mode == 0
          }
        }
        primaryLayout = preferredChineseLayout
        zhuo_session_set_t9(s, isT9Mode)
      }
      ensurePrimaryDeckBuilt(primaryLayout)
      if isHandwritingMode {
        _ = SharedKeyboardEngine.shared.ensureHandwritingModelLoaded()
        if didBuildHandwriting { applyHandwritingThemeProperties() }
      }
      if deckOverlay == .numeric {
        deckOverlay = .none
      }
      syncDeckVisibility()
      refreshHeaderIdle()
      renderT9LeftRail()
      syncDynamicKeyLabels()
    } else if deckOverlay == .numeric && force {
      deckOverlay = .none
      syncDeckVisibility()
    }
  }

  private func enterForcedAsciiMode() {
    forcedAsciiForField = true
    deckOverlay = .none
    cancelHandwritingFadeTimer()
    hwCanvasView.clearStrokes()
    isHandwritingCandidatesActive = false
    isAssociativeCandidatesActive = false
    hasFadedPendingCommit = false
    if let s = sessionPtr {
      if isChineseMode {
        var res = ZhuoKeyResult()
        if zhuo_session_toggle_input_mode(s, &res) {
          isChineseMode = res.input_mode == 0
        }
      }
      primaryLayout = .qwerty
      zhuo_session_set_t9(s, false)
    }
    ensurePrimaryDeckBuilt(.qwerty)
    syncDeckVisibility()
    refreshHeaderIdle()
    syncDynamicKeyLabels()
  }

  private func applyAutoCapitalizationIfNeeded() {
    guard !isChineseMode, !isComposing, shiftState != .locked else { return }
    let autoCap = textDocumentProxy.autocapitalizationType ?? .none
    switch autoCap {
    case .allCharacters:
      setShiftState(.locked)
    case .sentences:
      let before = textDocumentProxy.documentContextBeforeInput ?? ""
      let trimmed = before.trimmingCharacters(in: .whitespaces)
      let shouldCap = trimmed.isEmpty
        || before.hasSuffix("\n")
        || before.hasSuffix(". ")
        || before.hasSuffix("! ")
        || before.hasSuffix("? ")
      setShiftState(shouldCap ? .once : .off)
    case .words:
      let before = textDocumentProxy.documentContextBeforeInput ?? ""
      let shouldCap = before.isEmpty || before.last?.isWhitespace == true
      setShiftState(shouldCap ? .once : .off)
    default:
      break
    }
  }

  private func setPrimaryLayout(_ next: PrimaryKeyboardLayout) {
    guard let s = sessionPtr else { return }
    userToggledLayout = true
    forcedAsciiForField = false
    cancelHandwritingFadeTimer()
    hwCanvasView.clearStrokes()
    isHandwritingCandidatesActive = false
    isAssociativeCandidatesActive = false
    hasFadedPendingCommit = false
    primaryLayout = next
    preferredChineseLayout = next
    UserDefaults.standard.set(next.rawValue, forKey: Self.layoutPrefKey)
    ensurePrimaryDeckBuilt(next)
    if next == .handwriting {
      _ = SharedKeyboardEngine.shared.ensureHandwritingModelLoaded()
      if didBuildHandwriting {
        applyHandwritingThemeProperties()
      }
    }
    if (next == .t9 || next == .handwriting) && !isChineseMode {
      var res = ZhuoKeyResult()
      if zhuo_session_toggle_input_mode(s, &res) {
        applyResult(res)
      }
    }
    deckOverlay = .none
    activeT9Syllable = nil
    zhuo_session_reset(s)
    zhuo_session_set_t9(s, isT9Mode)
    syncDeckVisibility()
    refreshHeaderIdle()
    renderT9LeftRail()
    syncDynamicKeyLabels()
  }

  private func toggleInputMode() {
    guard let s = sessionPtr else { return }
    forcedAsciiForField = false
    cancelHandwritingFadeTimer()
    hwCanvasView.clearStrokes()
    isHandwritingCandidatesActive = false
    isAssociativeCandidatesActive = false
    hasFadedPendingCommit = false
    var res = ZhuoKeyResult()
    if zhuo_session_toggle_input_mode(s, &res) {
      let nextChinese = res.input_mode == 0
      if !nextChinese && primaryLayout != .qwerty {
        preferredChineseLayout = primaryLayout
        primaryLayout = .qwerty
        zhuo_session_set_t9(s, false)
        ensurePrimaryDeckBuilt(.qwerty)
      } else if nextChinese && preferredChineseLayout != .qwerty {
        primaryLayout = preferredChineseLayout
        zhuo_session_set_t9(s, isT9Mode)
        ensurePrimaryDeckBuilt(primaryLayout)
        if primaryLayout == .handwriting {
          _ = SharedKeyboardEngine.shared.ensureHandwritingModelLoaded()
          if didBuildHandwriting { applyHandwritingThemeProperties() }
        }
      }
      if !nextChinese {
        applyAutoCapitalizationIfNeeded()
      } else {
        setShiftState(.off)
      }
      applyResult(res)
    }
  }

  private func toggleCharset() {
    guard let s = sessionPtr else { return }
    var res = ZhuoKeyResult()
    if zhuo_session_toggle_charset(s, &res) {
      preferredTraditional = (res.charset_mode == 1)
      UserDefaults.standard.set(preferredTraditional, forKey: Self.charsetPrefKey)
      applyResult(res)
    }
  }

  private func toggleShift() {
    let now = Date().timeIntervalSince1970
    switch shiftState {
    case .off:
      setShiftState(.once)
    case .once:
      if now - lastShiftTapTime < 0.35 {
        setShiftState(.locked)
      } else {
        setShiftState(.off)
      }
    case .locked:
      setShiftState(.off)
    }
    lastShiftTapTime = now
  }

  private func setShiftState(_ next: ShiftState) {
    shiftState = next
    updateShiftButtonAppearance()
    guard didBuildQwerty else { return }
    let upper = next != .off
    for b in letterButtons {
      let current = b.title(for: .normal) ?? ""
      let target = upper ? current.uppercased() : current.lowercased()
      if current != target {
        b.setTitle(target, for: .normal)
      }
    }
  }

  private func updateShiftButtonAppearance() {
    guard didBuildQwerty else { return }
    let icon: String
    switch shiftState {
    case .off:
      icon = "shift"
    case .once:
      icon = "shift.fill"
    case .locked:
      icon = "capslock.fill"
    }
    if lastShiftIconName != icon {
      lastShiftIconName = icon
      let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
      qwertyShiftButton?.setImage(UIImage(systemName: icon, withConfiguration: cfg), for: .normal)
    }
    qwertyShiftButton?.tintColor = (shiftState == .locked) ? palette.candidateHighlight : palette.textPrimary
  }

  private func handleLetter(_ ch: String) {
    let out = (shiftState != .off) ? ch.uppercased() : ch
    if shiftState == .once {
      setShiftState(.off)
    }
    handleCharacter(out)
  }

  private func handleSpaceTap() {
    if spacePanDidMove {
      spacePanDidMove = false
      return
    }
    handleMobileKey(6)
  }

  private func attachSpaceCursorPan(to button: UIButton) {
    let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSpacePan(_:)))
    pan.cancelsTouchesInView = false
    button.addGestureRecognizer(pan)
  }

  @objc private func handleSpacePan(_ gesture: UIPanGestureRecognizer) {
    guard !isComposing else { return }
    let x = gesture.translation(in: view).x
    switch gesture.state {
    case .began:
      spacePanAnchorX = x
      spacePanDidMove = false
    case .changed:
      let step: CGFloat = 14
      let delta = x - spacePanAnchorX
      if abs(delta) >= step {
        let chars = Int(delta / step)
        spacePanAnchorX += CGFloat(chars) * step
        spacePanDidMove = true
        if let btn = gesture.view as? UIButton {
          btn.isHighlighted = false
        }
        textDocumentProxy.adjustTextPosition(byCharacterOffset: chars)
        if enableHaptics { selectionHaptic.selectionChanged() }
      }
    case .ended, .cancelled, .failed:
      if spacePanDidMove {
        DispatchQueue.main.async { [weak self] in
          self?.spacePanDidMove = false
        }
      }
    default:
      break
    }
  }

  @objc private func handlePreeditTap(_ gesture: UITapGestureRecognizer) {
    guard isComposing, gesture.state == .ended else { return }
    let ptInPreedit = gesture.location(in: preeditContainer)
    let ptInScroll = CGPoint(
      x: preeditContainer.convert(ptInPreedit, to: candidateScroll).x,
      y: candidateScroll.bounds.midY
    )
    if let hit = candidateScroll.hitTest(ptInScroll, with: nil) as? CandidateBarButton {
      hit.sendActions(for: .touchUpInside)
    }
  }

  @objc private func handlePreeditPan(_ gesture: UIPanGestureRecognizer) {
    guard isComposing, let s = sessionPtr else { return }
    let x = gesture.translation(in: preeditContainer).x
    switch gesture.state {
    case .began:
      preeditPanAnchorX = x
    case .changed:
      let step: CGFloat = 16
      let delta = x - preeditPanAnchorX
      if abs(delta) >= step {
        let dir: Int32 = delta > 0 ? 1 : -1
        preeditPanAnchorX += CGFloat(dir) * step
        var res = ZhuoKeyResult()
        if zhuo_session_move_caret(s, dir, false, &res) {
          if enableHaptics { selectionHaptic.selectionChanged() }
          applyResult(res)
        }
      }
    default:
      break
    }
  }

  // MARK: - Key Popup & Haptics

  private func triggerKeyHaptic() {
    guard enableHaptics else { return }
    impactLight.impactOccurred(intensity: 0.65)
    impactLight.prepare()
  }

  private func attachKeyPopup(to button: ThemedKeyButton) {
    button.onPressDown = { [weak self] btn in
      self?.showKeyPopup(for: btn)
    }
    button.onPressEnd = { [weak self] in
      self?.hideKeyPopup()
    }
  }

  private func showKeyPopup(for button: ThemedKeyButton) {
    guard enableKeyPopup, let text = button.title(for: .normal), !text.isEmpty else { return }
    let rect = button.convert(button.bounds, to: view)
    let popupW = max(rect.width + 14, 46)
    let popupH: CGFloat = 50
    let x = min(max(4, rect.midX - popupW / 2), view.bounds.width - popupW - 4)
    let y = max(2, rect.minY - popupH - 4)
    keyPopupLabel.text = text
    keyPopupView.frame = CGRect(x: x, y: y, width: popupW, height: popupH)
    keyPopupView.updateShadowPathIfNeeded()
    keyPopupView.isHidden = false
    view.bringSubviewToFront(keyPopupView)
  }

  private func hideKeyPopup() {
    keyPopupView.isHidden = true
  }

  private func handleT9DigitTap(_ digit: String) {
    if digit == "1" {
      if isComposing {
        handleCharacter("1")
      } else {
        openDeckOverlay(.symbols)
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
      handleMobileKey(6)
    } else {
      textDocumentProxy.insertText("\n")
    }
  }

  private func resolvedHandwritingInkColor() -> UIColor {
    switch handwritingInkColorName {
    case "ink":
      return isDarkAppearance() ? .white : UIColor(red: 0.07, green: 0.09, blue: 0.15, alpha: 1)
    case "blue":
      return palette.accent
    case "crimson":
      return UIColor(red: 0.86, green: 0.15, blue: 0.15, alpha: 1)
    default:
      return palette.textPrimary
    }
  }

  private func cancelHandwritingFadeTimer() {
    handwritingFadeWorkItem?.cancel()
    handwritingFadeWorkItem = nil
  }

  private func handleHandwritingStrokeBegan() {
    cancelHandwritingFadeTimer()
    if hasFadedPendingCommit && isHandwritingCandidatesActive {
      if let s = sessionPtr {
        var res = ZhuoKeyResult()
        if zhuo_session_commit_handwriting_candidate(s, 0, &res),
           res.has_commit, let ptr = res.commit_text {
          textDocumentProxy.insertText(String(cString: ptr))
        }
      }
      hasFadedPendingCommit = false
      isHandwritingCandidatesActive = false
      isAssociativeCandidatesActive = false
    } else if isAssociativeCandidatesActive && !hwCanvasView.hasVisibleStrokes {
      isAssociativeCandidatesActive = false
    }
    hasFadedPendingCommit = false
  }

  private func handleHandwritingStrokesChanged(_ strokes: [[CGPoint]]) {
    guard let s = sessionPtr else { return }
    if strokes.isEmpty {
      isHandwritingCandidatesActive = false
      hasFadedPendingCommit = false
      if !isAssociativeCandidatesActive {
        refreshHeaderIdle()
      }
      syncDynamicKeyLabels()
      return
    }

    var flatXY: [Float] = []
    var lens: [UInt32] = []
    flatXY.reserveCapacity(strokes.reduce(0) { $0 + $1.count * 2 })
    lens.reserveCapacity(strokes.count)
    for st in strokes where !st.isEmpty {
      lens.append(UInt32(st.count))
      for pt in st {
        flatXY.append(Float(pt.x))
        flatXY.append(Float(pt.y))
      }
    }
    guard !lens.isEmpty else { return }
    var res = ZhuoKeyResult()
    let ok = flatXY.withUnsafeBufferPointer { xyPtr in
      lens.withUnsafeBufferPointer { lenPtr in
        zhuo_session_recognize_handwriting(s, xyPtr.baseAddress, lenPtr.baseAddress, UInt32(lens.count), &res)
      }
    }
    if ok {
      isHandwritingCandidatesActive = res.candidate_count > 0
      isAssociativeCandidatesActive = false
      applyResult(res)
      scheduleHandwritingOverlayFade()
    }
  }

  private func scheduleHandwritingOverlayFade() {
    cancelHandwritingFadeTimer()
    guard handwritingAutoCommitMs > 0 else { return }
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.hwCanvasView.hasVisibleStrokes else { return }
      self.hasFadedPendingCommit = self.isHandwritingCandidatesActive
      self.hwCanvasView.fadeOutForOverlay()
      self.syncDynamicKeyLabels()
    }
    handwritingFadeWorkItem = work
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(handwritingAutoCommitMs), execute: work)
  }

  private func commitHandwritingCandidate(at globalIndex: UInt32) {
    guard let s = sessionPtr else { return }
    cancelHandwritingFadeTimer()
    hwCanvasView.clearStrokes()
    hasFadedPendingCommit = false
    var res = ZhuoKeyResult()
    if zhuo_session_commit_handwriting_candidate(s, globalIndex, &res) {
      isHandwritingCandidatesActive = false
      isAssociativeCandidatesActive = res.candidate_count > 0
      applyResult(res)
    }
  }

  private func handleHandwritingBackspaceTap() {
    cancelHandwritingFadeTimer()
    if hwCanvasView.undoLastStroke() {
      if hwCanvasView.strokes.isEmpty {
        isHandwritingCandidatesActive = false
        hasFadedPendingCommit = false
        refreshHeaderIdle()
        syncDynamicKeyLabels()
      }
      return
    }
    if isHandwritingCandidatesActive && hasFadedPendingCommit {
      isHandwritingCandidatesActive = false
      hasFadedPendingCommit = false
      if let s = sessionPtr { zhuo_session_reset(s) }
      refreshHeaderIdle()
      syncDynamicKeyLabels()
      return
    }
    isAssociativeCandidatesActive = false
    textDocumentProxy.deleteBackward()
    refreshHeaderIdle()
    syncDynamicKeyLabels()
  }

  private func handleHandwritingClearOrPunctTap() {
    cancelHandwritingFadeTimer()
    if hwCanvasView.hasVisibleStrokes || isHandwritingCandidatesActive || isAssociativeCandidatesActive {
      hwCanvasView.clearStrokes()
      isHandwritingCandidatesActive = false
      isAssociativeCandidatesActive = false
      hasFadedPendingCommit = false
      if let s = sessionPtr { zhuo_session_reset(s) }
      if deckOverlay == .expanded {
        deckOverlay = .none
      }
      refreshHeaderIdle()
      syncDeckVisibility()
      syncDynamicKeyLabels()
    } else {
      handleDirectSymbol("。")
    }
  }

  private func handleHandwritingSpaceTap() {
    if spacePanDidMove {
      spacePanDidMove = false
      return
    }
    if isHandwritingCandidatesActive {
      commitHandwritingCandidate(at: 0)
    } else {
      isAssociativeCandidatesActive = false
      textDocumentProxy.insertText(" ")
      refreshHeaderIdle()
      syncDynamicKeyLabels()
    }
  }

  private func handleHandwritingConfirmTap() {
    if isHandwritingCandidatesActive {
      commitHandwritingCandidate(at: 0)
    } else {
      isAssociativeCandidatesActive = false
      textDocumentProxy.insertText("\n")
      refreshHeaderIdle()
      syncDynamicKeyLabels()
    }
  }

  private func handleDirectSymbol(_ sym: String) {
    if isHandwritingCandidatesActive {
      commitHandwritingCandidate(at: 0)
    } else if isAssociativeCandidatesActive {
      isAssociativeCandidatesActive = false
    }
    if isComposing, let s = sessionPtr {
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
      tz_offset_minutes: cachedTzOffsetMinutes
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
      tz_offset_minutes: cachedTzOffsetMinutes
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

  private func formatPreeditDisplay(_ text: String, caretUtf16: Int) -> String {
    let utf16Count = text.utf16.count
    guard caretUtf16 >= 0 && caretUtf16 < utf16Count else { return text }
    let idx = String.Index(utf16Offset: caretUtf16, in: text)
    return "\(text[..<idx])|\(text[idx...])"
  }

  private func applyResult(_ res: ZhuoKeyResult) {
    isChineseMode = res.input_mode == 0
    isTraditional = res.charset_mode == 1

    if res.has_commit, let ptr = res.commit_text {
      textDocumentProxy.insertText(String(cString: ptr))
    }

    let preedit = res.preedit_text != nil ? String(cString: res.preedit_text) : ""
    let hudBadge = res.hud_badge != nil ? String(cString: res.hud_badge) : ""
    let composingNow = !preedit.isEmpty
    isComposing = composingNow
    let showCandidates = composingNow || res.candidate_count > 0

    if !composingNow {
      preeditContainer.isHidden = true
      preeditLabel.text = nil
      activeT9Syllable = nil
    } else {
      let displayPreedit = formatPreeditDisplay(preedit, caretUtf16: Int(res.preedit_caret_utf16))
      preeditLabel.text = hudBadge.isEmpty ? displayPreedit : "\(displayPreedit)  ·  \(hudBadge)"
      preeditContainer.isHidden = false
    }

    if showCandidates {
      renderCandidates(res)
    } else {
      isHandwritingCandidatesActive = false
      isAssociativeCandidatesActive = false
      if deckOverlay == .expanded {
        deckOverlay = .none
      }
      refreshHeaderIdle()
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
    SharedKeyboardEngine.shared.ensureEngine(isT9Mode: isT9Mode)
    syncConfigAndPhrasesIfNeeded()
  }

  private func applyCachedSharedConfigToViewController() {
    let shared = SharedKeyboardEngine.shared
    enableHaptics = shared.enableHaptics
    enableKeyPopup = shared.enableKeyPopup
    handwritingStrokeWidth = shared.handwritingStrokeWidth
    handwritingAutoCommitMs = shared.handwritingAutoCommitMs
    handwritingInkColorName = shared.handwritingInkColorName
    if didBuildHandwriting {
      hwCanvasView.baseStrokeWidth = handwritingStrokeWidth
      hwCanvasView.inkColor = resolvedHandwritingInkColor()
    }
    if !userToggledLayout, let parsed = shared.defaultLayout {
      applyDefaultLayoutFromConfig(parsed)
    }
  }

  private func applyDefaultLayoutFromConfig(_ parsed: PrimaryKeyboardLayout) {
    guard primaryLayout != parsed else { return }
    primaryLayout = parsed
    preferredChineseLayout = parsed
    UserDefaults.standard.set(parsed.rawValue, forKey: Self.layoutPrefKey)
    if let s = sessionPtr {
      zhuo_session_set_t9(s, isT9Mode)
    }
    ensurePrimaryDeckBuilt(parsed)
    if parsed == .handwriting {
      _ = SharedKeyboardEngine.shared.ensureHandwritingModelLoaded()
      if didBuildHandwriting { applyHandwritingThemeProperties() }
    }
    syncDeckVisibility()
    refreshHeaderIdle()
    renderT9LeftRail()
    syncDynamicKeyLabels()
  }

  private func syncConfigAndPhrasesIfNeeded() {
    let shared = SharedKeyboardEngine.shared
    guard let eng = shared.enginePtr else { return }
    guard shared.configDirty else {
      applyCachedSharedConfigToViewController()
      return
    }
    shared.configDirty = false

    let userDir = ZhuoSharedPaths.sharedUserDir()
    let cfgURL = userDir.appendingPathComponent("config.json")
    if let raw = try? String(contentsOf: cfgURL, encoding: .utf8), raw != shared.lastConfigRaw {
      shared.lastConfigRaw = raw
      raw.withCString { cJson in
        _ = zhuo_engine_set_config_json(eng, cJson)
      }
      if let data = raw.data(using: .utf8),
         let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        if let haptics = obj["enable_haptics"] as? Bool {
          shared.enableHaptics = haptics
        }
        if let popup = obj["enable_key_popup"] as? Bool {
          shared.enableKeyPopup = popup
        }
        if let sw = obj["handwriting_stroke_width"] as? Double {
          shared.handwritingStrokeWidth = CGFloat(min(max(sw, 3.0), 9.0))
        }
        if let autoMs = obj["handwriting_auto_commit_ms"] as? Int {
          shared.handwritingAutoCommitMs = max(0, min(autoMs, 2000))
        }
        if let ink = obj["handwriting_ink_color"] as? String {
          shared.handwritingInkColorName = ink
        }
        if let layoutStr = obj["default_layout"] as? String,
           let parsed = PrimaryKeyboardLayout(rawValue: layoutStr) {
          shared.defaultLayout = parsed
        }
      }
    }
    applyCachedSharedConfigToViewController()

    let cpURL = userDir.appendingPathComponent("custom_phrases.tsv")
    if let tsv = try? String(contentsOf: cpURL, encoding: .utf8), tsv != shared.lastCustomPhrasesRaw {
      shared.lastCustomPhrasesRaw = tsv
      tsv.withCString { cTsv in
        _ = zhuo_engine_reload_custom_phrases(eng, cTsv)
      }
    }
  }

  fileprivate func handleDarwinConfigNotification() {
    let shared = SharedKeyboardEngine.shared
    shared.configDirty = true
    userToggledLayout = false
    shared.lastConfigRaw = nil
    shared.lastCustomPhrasesRaw = nil
    if shared.hotUpgradeSystemDictIfAvailable(isT9Mode: isT9Mode) && isHandwritingMode {
      _ = shared.ensureHandwritingModelLoaded()
      if didBuildHandwriting { applyHandwritingThemeProperties() }
    }
    if view.window != nil {
      syncConfigAndPhrasesIfNeeded()
    }
  }

  private func registerDarwinObserver() {
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    let observer = DarwinConfigObserverRegistry.shared.register(self)
    CFNotificationCenterAddObserver(
      center,
      observer,
      { _, _, _, _, _ in
        DarwinConfigObserverRegistry.shared.notifyAllOnMain()
      },
      ZhuoSharedPaths.configNotificationName as CFString,
      nil,
      .deliverImmediately
    )
  }

  private func unregisterDarwinObserver() {
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    let observer = DarwinConfigObserverRegistry.shared.unregister(self)
    CFNotificationCenterRemoveObserver(
      center,
      observer,
      CFNotificationName(ZhuoSharedPaths.configNotificationName as CFString),
      nil
    )
  }
}
