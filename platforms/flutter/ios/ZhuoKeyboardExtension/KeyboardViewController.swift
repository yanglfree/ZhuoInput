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
  var onPressDown: ((ThemedKeyButton) -> Void)?
  var onPressEnd: (() -> Void)?
  /// When placed inside a scroll view (e.g., expanded candidate grid), cancel tap if finger
  /// drifts beyond this threshold or if the enclosing `KeyboardScrollView` is scrolling.
  var maxTapDrift: CGFloat?
  private var touchDownWindowPoint: CGPoint?
  private var didCancelByDrag = false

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
      guard let self else { return }
      self.onPressDown?(self)
    }, for: .touchDown)
    addAction(UIAction { [weak self] _ in
      guard let self else { return }
      self.onPressEnd?()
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

  override var isHighlighted: Bool {
    didSet {
      updateFillColor()
    }
  }

  override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
    didCancelByDrag = false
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

/// Flat grid cell for the Sogou-style categorized symbol panel with hairline borders and optional `英` badge.
private final class SymbolGridCellButton: UIButton {
  private var currentPalette: KeyboardPalette = .dark
  private var badgeLabel: UILabel?
  private let rightBorder = UIView()
  private let bottomBorder = UIView()
  var onTap: (() -> Void)?
  private var touchDownWindowPoint: CGPoint?
  private var didCancelByDrag = false

  init(item: SymbolItem, showRightBorder: Bool, onTap: @escaping () -> Void) {
    self.onTap = onTap
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false

    setTitle(item.text, for: .normal)
    let fontSize: CGFloat = item.text.count >= 5 ? 12 : (item.text.count >= 2 ? 14 : 18)
    titleLabel?.font = .systemFont(ofSize: fontSize, weight: .regular)
    titleLabel?.adjustsFontSizeToFitWidth = true
    titleLabel?.minimumScaleFactor = 0.72
    titleLabel?.lineBreakMode = .byClipping

    if let badge = item.badge {
      let lbl = UILabel()
      lbl.text = badge
      lbl.font = .systemFont(ofSize: 9, weight: .regular)
      lbl.isUserInteractionEnabled = false
      lbl.translatesAutoresizingMaskIntoConstraints = false
      addSubview(lbl)
      NSLayoutConstraint.activate([
        lbl.topAnchor.constraint(equalTo: topAnchor, constant: 3),
        lbl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
      ])
      badgeLabel = lbl
    }

    rightBorder.isHidden = !showRightBorder
    rightBorder.isUserInteractionEnabled = false
    rightBorder.translatesAutoresizingMaskIntoConstraints = false
    addSubview(rightBorder)

    bottomBorder.isUserInteractionEnabled = false
    bottomBorder.translatesAutoresizingMaskIntoConstraints = false
    addSubview(bottomBorder)

    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 43),
      rightBorder.topAnchor.constraint(equalTo: topAnchor),
      rightBorder.bottomAnchor.constraint(equalTo: bottomAnchor),
      rightBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
      rightBorder.widthAnchor.constraint(equalToConstant: 0.5),

      bottomBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
      bottomBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
      bottomBorder.bottomAnchor.constraint(equalTo: bottomAnchor),
      bottomBorder.heightAnchor.constraint(equalToConstant: 0.5),
    ])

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
      self.onTap?()
    }, for: .touchUpInside)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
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
    badgeLabel?.textColor = palette.textSecondary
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
/// - Optional edge/gap hit snapping (`snapStack`) so touches in leading padding or inter-item
///   gaps inside the candidate bar or T9 rail still land on the intended item on a clean tap.
private final class KeyboardScrollView: UIScrollView {
  let scrollAxis: KeyboardScrollAxis
  weak var snapStack: UIStackView?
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
    guard let stack = snapStack,
          self.point(inside: point, with: event),
          hit == nil || hit === self || hit === stack else {
      return hit
    }
    let controls = stack.arrangedSubviews.compactMap { $0 as? UIControl }.filter {
      !$0.isHidden && $0.isUserInteractionEnabled
    }
    guard let first = controls.first else { return hit }
    let ptInStack = convert(point, to: stack)

    if scrollAxis == .horizontal {
      if snapLeadingEdge && ptInStack.x <= first.frame.minX {
        return first
      }
      var best: UIControl?
      var bestDist: CGFloat = 12
      for ctrl in controls {
        let dist: CGFloat
        if ptInStack.x < ctrl.frame.minX {
          dist = ctrl.frame.minX - ptInStack.x
        } else if ptInStack.x > ctrl.frame.maxX {
          dist = ptInStack.x - ctrl.frame.maxX
        } else {
          dist = 0
        }
        if dist < bestDist {
          bestDist = dist
          best = ctrl
        }
      }
      return best ?? hit
    } else {
      if snapLeadingEdge && ptInStack.y <= first.frame.minY {
        return first
      }
      var best: UIControl?
      var bestDist: CGFloat = 8
      for ctrl in controls {
        let dist: CGFloat
        if ptInStack.y < ctrl.frame.minY {
          dist = ctrl.frame.minY - ptInStack.y
        } else if ptInStack.y > ctrl.frame.maxY {
          dist = ptInStack.y - ctrl.frame.maxY
        } else {
          dist = 0
        }
        if dist < bestDist {
          bestDist = dist
          best = ctrl
        }
      }
      return best ?? hit
    }
  }
}

/// Scroll-safe button used in the T9 left rail, numeric rail, and Emoji grid so vertical/horizontal
/// scrolling over buttons never misfires a tap when the finger moves more than `10pt`.
private final class ScrollSafeButton: UIButton {
  var onTap: (() -> Void)?
  private var touchDownWindowPoint: CGPoint?
  private var didCancelByDrag = false

  init(onTap: @escaping () -> Void) {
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
      self.onTap?()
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

/// Full-height candidate button with generous tap target, instant press highlight,
/// and reliable tap/long-press separation inside `KeyboardScrollView`.
private final class CandidateBarButton: UIButton {
  private let minWidth: CGFloat
  private var highlightedFill: UIColor = .clear
  private var normalTextColor: UIColor = .white
  private let candidateTitle: String
  private let candidateComment: String
  var hitInsets: UIEdgeInsets
  var isCandidateHighlighted: Bool
  var didTriggerLongPress = false

  init(
    title: String,
    comment: String = "",
    highlighted: Bool,
    isFirst: Bool,
    palette: KeyboardPalette
  ) {
    self.candidateTitle = title
    self.candidateComment = comment
    self.minWidth = isFirst ? 56 : 46
    self.hitInsets = isFirst
      ? UIEdgeInsets(top: -10, left: -16, bottom: -4, right: -4)
      : UIEdgeInsets(top: -8, left: -4, bottom: -4, right: -4)
    self.isCandidateHighlighted = highlighted
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    layer.cornerRadius = 6
    titleLabel?.lineBreakMode = .byClipping
    contentHorizontalAlignment = .center
    applyStyle(highlighted: highlighted, palette: palette)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    bounds.inset(by: hitInsets).contains(point)
  }

  func applyStyle(highlighted: Bool, palette: KeyboardPalette) {
    isCandidateHighlighted = highlighted
    normalTextColor = highlighted ? palette.candidateHighlight : palette.textPrimary
    highlightedFill = palette.actionKeyHighlighted
    let mainFont = UIFont.systemFont(ofSize: 18, weight: highlighted ? .semibold : .regular)
    if candidateComment.isEmpty {
      setAttributedTitle(nil, for: .normal)
      setAttributedTitle(nil, for: .highlighted)
      setTitle(candidateTitle, for: .normal)
      titleLabel?.font = mainFont
      setTitleColor(normalTextColor, for: .normal)
      setTitleColor(normalTextColor, for: .highlighted)
    } else {
      let attr = NSMutableAttributedString(
        string: candidateTitle,
        attributes: [.font: mainFont, .foregroundColor: normalTextColor]
      )
      attr.append(
        NSAttributedString(
          string: " \(candidateComment)",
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

  override var intrinsicContentSize: CGSize {
    let titleSize: CGSize
    if let attr = attributedTitle(for: .normal) {
      titleSize = attr.boundingRect(
        with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 42),
        options: [.usesLineFragmentOrigin],
        context: nil
      ).size
    } else {
      titleSize = titleLabel?.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 42)) ?? .zero
    }
    return CGSize(width: max(minWidth, ceil(titleSize.width) + 24), height: 42)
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
       let topBar = topBarContainer {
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

private enum PrimaryKeyboardLayout: String {
  case qwerty
  case t9
  case handwriting
}

final class KeyboardViewController: UIInputViewController {
  private static let idleHeight: CGFloat = 266
  private static let composingHeight: CGFloat = 286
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

  private var enginePtr: OpaquePointer?
  private var sessionPtr: OpaquePointer?

  private var primaryLayout: PrimaryKeyboardLayout = .qwerty
  private var preferredChineseLayout: PrimaryKeyboardLayout = .qwerty
  private var isT9Mode: Bool { primaryLayout == .t9 }
  private var isHandwritingMode: Bool { primaryLayout == .handwriting }
  private var hasHandwritingModel = false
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
  private var lastConfigRaw: String?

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

  // Haptics
  private let impactLight = UIImpactFeedbackGenerator(style: .light)
  private let impactMedium = UIImpactFeedbackGenerator(style: .medium)
  private let selectionHaptic = UISelectionFeedbackGenerator()

  // Spacebar cursor-slide & preedit caret-slide tracking
  private var spacePanAnchorX: CGFloat = 0
  private var spacePanDidMove = false
  private var preeditPanAnchorX: CGFloat = 0

  // Symbol panel state
  private var selectedSymbolCategoryIndex = 0
  private var isSymbolLocked = false
  private var recentSymbols: [String] = []
  private var symbolCategoryButtons: [UIButton] = []
  private var symbolGridCells: [SymbolGridCellButton] = []

  // Emoji panel state
  private var selectedEmojiCategoryIndex = 0
  private var recentEmojis: [String] = []
  private var emojiTabButtons: [UIButton] = []

  private var palette: KeyboardPalette = .dark
  private var lastAppliedDark: Bool?
  private var themedKeys: [ThemedKeyButton] = []
  private var letterButtons: [ThemedKeyButton] = []

  // Floating 26-key press popup preview
  private let keyPopupView = UIView()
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

  // Header UI
  private let headerContainer = CandidateHeaderView()
  private let preeditContainer = UIView()
  private let preeditLabel = UILabel()
  private let preeditSeparator = UIView()
  private let topBarContainer = UIView()
  private let candidateScroll = KeyboardScrollView(axis: .horizontal)
  private let candidateStack = UIStackView()
  private let rightBarButton = UIButton(type: .system)
  private let headerBottomSeparator = UIView()

  // Decks
  private let deckContainer = UIView()
  private let qwertyStack = UIStackView()
  private let t9RootView = UIView()
  private let t9RailContainer = UIView()
  private let t9LeftScroll = KeyboardScrollView(axis: .vertical)
  private let t9LeftStack = UIStackView()

  // Sogou-style categorized symbol panel
  private let symbolsRootView = UIView()
  private let symbolCategoryScroll = KeyboardScrollView(axis: .vertical)
  private let symbolCategoryStack = UIStackView()
  private let symbolVerticalDivider = UIView()
  private let symbolGridScroll = KeyboardScrollView(axis: .vertical)
  private let symbolGridStack = UIStackView()
  private let symbolBottomDivider = UIView()
  private let symbolReturnButton = UIButton(type: .system)
  private let symbolLockButton = UIButton(type: .system)
  private let symbolBackspaceButton = UIButton(type: .system)

  // Dedicated 9-key numeric pad (`123`)
  private let numericRootView = UIView()
  private let numericRailContainer = UIView()
  private let numericRailScroll = KeyboardScrollView(axis: .vertical)
  private let numericRailStack = UIStackView()

  // Handwriting deck
  private let handwritingRootView = UIView()
  private let hwRailContainer = UIView()
  private let hwLeftScroll = KeyboardScrollView(axis: .vertical)
  private let hwLeftStack = UIStackView()
  private let hwCanvasContainer = UIView()
  private let hwCanvasView = HandwritingCanvasView()

  // Categorized Emoji panel
  private let emojiRootView = UIView()
  private let emojiGridScroll = KeyboardScrollView(axis: .vertical)
  private let emojiGridStack = UIStackView()
  private let emojiBottomDivider = UIView()
  private let emojiReturnButton = UIButton(type: .system)
  private let emojiTabScroll = KeyboardScrollView(axis: .horizontal)
  private let emojiTabStack = UIStackView()
  private let emojiBackspaceButton = UIButton(type: .system)

  private let expandedScroll = KeyboardScrollView(axis: .vertical)
  private let expandedStack = UIStackView()
  private var expandedSingleCharOnly: Bool = false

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
    registerDarwinObserver()
    applyTheme(force: true)
    refreshHeaderIdle()
    renderT9LeftRail()
    renderHandwritingLeftRail()
    renderNumericLeftRail()
    syncDynamicKeyLabels()
    syncDeckVisibility()
  }

  deinit {
    stopBackspaceRepeat()
    cancelHandwritingFadeTimer()
    unregisterDarwinObserver()
    if let s = sessionPtr {
      if let ptr = zhuo_session_deactivate(s) {
        zhuo_string_free(ptr)
      }
      zhuo_session_free(s)
      sessionPtr = nil
    }
    if let e = enginePtr {
      _ = zhuo_engine_flush_user_dict(e)
      zhuo_engine_free(e)
      enginePtr = nil
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    loadPersistedPreferences()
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
    if let s = sessionPtr {
      if let ptr = zhuo_session_deactivate(s) {
        zhuo_string_free(ptr)
      }
    }
    if let e = enginePtr {
      _ = zhuo_engine_flush_user_dict(e)
    }
  }

  override func didReceiveMemoryWarning() {
    super.didReceiveMemoryWarning()
    if let e = enginePtr {
      _ = zhuo_engine_flush_user_dict(e)
    }
  }

  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    updateKeyboardHeight()
  }

  override func viewWillTransition(
    to size: CGSize,
    with coordinator: UIViewControllerTransitionCoordinator
  ) {
    super.viewWillTransition(to: size, with: coordinator)
    coordinator.animate(alongsideTransition: { [weak self] _ in
      self?.updateKeyboardHeight(forWidth: size.width, height: size.height)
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

    // Header: compact preedit strip (hidden when idle) + 42pt toolbar/candidate strip
    headerContainer.preeditContainer = preeditContainer
    headerContainer.topBarContainer = topBarContainer
    headerContainer.isComposingProvider = { [weak self] in
      self?.isComposing ?? false
    }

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
    preeditContainer.heightAnchor.constraint(equalToConstant: 20).isActive = true
    preeditContainer.setContentHuggingPriority(.required, for: .vertical)
    preeditContainer.isHidden = true
    let preeditPan = UIPanGestureRecognizer(target: self, action: #selector(handlePreeditPan(_:)))
    preeditContainer.addGestureRecognizer(preeditPan)
    let preeditTap = UITapGestureRecognizer(target: self, action: #selector(handlePreeditTap(_:)))
    preeditContainer.addGestureRecognizer(preeditTap)

    preeditLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
    preeditLabel.lineBreakMode = .byTruncatingHead
    preeditLabel.translatesAutoresizingMaskIntoConstraints = false
    preeditContainer.addSubview(preeditLabel)

    preeditSeparator.translatesAutoresizingMaskIntoConstraints = false
    preeditContainer.addSubview(preeditSeparator)

    NSLayoutConstraint.activate([
      preeditLabel.leadingAnchor.constraint(equalTo: preeditContainer.leadingAnchor, constant: 14),
      preeditLabel.trailingAnchor.constraint(equalTo: preeditContainer.trailingAnchor, constant: -12),
      preeditLabel.centerYAnchor.constraint(equalTo: preeditContainer.centerYAnchor),
      preeditSeparator.leadingAnchor.constraint(equalTo: preeditContainer.leadingAnchor),
      preeditSeparator.trailingAnchor.constraint(equalTo: preeditContainer.trailingAnchor),
      preeditSeparator.bottomAnchor.constraint(equalTo: preeditContainer.bottomAnchor),
      preeditSeparator.heightAnchor.constraint(equalToConstant: 0.5),
    ])
    headerStack.addArrangedSubview(preeditContainer)

    topBarContainer.translatesAutoresizingMaskIntoConstraints = false
    topBarContainer.heightAnchor.constraint(equalToConstant: 42).isActive = true
    topBarContainer.setContentHuggingPriority(.required, for: .vertical)

    candidateScroll.showsHorizontalScrollIndicator = false
    candidateScroll.alwaysBounceHorizontal = false
    candidateScroll.snapStack = candidateStack
    candidateScroll.snapLeadingEdge = true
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
      candidateStack.leadingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.leadingAnchor, constant: 14),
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
    buildHandwritingDeck()
    buildSymbolsDeck()
    buildNumericDeck()
    buildEmojiDeck()
    buildExpandedDeck()

    for sub in [qwertyStack, t9RootView, handwritingRootView, symbolsRootView, numericRootView, emojiRootView, expandedScroll] {
      sub.translatesAutoresizingMaskIntoConstraints = false
      deckContainer.addSubview(sub)
      NSLayoutConstraint.activate([
        sub.topAnchor.constraint(equalTo: deckContainer.topAnchor),
        sub.leadingAnchor.constraint(equalTo: deckContainer.leadingAnchor),
        sub.trailingAnchor.constraint(equalTo: deckContainer.trailingAnchor),
        sub.bottomAnchor.constraint(equalTo: deckContainer.bottomAnchor),
      ])
    }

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

    // Left Column: unified rounded scrollable rail spanning Rows 1..3 + "符" button aligned to Row 4
    t9RailContainer.layer.cornerRadius = 7
    t9RailContainer.clipsToBounds = true
    t9RailContainer.translatesAutoresizingMaskIntoConstraints = false

    t9LeftScroll.showsVerticalScrollIndicator = true
    t9LeftScroll.alwaysBounceVertical = true
    t9LeftScroll.snapStack = t9LeftStack
    t9LeftScroll.snapLeadingEdge = true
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
      self?.openDeckOverlay(.symbols)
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

  // MARK: - Sogou-Style Categorized Symbol Panel (`符` / `符号`)

  private func buildSymbolsDeck() {
    let bodyView = UIView()
    bodyView.translatesAutoresizingMaskIntoConstraints = false
    symbolsRootView.addSubview(bodyView)

    symbolCategoryScroll.showsVerticalScrollIndicator = false
    symbolCategoryScroll.alwaysBounceVertical = true
    symbolCategoryScroll.translatesAutoresizingMaskIntoConstraints = false
    bodyView.addSubview(symbolCategoryScroll)

    symbolCategoryStack.axis = .vertical
    symbolCategoryStack.spacing = 0
    symbolCategoryStack.translatesAutoresizingMaskIntoConstraints = false
    symbolCategoryScroll.addSubview(symbolCategoryStack)

    symbolVerticalDivider.translatesAutoresizingMaskIntoConstraints = false
    bodyView.addSubview(symbolVerticalDivider)

    symbolGridScroll.showsVerticalScrollIndicator = false
    symbolGridScroll.alwaysBounceVertical = true
    symbolGridScroll.translatesAutoresizingMaskIntoConstraints = false
    bodyView.addSubview(symbolGridScroll)

    symbolGridStack.axis = .vertical
    symbolGridStack.spacing = 0
    symbolGridStack.translatesAutoresizingMaskIntoConstraints = false
    symbolGridScroll.addSubview(symbolGridStack)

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

      symbolCategoryStack.topAnchor.constraint(equalTo: symbolCategoryScroll.contentLayoutGuide.topAnchor),
      symbolCategoryStack.bottomAnchor.constraint(equalTo: symbolCategoryScroll.contentLayoutGuide.bottomAnchor),
      symbolCategoryStack.leadingAnchor.constraint(equalTo: symbolCategoryScroll.contentLayoutGuide.leadingAnchor),
      symbolCategoryStack.trailingAnchor.constraint(equalTo: symbolCategoryScroll.contentLayoutGuide.trailingAnchor),
      symbolCategoryStack.widthAnchor.constraint(equalTo: symbolCategoryScroll.frameLayoutGuide.widthAnchor),

      symbolVerticalDivider.topAnchor.constraint(equalTo: bodyView.topAnchor),
      symbolVerticalDivider.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor),
      symbolVerticalDivider.leadingAnchor.constraint(equalTo: symbolCategoryScroll.trailingAnchor),
      symbolVerticalDivider.widthAnchor.constraint(equalToConstant: 0.5),

      symbolGridScroll.topAnchor.constraint(equalTo: bodyView.topAnchor),
      symbolGridScroll.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor),
      symbolGridScroll.leadingAnchor.constraint(equalTo: symbolVerticalDivider.trailingAnchor),
      symbolGridScroll.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor),

      symbolGridStack.topAnchor.constraint(equalTo: symbolGridScroll.contentLayoutGuide.topAnchor),
      symbolGridStack.bottomAnchor.constraint(equalTo: symbolGridScroll.contentLayoutGuide.bottomAnchor),
      symbolGridStack.leadingAnchor.constraint(equalTo: symbolGridScroll.contentLayoutGuide.leadingAnchor),
      symbolGridStack.trailingAnchor.constraint(equalTo: symbolGridScroll.contentLayoutGuide.trailingAnchor),
      symbolGridStack.widthAnchor.constraint(equalTo: symbolGridScroll.frameLayoutGuide.widthAnchor),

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

    // Build category sidebar buttons
    symbolCategoryButtons.removeAll()
    for (idx, cat) in SymbolCatalog.categories.enumerated() {
      let btn = UIButton(type: .system)
      btn.setTitle(cat.title, for: .normal)
      btn.titleLabel?.font = .systemFont(ofSize: 15, weight: .regular)
      btn.translatesAutoresizingMaskIntoConstraints = false
      btn.heightAnchor.constraint(equalToConstant: 43).isActive = true
      btn.addAction(UIAction { [weak self] _ in
        self?.selectSymbolCategory(idx)
      }, for: .touchUpInside)
      symbolCategoryStack.addArrangedSubview(btn)
      symbolCategoryButtons.append(btn)
    }

    renderSymbolGrid()
    updateSymbolLockAppearance()
  }

  private func selectSymbolCategory(_ index: Int) {
    guard index >= 0 && index < SymbolCatalog.categories.count else { return }
    selectedSymbolCategoryIndex = index
    updateSymbolCategoryAppearance()
    renderSymbolGrid()
  }

  private func itemsForSelectedSymbolCategory() -> [SymbolItem] {
    if selectedSymbolCategoryIndex == 0 {
      // Frequent: prepend recently used symbols without duplicating curated entries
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
    symbolGridStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    symbolGridCells.removeAll()
    symbolGridScroll.setContentOffset(.zero, animated: false)

    let items = itemsForSelectedSymbolCategory()
    let cols = 4
    let rowCount = (items.count + cols - 1) / cols
    for r in 0..<rowCount {
      let row = UIStackView()
      row.axis = .horizontal
      row.spacing = 0
      row.distribution = .fillEqually
      for c in 0..<cols {
        let idx = r * cols + c
        if idx < items.count {
          let item = items[idx]
          let cell = SymbolGridCellButton(item: item, showRightBorder: c < cols - 1) { [weak self] in
            self?.handleSymbolGridTap(item.text)
          }
          cell.apply(palette: palette)
          symbolGridCells.append(cell)
          row.addArrangedSubview(cell)
        } else {
          let spacer = UIView()
          spacer.translatesAutoresizingMaskIntoConstraints = false
          spacer.heightAnchor.constraint(equalToConstant: 43).isActive = true
          row.addArrangedSubview(spacer)
        }
      }
      symbolGridStack.addArrangedSubview(row)
    }
  }

  private func updateSymbolCategoryAppearance() {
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
    let icon = isSymbolLocked ? "lock.fill" : "lock.open"
    let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
    symbolLockButton.setImage(UIImage(systemName: icon, withConfiguration: cfg), for: .normal)
    symbolLockButton.tintColor = isSymbolLocked ? palette.candidateHighlight : palette.textSecondary
  }

  private func handleSymbolGridTap(_ sym: String) {
    handleDirectSymbol(sym)
    recordRecentSymbol(sym)
    if !isSymbolLocked {
      openDeckOverlay(.none)
    } else if selectedSymbolCategoryIndex == 0 {
      // Keep layout stable while locked in Frequent; next open reflects updated order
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

    // Center Row 4: 返回 | 0 | .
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

    // Left rail: math/numeric symbols spanning Rows 1..3 + "符" aligned to Row 4
    numericRailContainer.layer.cornerRadius = 7
    numericRailContainer.clipsToBounds = true
    numericRailContainer.translatesAutoresizingMaskIntoConstraints = false

    numericRailScroll.showsVerticalScrollIndicator = true
    numericRailScroll.alwaysBounceVertical = true
    numericRailScroll.snapStack = numericRailStack
    numericRailScroll.snapLeadingEdge = true
    numericRailScroll.translatesAutoresizingMaskIntoConstraints = false
    numericRailContainer.addSubview(numericRailScroll)

    numericRailStack.axis = .vertical
    numericRailStack.spacing = 0
    numericRailStack.translatesAutoresizingMaskIntoConstraints = false
    numericRailScroll.addSubview(numericRailStack)

    NSLayoutConstraint.activate([
      numericRailScroll.topAnchor.constraint(equalTo: numericRailContainer.topAnchor),
      numericRailScroll.bottomAnchor.constraint(equalTo: numericRailContainer.bottomAnchor),
      numericRailScroll.leadingAnchor.constraint(equalTo: numericRailContainer.leadingAnchor),
      numericRailScroll.trailingAnchor.constraint(equalTo: numericRailContainer.trailingAnchor),

      numericRailStack.topAnchor.constraint(equalTo: numericRailScroll.contentLayoutGuide.topAnchor),
      numericRailStack.bottomAnchor.constraint(equalTo: numericRailScroll.contentLayoutGuide.bottomAnchor),
      numericRailStack.leadingAnchor.constraint(equalTo: numericRailScroll.contentLayoutGuide.leadingAnchor),
      numericRailStack.trailingAnchor.constraint(equalTo: numericRailScroll.contentLayoutGuide.trailingAnchor),
      numericRailStack.widthAnchor.constraint(equalTo: numericRailScroll.frameLayoutGuide.widthAnchor),
    ])

    let toSymBtn = registerKey(title: "符", fontSize: 16, fontWeight: .medium, style: .action) { [weak self] in
      self?.openDeckOverlay(.symbols)
    }

    // Right rail: ⌫ | 空格 | : | 换行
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
    hwLeftScroll.snapStack = hwLeftStack
    hwLeftScroll.snapLeadingEdge = true
    hwLeftScroll.translatesAutoresizingMaskIntoConstraints = false
    hwRailContainer.addSubview(hwLeftScroll)

    hwLeftStack.axis = .vertical
    hwLeftStack.spacing = 0
    hwLeftStack.translatesAutoresizingMaskIntoConstraints = false
    hwLeftScroll.addSubview(hwLeftStack)

    NSLayoutConstraint.activate([
      hwLeftScroll.topAnchor.constraint(equalTo: hwRailContainer.topAnchor),
      hwLeftScroll.bottomAnchor.constraint(equalTo: hwRailContainer.bottomAnchor),
      hwLeftScroll.leadingAnchor.constraint(equalTo: hwRailContainer.leadingAnchor),
      hwLeftScroll.trailingAnchor.constraint(equalTo: hwRailContainer.trailingAnchor),

      hwLeftStack.topAnchor.constraint(equalTo: hwLeftScroll.contentLayoutGuide.topAnchor),
      hwLeftStack.bottomAnchor.constraint(equalTo: hwLeftScroll.contentLayoutGuide.bottomAnchor),
      hwLeftStack.leadingAnchor.constraint(equalTo: hwLeftScroll.contentLayoutGuide.leadingAnchor),
      hwLeftStack.trailingAnchor.constraint(equalTo: hwLeftScroll.contentLayoutGuide.trailingAnchor),
      hwLeftStack.widthAnchor.constraint(equalTo: hwLeftScroll.frameLayoutGuide.widthAnchor),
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

  private func renderHandwritingLeftRail() {
    hwLeftStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    hwLeftScroll.setContentOffset(.zero, animated: false)
    hwLeftScroll.alwaysBounceVertical = true
    for (idx, punct) in Self.idlePuncts.enumerated() {
      if idx > 0 {
        let line = UIView()
        line.backgroundColor = palette.railDivider
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        hwLeftStack.addArrangedSubview(line)
      }
      let btn = makeRailItem(punct, active: false, fontSize: 16) { [weak self] in
        self?.handleDirectSymbol(punct)
      }
      hwLeftStack.addArrangedSubview(btn)
    }
  }

  private func renderNumericLeftRail() {
    numericRailStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    for (idx, sym) in Self.numericRailSymbols.enumerated() {
      if idx > 0 {
        let line = UIView()
        line.backgroundColor = palette.railDivider
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        numericRailStack.addArrangedSubview(line)
      }
      let btn = makeRailItem(sym, active: false, fontSize: 17) { [weak self] in
        self?.handleDirectSymbol(sym)
      }
      numericRailStack.addArrangedSubview(btn)
    }
  }

  // MARK: - Categorized Emoji Panel

  private func buildEmojiDeck() {
    emojiGridScroll.showsVerticalScrollIndicator = false
    emojiGridScroll.alwaysBounceVertical = true
    emojiGridScroll.translatesAutoresizingMaskIntoConstraints = false
    emojiRootView.addSubview(emojiGridScroll)

    emojiGridStack.axis = .vertical
    emojiGridStack.spacing = 2
    emojiGridStack.translatesAutoresizingMaskIntoConstraints = false
    emojiGridScroll.addSubview(emojiGridStack)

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

    emojiTabStack.axis = .horizontal
    emojiTabStack.spacing = 4
    emojiTabStack.alignment = .center
    emojiTabStack.translatesAutoresizingMaskIntoConstraints = false
    emojiTabScroll.addSubview(emojiTabStack)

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

      emojiGridStack.topAnchor.constraint(equalTo: emojiGridScroll.contentLayoutGuide.topAnchor),
      emojiGridStack.bottomAnchor.constraint(equalTo: emojiGridScroll.contentLayoutGuide.bottomAnchor),
      emojiGridStack.leadingAnchor.constraint(equalTo: emojiGridScroll.contentLayoutGuide.leadingAnchor),
      emojiGridStack.trailingAnchor.constraint(equalTo: emojiGridScroll.contentLayoutGuide.trailingAnchor),
      emojiGridStack.widthAnchor.constraint(equalTo: emojiGridScroll.frameLayoutGuide.widthAnchor),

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

      emojiTabStack.topAnchor.constraint(equalTo: emojiTabScroll.contentLayoutGuide.topAnchor),
      emojiTabStack.bottomAnchor.constraint(equalTo: emojiTabScroll.contentLayoutGuide.bottomAnchor),
      emojiTabStack.leadingAnchor.constraint(equalTo: emojiTabScroll.contentLayoutGuide.leadingAnchor),
      emojiTabStack.trailingAnchor.constraint(equalTo: emojiTabScroll.contentLayoutGuide.trailingAnchor),
      emojiTabStack.heightAnchor.constraint(equalTo: emojiTabScroll.frameLayoutGuide.heightAnchor),

      emojiBackspaceButton.topAnchor.constraint(equalTo: bottomBar.topAnchor),
      emojiBackspaceButton.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor),
      emojiBackspaceButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
      emojiBackspaceButton.widthAnchor.constraint(equalToConstant: 56),
    ])

    emojiTabButtons.removeAll()
    for (idx, cat) in EmojiCatalog.categories.enumerated() {
      let btn = UIButton(type: .system)
      btn.setTitle(cat.icon, for: .normal)
      btn.titleLabel?.font = .systemFont(ofSize: 18)
      btn.layer.cornerRadius = 6
      btn.translatesAutoresizingMaskIntoConstraints = false
      btn.widthAnchor.constraint(equalToConstant: 36).isActive = true
      btn.heightAnchor.constraint(equalToConstant: 32).isActive = true
      btn.addAction(UIAction { [weak self] _ in
        self?.selectEmojiCategory(idx)
      }, for: .touchUpInside)
      emojiTabStack.addArrangedSubview(btn)
      emojiTabButtons.append(btn)
    }
    renderEmojiGrid()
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
    emojiGridStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    emojiGridScroll.setContentOffset(.zero, animated: false)

    let items = emojisForSelectedCategory()
    let cols = 7
    let rows = (items.count + cols - 1) / cols
    for r in 0..<rows {
      let row = UIStackView()
      row.axis = .horizontal
      row.spacing = 2
      row.distribution = .fillEqually
      for c in 0..<cols {
        let idx = r * cols + c
        if idx < items.count {
          let emoji = items[idx]
          let btn = ScrollSafeButton { [weak self] in
            self?.handleEmojiTap(emoji)
          }
          btn.setTitle(emoji, for: .normal)
          btn.titleLabel?.font = .systemFont(ofSize: 26)
          btn.backgroundColor = kHitSurfaceTint
          btn.heightAnchor.constraint(equalToConstant: 40).isActive = true
          row.addArrangedSubview(btn)
        } else {
          let spacer = UIView()
          spacer.heightAnchor.constraint(equalToConstant: 40).isActive = true
          row.addArrangedSubview(spacer)
        }
      }
      emojiGridStack.addArrangedSubview(row)
    }
  }

  private func updateEmojiTabAppearance() {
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

  private func buildExpandedDeck() {
    expandedScroll.showsVerticalScrollIndicator = true
    expandedScroll.alwaysBounceVertical = true
    expandedScroll.backgroundColor = kHitSurfaceTint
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
    preeditContainer.backgroundColor = kHitSurfaceTint
    topBarContainer.backgroundColor = kHitSurfaceTint
    candidateScroll.backgroundColor = kHitSurfaceTint
    rightBarButton.backgroundColor = kHitSurfaceTint
    symbolGridScroll.backgroundColor = kHitSurfaceTint
    emojiGridScroll.backgroundColor = kHitSurfaceTint
    emojiTabScroll.backgroundColor = kHitSurfaceTint
    preeditLabel.textColor = palette.textPrimary
    preeditSeparator.backgroundColor = palette.separator
    headerBottomSeparator.backgroundColor = palette.separator
    rightBarButton.tintColor = palette.textSecondary
    t9RailContainer.backgroundColor = palette.railBackground
    hwRailContainer.backgroundColor = palette.railBackground
    hwCanvasContainer.backgroundColor = palette.keyBackground
    hwCanvasContainer.layer.shadowColor = palette.shadowColor.cgColor
    hwCanvasView.baseStrokeWidth = handwritingStrokeWidth
    hwCanvasView.inkColor = resolvedHandwritingInkColor()
    hwCanvasView.guideColor = palette.textSecondary.withAlphaComponent(0.20)
    hwCanvasView.placeholderColor = palette.textSecondary
    hwCanvasView.placeholderText = hasHandwritingModel ? "手写区 · 支持连笔/叠写" : "未加载手写字库"
    numericRailContainer.backgroundColor = palette.railBackground
    symbolCategoryScroll.backgroundColor = palette.railBackground
    symbolVerticalDivider.backgroundColor = palette.separator
    symbolBottomDivider.backgroundColor = palette.separator
    symbolReturnButton.setTitleColor(palette.textPrimary, for: .normal)
    symbolBackspaceButton.tintColor = palette.textPrimary
    emojiBottomDivider.backgroundColor = palette.separator
    emojiReturnButton.setTitleColor(palette.textPrimary, for: .normal)
    emojiBackspaceButton.tintColor = palette.textPrimary
    keyPopupView.backgroundColor = palette.keyHighlighted
    keyPopupView.layer.shadowColor = palette.shadowColor.cgColor
    keyPopupLabel.textColor = palette.textPrimary

    for key in themedKeys {
      key.apply(palette: palette)
    }
    for cell in symbolGridCells {
      cell.apply(palette: palette)
    }
    updateSymbolCategoryAppearance()
    updateSymbolLockAppearance()
    updateEmojiTabAppearance()
    updateShiftButtonAppearance()
    updateRightBarButtonIcon()
    if !isComposing && !isHandwritingCandidatesActive && !isAssociativeCandidatesActive {
      refreshHeaderIdle()
    } else {
      for (idx, sub) in candidateStack.arrangedSubviews.enumerated() {
        if let btn = sub as? CandidateBarButton {
          btn.applyStyle(highlighted: idx == 0, palette: palette)
        }
      }
    }
    renderT9LeftRail()
    renderHandwritingLeftRail()
    renderNumericLeftRail()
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
      updateSymbolCategoryAppearance()
      renderSymbolGrid()
    } else if overlay == .emoji {
      updateEmojiTabAppearance()
      renderEmojiGrid()
    } else if overlay == .expanded {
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
    qwertyStack.isHidden = deckOverlay != .none || primaryLayout != .qwerty
    t9RootView.isHidden = deckOverlay != .none || primaryLayout != .t9
    handwritingRootView.isHidden = deckOverlay != .none || primaryLayout != .handwriting
    symbolsRootView.isHidden = deckOverlay != .symbols
    numericRootView.isHidden = deckOverlay != .numeric
    emojiRootView.isHidden = deckOverlay != .emoji
    expandedScroll.isHidden = deckOverlay != .expanded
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

  private func syncDynamicKeyLabels() {
    let retTitle = resolvedReturnKeyTitle()
    let hasHwPending = isHandwritingCandidatesActive
    let hasHwStrokes = hwCanvasView.hasVisibleStrokes
    t9ConfirmButton?.setTitle(isComposing ? "确定" : retTitle, for: .normal)
    qwertyConfirmButton?.setTitle(isComposing ? "确定" : retTitle, for: .normal)
    numericConfirmButton?.setTitle(retTitle, for: .normal)
    hwConfirmButton?.setTitle(hasHwPending ? "确定" : retTitle, for: .normal)
    hwSpaceButton?.setTitle(hasHwPending ? "确认" : "空格", for: .normal)
    hwClearOrPunctButton?.setTitle((hasHwStrokes || hasHwPending) ? "重写" : "。", for: .normal)
    t9ClearOrPunctButton?.setTitle(isComposing ? "重输" : "。", for: .normal)
    t9SpaceButton?.setTitle(isComposing ? "选词" : "空格", for: .normal)
    let langTitle = isChineseMode ? "中/英" : "英/中"
    t9LangButton?.setTitle(langTitle, for: .normal)
    qwertyLangButton?.setTitle(langTitle, for: .normal)
    updateRightBarButtonIcon()
  }

  private func updateRightBarButtonIcon() {
    let iconName: String
    if isComposing || isHandwritingCandidatesActive || isAssociativeCandidatesActive {
      iconName = (deckOverlay == .expanded) ? "chevron.up" : "chevron.down"
    } else {
      iconName = "keyboard.chevron.compact.down"
    }
    let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
    rightBarButton.setImage(UIImage(systemName: iconName, withConfiguration: cfg), for: .normal)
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
    candidateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    candidateStack.alignment = .center
    candidateStack.spacing = 8
    candidateScroll.setContentOffset(.zero, animated: false)

    if primaryLayout != .t9 {
      candidateStack.addArrangedSubview(
        makeToolbarPill("9键", highlighted: false) { [weak self] in
          self?.setPrimaryLayout(.t9)
        }
      )
    }
    if primaryLayout != .qwerty {
      candidateStack.addArrangedSubview(
        makeToolbarPill("26键", highlighted: false) { [weak self] in
          self?.setPrimaryLayout(.qwerty)
        }
      )
    }
    if primaryLayout != .handwriting {
      candidateStack.addArrangedSubview(
        makeToolbarPill("手写", highlighted: false) { [weak self] in
          self?.setPrimaryLayout(.handwriting)
        }
      )
    }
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
      makeToolbarPill("符号", highlighted: deckOverlay == .symbols) { [weak self] in
        guard let self else { return }
        self.openDeckOverlay(self.deckOverlay == .symbols ? .none : .symbols)
      }
    )
    candidateStack.addArrangedSubview(
      makeToolbarIconPill("face.smiling", highlighted: deckOverlay == .emoji) { [weak self] in
        guard let self else { return }
        self.openDeckOverlay(self.deckOverlay == .emoji ? .none : .emoji)
      }
    )
  }

  private func makeToolbarPill(_ title: String, highlighted: Bool, action: @escaping () -> Void) -> UIButton {
    var cfg = UIButton.Configuration.plain()
    cfg.title = title
    cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
    cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var out = incoming
      out.font = .systemFont(ofSize: 13, weight: highlighted ? .semibold : .medium)
      return out
    }
    let btn = UIButton(configuration: cfg)
    btn.tintColor = highlighted ? palette.candidateHighlight : palette.textPrimary
    btn.backgroundColor = palette.actionKeyBackground
    btn.layer.cornerRadius = 6
    btn.addAction(UIAction { [weak self] _ in
      self?.triggerKeyHaptic()
      action()
    }, for: .touchUpInside)
    return btn
  }

  private func makeToolbarIconPill(_ symbolName: String, highlighted: Bool, action: @escaping () -> Void) -> UIButton {
    var cfg = UIButton.Configuration.plain()
    let symCfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
    cfg.image = UIImage(systemName: symbolName, withConfiguration: symCfg)
    cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 9)
    let btn = UIButton(configuration: cfg)
    btn.tintColor = highlighted ? palette.candidateHighlight : palette.textPrimary
    btn.backgroundColor = palette.actionKeyBackground
    btn.layer.cornerRadius = 6
    btn.addAction(UIAction { [weak self] _ in
      self?.triggerKeyHaptic()
      action()
    }, for: .touchUpInside)
    return btn
  }

  private func renderCandidates(_ res: ZhuoKeyResult) {
    candidateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    candidateStack.alignment = .fill
    candidateStack.spacing = 2
    candidateScroll.setContentOffset(.zero, animated: false)

    guard let s = sessionPtr else { return }
    // Fetch up to 64 candidates so users can swipe horizontally across multiple pages smoothly.
    var peekCount: UInt32 = 0
    if let ptr = zhuo_session_peek_candidates(s, 0, 64, &peekCount), peekCount > 0 {
      for i in 0..<Int(peekCount) {
        let item = ptr[i]
        let title = item.text != nil ? String(cString: item.text) : ""
        let comment = item.comment != nil ? String(cString: item.comment) : ""
        let highlighted = i == Int(res.highlighted_index)
        let btn = CandidateBarButton(title: title, comment: comment, highlighted: highlighted, isFirst: i == 0, palette: palette)
        btn.tag = i
        btn.addAction(UIAction { [weak btn] _ in
          btn?.didTriggerLongPress = false
        }, for: .touchDown)
        btn.addAction(UIAction { [weak self, weak btn] _ in
          guard let self, let sess = self.sessionPtr else { return }
          if btn?.didTriggerLongPress == true {
            btn?.didTriggerLongPress = false
            return
          }
          self.triggerKeyHaptic()
          if self.isHandwritingCandidatesActive || self.isAssociativeCandidatesActive {
            self.commitHandwritingCandidate(at: UInt32(i))
            return
          }
          var next = ZhuoKeyResult()
          if zhuo_session_select_candidate_at(sess, UInt32(i), &next) {
            self.applyResult(next)
          }
        }, for: .touchUpInside)
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleCandidateLongPress(_:)))
        lp.minimumPressDuration = 0.45
        btn.addGestureRecognizer(lp)
        candidateStack.addArrangedSubview(btn)
      }
      return
    }

    let count = Int(res.candidate_count)
    guard count > 0, let ptr = res.candidates else { return }
    for i in 0..<count {
      let item = ptr[i]
      let title = item.text != nil ? String(cString: item.text) : ""
      let highlighted = i == Int(res.highlighted_index)
      let btn = CandidateBarButton(title: title, highlighted: highlighted, isFirst: i == 0, palette: palette)
      btn.addAction(UIAction { [weak self] _ in
        guard let self, let sess = self.sessionPtr else { return }
        self.triggerKeyHaptic()
        var next = ZhuoKeyResult()
        if zhuo_session_select_candidate(sess, UInt32(i), &next) {
          self.applyResult(next)
        }
      }, for: .touchUpInside)
      candidateStack.addArrangedSubview(btn)
    }
  }

  @objc private func handleCandidateLongPress(_ gesture: UILongPressGestureRecognizer) {
    guard gesture.state == .began,
          let idx = gesture.view?.tag,
          let s = sessionPtr else { return }
    (gesture.view as? CandidateBarButton)?.didTriggerLongPress = true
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
    expandedStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    expandedScroll.setContentOffset(.zero, animated: false)
    guard let s = sessionPtr else { return }
    var count: UInt32 = 0
    guard let ptr = zhuo_session_peek_candidates(s, 0, 256, &count), count > 0 else { return }

    var allItems: [(globalIndex: Int, text: String)] = []
    allItems.reserveCapacity(Int(count))
    for i in 0..<Int(count) {
      let title = ptr[i].text != nil ? String(cString: ptr[i].text) : ""
      allItems.append((i, title))
    }

    let singleItems = allItems.filter { $0.text.count == 1 }
    let showFilterRow = !singleItems.isEmpty && singleItems.count < allItems.count
    if !showFilterRow {
      expandedSingleCharOnly = false
    }

    if showFilterRow {
      let filterRow = UIStackView()
      filterRow.axis = .horizontal
      filterRow.spacing = 6
      filterRow.distribution = .fillEqually

      let allBtn = ThemedKeyButton(
        title: "全部 (\(allItems.count))",
        fontSize: 13,
        fontWeight: expandedSingleCharOnly ? .regular : .semibold,
        style: expandedSingleCharOnly ? .action : .accent
      ) { [weak self] in
        guard let self, self.expandedSingleCharOnly else { return }
        self.triggerKeyHaptic()
        self.expandedSingleCharOnly = false
        self.renderExpandedCandidates()
      }
      allBtn.apply(palette: palette)
      allBtn.heightAnchor.constraint(equalToConstant: 32).isActive = true

      let singleBtn = ThemedKeyButton(
        title: "单字 (\(singleItems.count))",
        fontSize: 13,
        fontWeight: expandedSingleCharOnly ? .semibold : .regular,
        style: expandedSingleCharOnly ? .accent : .action
      ) { [weak self] in
        guard let self, !self.expandedSingleCharOnly else { return }
        self.triggerKeyHaptic()
        self.expandedSingleCharOnly = true
        self.renderExpandedCandidates()
      }
      singleBtn.apply(palette: palette)
      singleBtn.heightAnchor.constraint(equalToConstant: 32).isActive = true

      filterRow.addArrangedSubview(allBtn)
      filterRow.addArrangedSubview(singleBtn)
      expandedStack.addArrangedSubview(filterRow)
    }

    let displayItems = (expandedSingleCharOnly && !singleItems.isEmpty) ? singleItems : allItems
    let cols = (expandedSingleCharOnly || allItems.allSatisfy { $0.text.count == 1 }) ? 5 : 4

    var rowStack: UIStackView?
    for (displayIdx, item) in displayItems.enumerated() {
      if displayIdx % cols == 0 {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 6
        row.distribution = .fillEqually
        expandedStack.addArrangedSubview(row)
        rowStack = row
      }
      let globalIdx = item.globalIndex
      let btn = ThemedKeyButton(
        title: item.text,
        fontSize: cols == 5 ? 18 : 16,
        fontWeight: .regular,
        style: .primary
      ) { [weak self] in
        guard let self, let sess = self.sessionPtr else { return }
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
      btn.maxTapDrift = 10
      btn.apply(palette: palette)
      btn.tag = globalIdx
      btn.heightAnchor.constraint(equalToConstant: 40).isActive = true
      let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleCandidateLongPress(_:)))
      lp.minimumPressDuration = 0.45
      btn.addGestureRecognizer(lp)
      rowStack?.addArrangedSubview(btn)
    }

    // Pad trailing partial row so equal-width cells stay aligned.
    if let lastRow = rowStack {
      let remainder = displayItems.count % cols
      if remainder > 0 {
        for _ in 0..<(cols - remainder) {
          let spacer = UIView()
          spacer.isUserInteractionEnabled = false
          lastRow.addArrangedSubview(spacer)
        }
      }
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
        t9LeftScroll.alwaysBounceVertical = arr.count > 4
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

    // Idle state: 16 high-frequency punctuation symbols (scrollable rail with 5th-item peek)
    t9LeftScroll.alwaysBounceVertical = true
    for (idx, punct) in Self.idlePuncts.enumerated() {
      if idx > 0 { addRailDivider() }
      let btn = makeRailItem(punct, active: false, fontSize: 16) { [weak self] in
        self?.handleDirectSymbol(punct)
      }
      t9LeftStack.addArrangedSubview(btn)
    }
  }

  private func makeRailItem(_ title: String, active: Bool, fontSize: CGFloat, action: @escaping () -> Void) -> UIButton {
    let btn = ScrollSafeButton { [weak self] in
      self?.triggerKeyHaptic()
      action()
    }
    btn.setTitle(title, for: .normal)
    btn.titleLabel?.font = .systemFont(ofSize: fontSize, weight: active ? .semibold : .regular)
    btn.setTitleColor(active ? .white : palette.textPrimary, for: .normal)
    btn.backgroundColor = active ? palette.accent : kHitSurfaceTint
    btn.heightAnchor.constraint(equalToConstant: 36).isActive = true
    return btn
  }

  private func addRailDivider() {
    let line = UIView()
    line.backgroundColor = palette.railDivider
    line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
    t9LeftStack.addArrangedSubview(line)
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

  private func resolvedKeyboardHeight(forWidth width: CGFloat? = nil, height: CGFloat? = nil) -> CGFloat {
    let w = width ?? view.bounds.width
    let h = height ?? view.bounds.height
    if traitCollection.userInterfaceIdiom == .pad {
      return isComposing ? 334 : 310
    }
    let isLandscape: Bool
    if w > 0 && h > 0 {
      isLandscape = w > h && w > 500
    } else {
      isLandscape = traitCollection.verticalSizeClass == .compact
    }
    if isLandscape {
      return isComposing ? 216 : 196
    }
    return isComposing ? Self.composingHeight : Self.idleHeight
  }

  private func updateKeyboardHeight(forWidth width: CGFloat? = nil, height: CGFloat? = nil) {
    let target = resolvedKeyboardHeight(forWidth: width, height: height)
    if heightConstraint?.constant != target {
      heightConstraint?.constant = target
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
      if deckOverlay == .numeric {
        deckOverlay = .none
      }
      syncDeckVisibility()
      refreshHeaderIdle()
      renderT9LeftRail()
      renderHandwritingLeftRail()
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
    renderHandwritingLeftRail()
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
      } else if nextChinese && preferredChineseLayout != .qwerty {
        primaryLayout = preferredChineseLayout
        zhuo_session_set_t9(s, isT9Mode)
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
    let upper = next != .off
    for b in letterButtons {
      let current = b.title(for: .normal) ?? ""
      b.setTitle(upper ? current.uppercased() : current.lowercased(), for: .normal)
    }
  }

  private func updateShiftButtonAppearance() {
    let icon: String
    switch shiftState {
    case .off:
      icon = "shift"
    case .once:
      icon = "shift.fill"
    case .locked:
      icon = "capslock.fill"
    }
    let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
    qwertyShiftButton?.setImage(UIImage(systemName: icon, withConfiguration: cfg), for: .normal)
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
      // Confirm commits the highlighted candidate (never raw T9 digits like "6" / "64426")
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

    updateKeyboardHeight()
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
            break
          }
        }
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
      if let data = raw.data(using: .utf8),
         let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        if let haptics = obj["enable_haptics"] as? Bool {
          enableHaptics = haptics
        }
        if let popup = obj["enable_key_popup"] as? Bool {
          enableKeyPopup = popup
        }
        if let sw = obj["handwriting_stroke_width"] as? Double {
          handwritingStrokeWidth = CGFloat(min(max(sw, 3.0), 9.0))
          hwCanvasView.baseStrokeWidth = handwritingStrokeWidth
        }
        if let autoMs = obj["handwriting_auto_commit_ms"] as? Int {
          handwritingAutoCommitMs = max(0, min(autoMs, 2000))
        }
        if let ink = obj["handwriting_ink_color"] as? String {
          handwritingInkColorName = ink
          hwCanvasView.inkColor = resolvedHandwritingInkColor()
        }
        if !userToggledLayout, let layoutStr = obj["default_layout"] as? String,
           let parsed = PrimaryKeyboardLayout(rawValue: layoutStr) {
          primaryLayout = parsed
          preferredChineseLayout = parsed
          UserDefaults.standard.set(parsed.rawValue, forKey: Self.layoutPrefKey)
          if let s = sessionPtr {
            zhuo_session_set_t9(s, isT9Mode)
          }
          syncDeckVisibility()
          refreshHeaderIdle()
          renderT9LeftRail()
          renderHandwritingLeftRail()
          syncDynamicKeyLabels()
        }
      }
    }
    let cpURL = userDir.appendingPathComponent("custom_phrases.tsv")
    if let tsv = try? String(contentsOf: cpURL, encoding: .utf8) {
      tsv.withCString { cTsv in
        _ = zhuo_engine_reload_custom_phrases(eng, cTsv)
      }
    }
  }

  fileprivate func handleDarwinConfigNotification() {
    userToggledLayout = false
    lastConfigRaw = nil
    syncConfigAndPhrases()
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
