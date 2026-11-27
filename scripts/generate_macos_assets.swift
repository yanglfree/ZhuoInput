import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: generate_macos_assets.swift <MenuIcon.pdf> <AppIcon.icns>\n", stderr)
    exit(1)
}

let menuIconPath = CommandLine.arguments[1]
let appIconPath = CommandLine.arguments[2]

func ensureParentDir(_ path: String) throws {
    let url = URL(fileURLWithPath: path).deletingLastPathComponent()
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
}

// MARK: - Brand icon geometry (design canvas: 1024 × 1024, top-left origin)

private let iconCanvasSize: CGFloat = 1024
private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

private func srgb(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: colorSpace,
        components: [CGFloat(r) / 255, CGFloat(g) / 255, CGFloat(b) / 255, a]
    )!
}

private func makeGradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: locations)!
}

func squirclePath(inset: CGFloat = 100, size: CGFloat = 824, radius: CGFloat = 185) -> CGPath {
    let x0 = inset
    let y0 = inset
    let x1 = inset + size
    let y1 = inset + size
    let r = radius
    let path = CGMutablePath()
    path.move(to: CGPoint(x: x0 + r, y: y0))
    path.addLine(to: CGPoint(x: x1 - r, y: y0))
    path.addCurve(
        to: CGPoint(x: x1, y: y0 + r),
        control1: CGPoint(x: x1 - r + 0.55 * r, y: y0),
        control2: CGPoint(x: x1, y: y0 + r - 0.55 * r)
    )
    path.addLine(to: CGPoint(x: x1, y: y1 - r))
    path.addCurve(
        to: CGPoint(x: x1 - r, y: y1),
        control1: CGPoint(x: x1, y: y1 - r + 0.55 * r),
        control2: CGPoint(x: x1 - r + 0.55 * r, y: y1)
    )
    path.addLine(to: CGPoint(x: x0 + r, y: y1))
    path.addCurve(
        to: CGPoint(x: x0, y: y1 - r),
        control1: CGPoint(x: x0 + r - 0.55 * r, y: y1),
        control2: CGPoint(x: x0, y: y1 - r + 0.55 * r)
    )
    path.addLine(to: CGPoint(x: x0, y: y0 + r))
    path.addCurve(
        to: CGPoint(x: x0 + r, y: y0),
        control1: CGPoint(x: x0, y: y0 + r - 0.55 * r),
        control2: CGPoint(x: x0 + r - 0.55 * r, y: y0)
    )
    path.closeSubpath()
    return path
}

/// Normalised silhouette of a classic lightning bolt.
private let boltSilhouette: [(CGFloat, CGFloat)] = [
    (0.60, 0.06), (0.25, 0.555), (0.455, 0.555),
    (0.30, 0.94), (0.765, 0.40), (0.55, 0.40)
]

func lightningBoltPath(
    center: CGPoint,
    width: CGFloat,
    height: CGFloat,
    rotationDegrees: CGFloat
) -> CGPath {
    let radians = rotationDegrees * .pi / 180
    let cosine = cos(radians)
    let sine = sin(radians)
    let path = CGMutablePath()
    for (index, point) in boltSilhouette.enumerated() {
        let x = (point.0 - 0.5) * width
        let y = (point.1 - 0.5) * height
        let rotated = CGPoint(
            x: center.x + x * cosine - y * sine,
            y: center.y + x * sine + y * cosine
        )
        if index == 0 {
            path.move(to: rotated)
        } else {
            path.addLine(to: rotated)
        }
    }
    path.closeSubpath()
    return path
}

/// A geometric "Z" monogram, with the diagonal band derived from the bar width.
func zMonogramPoints(
    x0: CGFloat,
    x1: CGFloat,
    y0: CGFloat,
    y1: CGFloat,
    bar: CGFloat
) -> [CGPoint] {
    let halfDiagonal = (x1 - x0) / 2
    let middleTop = y0 + bar
    let middleBottom = y1 - bar
    return [
        CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0),
        CGPoint(x: x1, y: middleTop), CGPoint(x: x1 - halfDiagonal, y: middleBottom),
        CGPoint(x: x1, y: middleBottom), CGPoint(x: x1, y: y1),
        CGPoint(x: x0, y: y1), CGPoint(x: x0, y: middleBottom),
        CGPoint(x: x1 - halfDiagonal, y: middleTop), CGPoint(x: x0, y: middleTop)
    ]
}

func roundedPolygonPath(_ points: [CGPoint], radius: CGFloat) -> CGPath {
    func unit(_ vector: CGVector) -> CGVector {
        let length = hypot(vector.dx, vector.dy)
        guard length > 0 else { return .zero }
        return CGVector(dx: vector.dx / length, dy: vector.dy / length)
    }
    func offset(_ point: CGPoint, _ direction: CGVector, _ distance: CGFloat) -> CGPoint {
        CGPoint(x: point.x + direction.dx * distance, y: point.y + direction.dy * distance)
    }

    let count = points.count
    let path = CGMutablePath()
    var started = false
    for index in 0..<count {
        let point = points[index]
        let previous = points[(index + count - 1) % count]
        let next = points[(index + 1) % count]
        let incoming = unit(CGVector(dx: previous.x - point.x, dy: previous.y - point.y))
        let outgoing = unit(CGVector(dx: next.x - point.x, dy: next.y - point.y))
        let start = offset(point, incoming, radius)
        let end = offset(point, outgoing, radius)
        if !started {
            path.move(to: start)
            started = true
        } else {
            path.addLine(to: start)
        }
        path.addQuadCurve(to: end, control: point)
    }
    path.closeSubpath()
    return path
}

// MARK: - App icon

func drawBrandAppIcon(in context: CGContext) {
    let squircle = squirclePath()
    context.saveGState()
    context.addPath(squircle)
    context.clip()

    // Deep electric-navy field.
    let background = makeGradient(
        [srgb(0x1D, 0x32, 0x7A), srgb(0x12, 0x21, 0x52), srgb(0x0A, 0x14, 0x34), srgb(0x05, 0x0A, 0x1A)],
        [0, 0.42, 0.76, 1]
    )
    context.drawLinearGradient(
        background,
        start: CGPoint(x: 150, y: 110),
        end: CGPoint(x: 890, y: 930),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Storm glow behind the bolt.
    let glow = makeGradient(
        [srgb(0x4F, 0xC8, 0xFF, 0.30), srgb(0x2E, 0x7B, 0xFF, 0.10), srgb(0x2E, 0x7B, 0xFF, 0)],
        [0, 0.6, 1]
    )
    context.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: 730, y: 530), startRadius: 0,
        endCenter: CGPoint(x: 730, y: 530), endRadius: 440,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Lightning bolt: glow, gradient body, hairline rim.
    let bolt = lightningBoltPath(
        center: CGPoint(x: 750, y: 515),
        width: 330,
        height: 840,
        rotationDegrees: 5
    )
    context.saveGState()
    context.setShadow(offset: .zero, blur: 44, color: srgb(0x4F, 0xC8, 0xFF, 0.55))
    context.setFillColor(srgb(0x4F, 0xC8, 0xFF, 0.5))
    context.addPath(bolt)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(bolt)
    context.clip()
    let boltGradient = makeGradient(
        [srgb(0xE4, 0xFD, 0xFF), srgb(0x7F, 0xE6, 0xFF), srgb(0x46, 0xB8, 0xFF), srgb(0x2F, 0x6B, 0xFF)],
        [0, 0.38, 0.72, 1]
    )
    context.drawLinearGradient(
        boltGradient,
        start: CGPoint(x: 660, y: 110),
        end: CGPoint(x: 870, y: 920),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    context.addPath(bolt)
    context.setStrokeColor(srgb(0xE8, 0xFE, 0xFF, 0.45))
    context.setLineWidth(4)
    context.strokePath()

    // White Z monogram.
    let zPath = roundedPolygonPath(
        zMonogramPoints(x0: 230, x1: 670, y0: 322, y1: 712, bar: 106),
        radius: 10
    )
    context.saveGState()
    context.addPath(zPath)
    context.clip()
    let zGradient = makeGradient(
        [srgb(0xFF, 0xFF, 0xFF), srgb(0xFC, 0xFE, 0xFF), srgb(0xD9, 0xEA, 0xFF)],
        [0, 0.55, 1]
    )
    context.drawLinearGradient(
        zGradient,
        start: CGPoint(x: 512, y: 322),
        end: CGPoint(x: 512, y: 712),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    // Vignette + glassy sheen.
    let vignette = makeGradient(
        [srgb(0, 0, 0, 0), srgb(0, 0, 0, 0.28)],
        [0.62, 1]
    )
    context.drawRadialGradient(
        vignette,
        startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
        endCenter: CGPoint(x: 512, y: 512), endRadius: 580,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    let sheen = makeGradient(
        [srgb(0xFF, 0xFF, 0xFF, 0.16), srgb(0xFF, 0xFF, 0xFF, 0)],
        [0, 1]
    )
    context.drawLinearGradient(
        sheen,
        start: CGPoint(x: 512, y: 100),
        end: CGPoint(x: 512, y: 640),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    context.addPath(squirclePath(inset: 101.5, size: 821, radius: 183))
    context.setStrokeColor(srgb(0xFF, 0xFF, 0xFF, 0.16))
    context.setLineWidth(3)
    context.strokePath()

    context.restoreGState()
}

func renderBrandAppIconPNG(size: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "AssetGen", code: 2)
    }
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx!.cgContext
    let s = CGFloat(size)
    cg.clear(CGRect(x: 0, y: 0, width: s, height: s))
    cg.translateBy(x: 0, y: s)
    cg.scaleBy(x: s / iconCanvasSize, y: -s / iconCanvasSize)
    drawBrandAppIcon(in: cg)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "AssetGen", code: 3)
    }
    try png.write(to: url)
}

// MARK: - Menu bar / input-source glyph (monochrome template)

func generateMenuGlyphPDF(to path: String) throws {
    try ensureParentDir(path)
    var mediaBox = CGRect(x: 0, y: 0, width: 16, height: 16)
    let url = URL(fileURLWithPath: path) as CFURL
    guard let ctx = CGContext(url, mediaBox: &mediaBox, nil) else {
        throw NSError(domain: "AssetGen", code: 1)
    }
    ctx.beginPDFPage(nil)
    // Draw in a top-left origin, like the app-icon canvas.
    ctx.translateBy(x: 0, y: 16)
    ctx.scaleBy(x: 1, y: -1)
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    let glyph = roundedPolygonPath(
        zMonogramPoints(x0: 1.9, x1: 14.1, y0: 2.4, y1: 13.6, bar: 2.7),
        radius: 0.45
    )
    ctx.addPath(glyph)
    ctx.fillPath()
    ctx.endPDFPage()
    ctx.closePDF()
    try normalizeDeterministicPDF(at: path)
    try validateGeneratedPDF(at: path)
}

/// Guard against regressions like the corrupted-xref bug that made the input-menu
/// icon silently disappear: fail the build instead of shipping an unreadable PDF.
func validateGeneratedPDF(at path: String) throws {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let document = CGPDFDocument(url), document.numberOfPages > 0 else {
        throw NSError(
            domain: "AssetGen",
            code: 4,
            userInfo: [NSLocalizedDescriptionKey: "Generated PDF is unreadable: \(path)"]
        )
    }
}


func normalizeDeterministicPDF(at path: String) throws {
    let url = URL(fileURLWithPath: path)
    var data = try Data(contentsOf: url)
    // Preserve exact byte length so PDF cross-reference table (`xref`) offsets stay valid.
    let fixedDate = Data("(D:20260101000000Z00'00')".utf8)
    let fixedId = Data("<00000000000000000000000000000000>".utf8)

    if let str = String(data: data, encoding: .isoLatin1) {
        let fullRange = NSRange(str.startIndex..<str.endIndex, in: str)
        // NOTE: The PDF bytes are decoded as ISO Latin-1, so one UTF-16 code unit
        // is exactly one byte. Use NSRange offsets directly. Measuring with
        // `String.distance` counts extended grapheme clusters, and a CRLF pair in
        // the PDF binary stream counts as a single Character; that offset drift
        // used to corrupt the xref/info dictionary and made the menu icon unreadable.
        if let dateRegex = try? NSRegularExpression(pattern: "\\(D:\\d{14}Z00'00'\\)") {
            for match in dateRegex.matches(in: str, range: fullRange) {
                let start = match.range.location
                let count = match.range.length
                if count == fixedDate.count {
                    data.replaceSubrange(start..<(start + count), with: fixedDate)
                }
            }
        }
        if let idRegex = try? NSRegularExpression(pattern: "<[0-9a-f]{32}>") {
            for match in idRegex.matches(in: str, range: fullRange) {
                let start = match.range.location
                let count = match.range.length
                if count == fixedId.count {
                    data.replaceSubrange(start..<(start + count), with: fixedId)
                }
            }
        }
    }

    try data.write(to: url, options: .atomic)
}

func generateICNS(to icnsPath: String) throws {
    try ensureParentDir(icnsPath)
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ZhuoIcon.iconset")
    try? FileManager.default.removeItem(at: tmpDir)
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let specs: [(String, Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]
    for (name, px) in specs {
        try renderBrandAppIconPNG(size: px, to: tmpDir.appendingPathComponent(name))
    }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    proc.arguments = ["-c", "icns", tmpDir.path, "-o", icnsPath]
    try proc.run()
    proc.waitUntilExit()
    if proc.terminationStatus != 0 {
        throw NSError(domain: "AssetGen", code: Int(proc.terminationStatus))
    }
}

try generateMenuGlyphPDF(to: menuIconPath)
try generateICNS(to: appIconPath)
print("Generated macOS assets: \(menuIconPath), \(appIconPath)")
