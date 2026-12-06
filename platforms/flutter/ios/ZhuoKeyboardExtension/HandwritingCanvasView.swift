import UIKit

/// Touch handwriting canvas with dashed 米字格 guides, velocity-modulated Bezier ink,
/// undo/clear helpers, and smooth overlay fade for Sogou-style 叠写 continuous writing.
final class HandwritingCanvasView: UIView {
  var onStrokeBegan: (() -> Void)?
  var onStrokesChanged: (([[CGPoint]]) -> Void)?

  var baseStrokeWidth: CGFloat = 5.0 {
    didSet { setNeedsDisplay() }
  }

  var inkColor: UIColor = .label {
    didSet { setNeedsDisplay() }
  }

  var guideColor: UIColor = UIColor(white: 0.5, alpha: 0.22) {
    didSet { setNeedsDisplay() }
  }

  var placeholderText: String = "手写区 · 支持连笔/叠写" {
    didSet { placeholderLabel.text = placeholderText }
  }

  var placeholderColor: UIColor = .secondaryLabel {
    didSet { placeholderLabel.textColor = placeholderColor }
  }

  private(set) var strokes: [[CGPoint]] = []
  private var activeStroke: [CGPoint] = []
  private var activeTimestamps: [TimeInterval] = []
  private var strokeWidthsPerSegment: [[CGFloat]] = []
  private var activeSegmentWidths: [CGFloat] = []

  private let placeholderLabel = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    isMultipleTouchEnabled = false
    clipsToBounds = true
    layer.cornerRadius = 9
    // Keep non-zero alpha surface for iOS 26 out-of-process hit testing.
    backgroundColor = UIColor(white: 0.5, alpha: 0.015)

    placeholderLabel.text = placeholderText
    placeholderLabel.font = .systemFont(ofSize: 13, weight: .medium)
    placeholderLabel.textAlignment = .center
    placeholderLabel.isUserInteractionEnabled = false
    placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(placeholderLabel)
    NSLayoutConstraint.activate([
      placeholderLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
      placeholderLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  var hasVisibleStrokes: Bool {
    !strokes.isEmpty || !activeStroke.isEmpty
  }

  func undoLastStroke() -> Bool {
    guard !strokes.isEmpty else { return false }
    strokes.removeLast()
    if !strokeWidthsPerSegment.isEmpty {
      strokeWidthsPerSegment.removeLast()
    }
    placeholderLabel.isHidden = hasVisibleStrokes
    setNeedsDisplay()
    onStrokesChanged?(strokes)
    return true
  }

  func clearStrokes(notify: Bool = false) {
    strokes.removeAll()
    activeStroke.removeAll()
    activeTimestamps.removeAll()
    strokeWidthsPerSegment.removeAll()
    activeSegmentWidths.removeAll()
    placeholderLabel.isHidden = false
    setNeedsDisplay()
    if notify {
      onStrokesChanged?([])
    }
  }

  func fadeOutForOverlay() {
    guard !strokes.isEmpty else { return }
    strokes.removeAll()
    strokeWidthsPerSegment.removeAll()
    placeholderLabel.isHidden = false
    UIView.transition(with: self, duration: 0.14, options: [.transitionCrossDissolve, .allowUserInteraction]) {
      self.setNeedsDisplay()
    }
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = touches.first else { return }
    onStrokeBegan?()
    let pt = touch.location(in: self)
    activeStroke = [pt]
    activeTimestamps = [touch.timestamp]
    activeSegmentWidths = []
    placeholderLabel.isHidden = true
    setNeedsDisplay()
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = touches.first else { return }
    let pt = touch.location(in: self)
    if let prev = activeStroke.last {
      let dist = hypot(pt.x - prev.x, pt.y - prev.y)
      if dist < 1.5 { return }
      let dt = max(0.004, touch.timestamp - (activeTimestamps.last ?? touch.timestamp))
      let speed = dist / CGFloat(dt)
      // Gently taper stroke width with fast movement for calligraphic feel.
      let factor = max(0.68, min(1.18, 1.15 - (speed / 2400.0) * 0.45))
      activeSegmentWidths.append(baseStrokeWidth * factor)
    }
    activeStroke.append(pt)
    activeTimestamps.append(touch.timestamp)
    setNeedsDisplay()
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    finishActiveStroke()
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    finishActiveStroke()
  }

  private func finishActiveStroke() {
    guard !activeStroke.isEmpty else { return }
    strokes.append(activeStroke)
    strokeWidthsPerSegment.append(activeSegmentWidths)
    activeStroke.removeAll()
    activeTimestamps.removeAll()
    activeSegmentWidths.removeAll()
    setNeedsDisplay()
    onStrokesChanged?(strokes)
  }

  override func draw(_ rect: CGRect) {
    super.draw(rect)
    guard let ctx = UIGraphicsGetCurrentContext() else { return }

    // Draw faint dashed 米字格
    ctx.saveGState()
    ctx.setStrokeColor(guideColor.cgColor)
    ctx.setLineWidth(0.8)
    ctx.setLineDash(phase: 0, lengths: [4, 4])

    let midX = bounds.midX
    let midY = bounds.midY
    ctx.move(to: CGPoint(x: 0, y: midY))
    ctx.addLine(to: CGPoint(x: bounds.width, y: midY))
    ctx.move(to: CGPoint(x: midX, y: 0))
    ctx.addLine(to: CGPoint(x: midX, y: bounds.height))
    ctx.move(to: .zero)
    ctx.addLine(to: CGPoint(x: bounds.width, y: bounds.height))
    ctx.move(to: CGPoint(x: bounds.width, y: 0))
    ctx.addLine(to: CGPoint(x: 0, y: bounds.height))
    ctx.strokePath()
    ctx.restoreGState()

    // Draw completed strokes + active stroke
    for (idx, pts) in strokes.enumerated() {
      let widths = idx < strokeWidthsPerSegment.count ? strokeWidthsPerSegment[idx] : []
      drawStroke(pts, widths: widths, in: ctx)
    }
    if !activeStroke.isEmpty {
      drawStroke(activeStroke, widths: activeSegmentWidths, in: ctx)
    }
  }

  private func drawStroke(_ pts: [CGPoint], widths: [CGFloat], in ctx: CGContext) {
    guard let first = pts.first else { return }
    ctx.saveGState()
    ctx.setFillColor(inkColor.cgColor)
    ctx.setStrokeColor(inkColor.cgColor)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    if pts.count == 1 {
      let r = baseStrokeWidth * 0.55
      ctx.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
      ctx.restoreGState()
      return
    }

    if widths.count == pts.count - 1 {
      var prevMid = first
      for i in 1..<pts.count {
        let p0 = pts[i - 1]
        let p1 = pts[i]
        let nextMid = (i == pts.count - 1) ? p1 : CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
        ctx.beginPath()
        ctx.move(to: prevMid)
        ctx.addQuadCurve(to: nextMid, control: p0)
        ctx.setLineWidth(widths[i - 1])
        ctx.strokePath()
        prevMid = nextMid
      }
    } else {
      ctx.beginPath()
      ctx.move(to: first)
      for i in 1..<(pts.count - 1) {
        let p0 = pts[i]
        let p1 = pts[i + 1]
        let mid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
        ctx.addQuadCurve(to: mid, control: p0)
      }
      if let last = pts.last {
        ctx.addLine(to: last)
      }
      ctx.setLineWidth(baseStrokeWidth)
      ctx.strokePath()
    }
    ctx.restoreGState()
  }
}
