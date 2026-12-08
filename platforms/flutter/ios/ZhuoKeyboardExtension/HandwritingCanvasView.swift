import UIKit

/// Touch handwriting canvas with CAShapeLayer dashed 米字格 guides, bitmap-cached completed
/// strokes, coalesced 120Hz touch sampling, partial dirty-rect invalidation, and smooth
/// overlay fade for Sogou-style 叠写 continuous writing.
final class HandwritingCanvasView: UIView {
  var onStrokeBegan: (() -> Void)?
  var onStrokesChanged: (([[CGPoint]]) -> Void)?

  var baseStrokeWidth: CGFloat = 5.0 {
    didSet {
      guard baseStrokeWidth != oldValue else { return }
      if !strokes.isEmpty {
        rebuildCompletedStrokesImage()
        inkView.setNeedsDisplay()
      } else if !activeStroke.isEmpty {
        inkView.setNeedsDisplay()
      }
    }
  }

  var inkColor: UIColor = .label {
    didSet {
      guard inkColor != oldValue else { return }
      if !strokes.isEmpty {
        rebuildCompletedStrokesImage()
        inkView.setNeedsDisplay()
      } else if !activeStroke.isEmpty {
        inkView.setNeedsDisplay()
      }
    }
  }

  var guideColor: UIColor = UIColor(white: 0.5, alpha: 0.22) {
    didSet {
      guideLayer.strokeColor = guideColor.cgColor
    }
  }

  var placeholderText: String = "手写区 · 支持连笔/叠写" {
    didSet {
      if placeholderLabel.text != placeholderText {
        placeholderLabel.text = placeholderText
      }
    }
  }

  var placeholderColor: UIColor = .secondaryLabel {
    didSet {
      placeholderLabel.textColor = placeholderColor
    }
  }

  private(set) var strokes: [[CGPoint]] = []
  fileprivate var activeStroke: [CGPoint] = []
  private var activeTimestamps: [TimeInterval] = []
  private var strokeWidthsPerSegment: [[CGFloat]] = []
  fileprivate var activeSegmentWidths: [CGFloat] = []

  fileprivate var completedStrokesImage: UIImage?
  private var lastBoundsSize: CGSize = .zero

  private let guideLayer = CAShapeLayer()
  private let inkView = HandwritingInkView()
  private let placeholderLabel = UILabel()

  override init(frame: CGRect) {
    super.init(frame: frame)
    isMultipleTouchEnabled = false
    clipsToBounds = true
    layer.cornerRadius = 9
    // Keep non-zero alpha surface for iOS 26 out-of-process hit testing.
    backgroundColor = UIColor(white: 0.5, alpha: 0.015)

    guideLayer.fillColor = nil
    guideLayer.lineWidth = 0.8
    guideLayer.lineDashPattern = [4, 4]
    guideLayer.strokeColor = guideColor.cgColor
    layer.addSublayer(guideLayer)

    inkView.owner = self
    inkView.frame = bounds
    inkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    inkView.isUserInteractionEnabled = false
    inkView.backgroundColor = .clear
    inkView.isOpaque = false
    addSubview(inkView)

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

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.size != lastBoundsSize else { return }
    lastBoundsSize = bounds.size
    guideLayer.frame = bounds
    guideLayer.path = makeGuidePath(for: bounds)
    if !strokes.isEmpty {
      rebuildCompletedStrokesImage()
      inkView.setNeedsDisplay()
    } else {
      completedStrokesImage = nil
    }
  }

  func undoLastStroke() -> Bool {
    guard !strokes.isEmpty else { return false }
    strokes.removeLast()
    if !strokeWidthsPerSegment.isEmpty {
      strokeWidthsPerSegment.removeLast()
    }
    placeholderLabel.isHidden = hasVisibleStrokes
    rebuildCompletedStrokesImage()
    inkView.setNeedsDisplay()
    onStrokesChanged?(strokes)
    return true
  }

  func clearStrokes(notify: Bool = false) {
    if strokes.isEmpty && activeStroke.isEmpty && completedStrokesImage == nil {
      placeholderLabel.isHidden = false
      if notify {
        onStrokesChanged?([])
      }
      return
    }
    strokes.removeAll()
    activeStroke.removeAll()
    activeTimestamps.removeAll()
    strokeWidthsPerSegment.removeAll()
    activeSegmentWidths.removeAll()
    completedStrokesImage = nil
    placeholderLabel.isHidden = false
    inkView.setNeedsDisplay()
    if notify {
      onStrokesChanged?([])
    }
  }

  func fadeOutForOverlay() {
    guard !strokes.isEmpty else { return }
    strokes.removeAll()
    strokeWidthsPerSegment.removeAll()
    completedStrokesImage = nil
    placeholderLabel.isHidden = false
    UIView.transition(
      with: inkView,
      duration: 0.14,
      options: [.transitionCrossDissolve, .allowUserInteraction]
    ) {
      self.inkView.setNeedsDisplay()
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
    let pad = baseStrokeWidth * 1.5 + 4
    inkView.setNeedsDisplay(CGRect(x: pt.x - pad, y: pt.y - pad, width: pad * 2, height: pad * 2))
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard let touch = touches.first else { return }
    let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
    let startCount = activeStroke.count
    var addedAny = false
    for ct in coalesced {
      let pt = ct.location(in: self)
      if let prev = activeStroke.last {
        let dx = pt.x - prev.x
        let dy = pt.y - prev.y
        let distSq = dx * dx + dy * dy
        if distSq < 2.25 { continue }
        let dist = sqrt(distSq)
        let dt = max(0.004, ct.timestamp - (activeTimestamps.last ?? ct.timestamp))
        let speed = dist / CGFloat(dt)
        // Gently taper stroke width with fast movement for calligraphic feel.
        let factor = max(0.68, min(1.18, 1.15 - (speed / 2400.0) * 0.45))
        activeSegmentWidths.append(baseStrokeWidth * factor)
      }
      activeStroke.append(pt)
      activeTimestamps.append(ct.timestamp)
      addedAny = true
    }
    guard addedAny else { return }
    let tailStart = max(0, min(startCount - 2, activeStroke.count - 3))
    let dirtyRect = boundingRect(for: activeStroke, from: tailStart, pad: baseStrokeWidth * 1.5 + 4)
    inkView.setNeedsDisplay(dirtyRect)
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    finishActiveStroke()
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    finishActiveStroke()
  }

  private func finishActiveStroke() {
    guard !activeStroke.isEmpty else { return }
    let finishedPts = activeStroke
    let finishedWidths = activeSegmentWidths
    strokes.append(finishedPts)
    strokeWidthsPerSegment.append(finishedWidths)
    appendStrokeToCompletedImage(finishedPts, widths: finishedWidths)
    let dirtyRect = boundingRect(for: finishedPts, from: 0, pad: baseStrokeWidth * 1.5 + 4)
    activeStroke.removeAll(keepingCapacity: true)
    activeTimestamps.removeAll(keepingCapacity: true)
    activeSegmentWidths.removeAll(keepingCapacity: true)
    inkView.setNeedsDisplay(dirtyRect)
    onStrokesChanged?(strokes)
  }

  private func makeGuidePath(for rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let midX = rect.midX
    let midY = rect.midY
    path.move(to: CGPoint(x: 0, y: midY))
    path.addLine(to: CGPoint(x: rect.width, y: midY))
    path.move(to: CGPoint(x: midX, y: 0))
    path.addLine(to: CGPoint(x: midX, y: rect.height))
    path.move(to: .zero)
    path.addLine(to: CGPoint(x: rect.width, y: rect.height))
    path.move(to: CGPoint(x: rect.width, y: 0))
    path.addLine(to: CGPoint(x: 0, y: rect.height))
    return path
  }

  private func boundingRect(for pts: [CGPoint], from startIndex: Int, pad: CGFloat) -> CGRect {
    guard startIndex < pts.count else { return .null }
    var minX = CGFloat.greatestFiniteMagnitude
    var minY = CGFloat.greatestFiniteMagnitude
    var maxX = -CGFloat.greatestFiniteMagnitude
    var maxY = -CGFloat.greatestFiniteMagnitude
    for i in startIndex..<pts.count {
      let p = pts[i]
      if p.x < minX { minX = p.x }
      if p.y < minY { minY = p.y }
      if p.x > maxX { maxX = p.x }
      if p.y > maxY { maxY = p.y }
    }
    return CGRect(
      x: minX - pad,
      y: minY - pad,
      width: (maxX - minX) + pad * 2,
      height: (maxY - minY) + pad * 2
    )
  }

  private func rendererFormat() -> UIGraphicsImageRendererFormat {
    let fmt = UIGraphicsImageRendererFormat.default()
    fmt.opaque = false
    if let scale = window?.screen.scale, scale > 0 {
      fmt.scale = scale
    }
    return fmt
  }

  private func appendStrokeToCompletedImage(_ pts: [CGPoint], widths: [CGFloat]) {
    guard bounds.width > 0 && bounds.height > 0 else { return }
    let prev = completedStrokesImage
    let renderer = UIGraphicsImageRenderer(size: bounds.size, format: rendererFormat())
    completedStrokesImage = renderer.image { ctx in
      prev?.draw(at: .zero)
      drawStroke(pts, widths: widths, in: ctx.cgContext)
    }
  }

  private func rebuildCompletedStrokesImage() {
    guard !strokes.isEmpty, bounds.width > 0, bounds.height > 0 else {
      completedStrokesImage = nil
      return
    }
    let renderer = UIGraphicsImageRenderer(size: bounds.size, format: rendererFormat())
    completedStrokesImage = renderer.image { ctx in
      let cg = ctx.cgContext
      for (idx, pts) in strokes.enumerated() {
        let widths = idx < strokeWidthsPerSegment.count ? strokeWidthsPerSegment[idx] : []
        drawStroke(pts, widths: widths, in: cg)
      }
    }
  }

  fileprivate func drawActiveStroke(in ctx: CGContext, dirtyRect: CGRect) {
    let pts = activeStroke
    let widths = activeSegmentWidths
    guard let first = pts.first else { return }
    ctx.saveGState()
    ctx.setFillColor(inkColor.cgColor)
    ctx.setStrokeColor(inkColor.cgColor)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    if pts.count == 1 {
      let r = baseStrokeWidth * 0.55
      let dotRect = CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2)
      if dotRect.intersects(dirtyRect) {
        ctx.fillEllipse(in: dotRect)
      }
      ctx.restoreGState()
      return
    }

    var prevMid = first
    for i in 1..<pts.count {
      let p0 = pts[i - 1]
      let p1 = pts[i]
      let nextMid = (i == pts.count - 1) ? p1 : CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
      let w = (i - 1 < widths.count) ? widths[i - 1] : baseStrokeWidth
      let pad = w + 2
      let minX = min(prevMid.x, min(p0.x, nextMid.x)) - pad
      let maxX = max(prevMid.x, max(p0.x, nextMid.x)) + pad
      let minY = min(prevMid.y, min(p0.y, nextMid.y)) - pad
      let maxY = max(prevMid.y, max(p0.y, nextMid.y)) + pad
      let segRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
      if segRect.intersects(dirtyRect) {
        ctx.beginPath()
        ctx.move(to: prevMid)
        ctx.addQuadCurve(to: nextMid, control: p0)
        ctx.setLineWidth(w)
        ctx.strokePath()
      }
      prevMid = nextMid
    }
    ctx.restoreGState()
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

private final class HandwritingInkView: UIView {
  weak var owner: HandwritingCanvasView?

  override func draw(_ rect: CGRect) {
    guard let owner, let ctx = UIGraphicsGetCurrentContext() else { return }
    if let cached = owner.completedStrokesImage {
      cached.draw(in: bounds)
    }
    if !owner.activeStroke.isEmpty {
      owner.drawActiveStroke(in: ctx, dirtyRect: rect)
    }
  }
}
