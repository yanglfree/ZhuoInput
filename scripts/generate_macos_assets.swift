import AppKit
import CoreGraphics
import CoreText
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

func generateMenuIconPDF(to path: String) throws {
    try ensureParentDir(path)
    var mediaBox = CGRect(x: 0, y: 0, width: 16, height: 16)
    let url = URL(fileURLWithPath: path) as CFURL
    guard let ctx = CGContext(url, mediaBox: &mediaBox, nil) else {
        throw NSError(domain: "AssetGen", code: 1)
    }

    ctx.beginPDFPage(nil)
    ctx.setFillColor(CGColor(gray: 0.0, alpha: 1.0))

    // Rounded badge border
    let rounded = CGPath(
        roundedRect: CGRect(x: 1.25, y: 1.25, width: 13.5, height: 13.5),
        cornerWidth: 3.0,
        cornerHeight: 3.0,
        transform: nil
    )
    ctx.setLineWidth(1.2)
    ctx.setStrokeColor(CGColor(gray: 0.0, alpha: 1.0))
    ctx.addPath(rounded)
    ctx.strokePath()

    // Draw crisp "卓" glyph centered
    let font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, 9.6, nil)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.black
    ]
    let attrStr = NSAttributedString(string: "卓", attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr)
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    let tx = (16.0 - bounds.width) / 2.0 - bounds.origin.x
    let ty = (16.0 - bounds.height) / 2.0 - bounds.origin.y
    ctx.textPosition = CGPoint(x: tx, y: ty)
    CTLineDraw(line, ctx)

    ctx.endPDFPage()
    ctx.closePDF()

    try normalizeDeterministicPDF(at: path)
}

func normalizeDeterministicPDF(at path: String) throws {
    let url = URL(fileURLWithPath: path)
    var data = try Data(contentsOf: url)
    // Preserve exact byte length so PDF cross-reference table (`xref`) offsets stay valid.
    let fixedDate = Data("(D:20260101000000Z00'00')".utf8)
    let fixedId = Data("<00000000000000000000000000000000>".utf8)

    if let str = String(data: data, encoding: .isoLatin1) {
        let fullRange = NSRange(str.startIndex..<str.endIndex, in: str)
        if let dateRegex = try? NSRegularExpression(pattern: "\\(D:\\d{14}Z00'00'\\)") {
            for match in dateRegex.matches(in: str, range: fullRange) {
                if let range = Range(match.range, in: str) {
                    let start = str.distance(from: str.startIndex, to: range.lowerBound)
                    let count = str.distance(from: range.lowerBound, to: range.upperBound)
                    if count == fixedDate.count {
                        data.replaceSubrange(start..<(start + count), with: fixedDate)
                    }
                }
            }
        }
        if let idRegex = try? NSRegularExpression(pattern: "<[0-9a-f]{32}>") {
            for match in idRegex.matches(in: str, range: fullRange) {
                if let range = Range(match.range, in: str) {
                    let start = str.distance(from: str.startIndex, to: range.lowerBound)
                    let count = str.distance(from: range.lowerBound, to: range.upperBound)
                    if count == fixedId.count {
                        data.replaceSubrange(start..<(start + count), with: fixedId)
                    }
                }
            }
        }
    }

    try data.write(to: url, options: .atomic)
}

func renderAppIconPNG(size: Int, to url: URL) throws {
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
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = s * 0.22
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    cg.saveGState()
    cg.addPath(path)
    cg.clip()
    let colors = [
        CGColor(red: 0.11, green: 0.45, blue: 0.96, alpha: 1.0),
        CGColor(red: 0.05, green: 0.26, blue: 0.72, alpha: 1.0)
    ] as CFArray
    let space = CGColorSpaceCreateDeviceRGB()
    if let grad = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
    }
    cg.restoreGState()

    // Subtle inner highlight
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
    cg.setLineWidth(max(1.0, s * 0.015))
    cg.addPath(path)
    cg.strokePath()

    // Centered "卓"
    let fontSize = s * 0.54
    let font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, fontSize, nil)
    let attrStr = NSAttributedString(
        string: "卓",
        attributes: [
            .font: font,
            .foregroundColor: NSColor.white
        ]
    )
    let line = CTLineCreateWithAttributedString(attrStr)
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    let tx = (s - bounds.width) / 2.0 - bounds.origin.x
    let ty = (s - bounds.height) / 2.0 - bounds.origin.y
    cg.textPosition = CGPoint(x: tx, y: ty)
    CTLineDraw(line, cg)

    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "AssetGen", code: 3)
    }
    try png.write(to: url)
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
        try renderAppIconPNG(size: px, to: tmpDir.appendingPathComponent(name))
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

try generateMenuIconPDF(to: menuIconPath)
try generateICNS(to: appIconPath)
print("Generated macOS assets: \(menuIconPath), \(appIconPath)")
