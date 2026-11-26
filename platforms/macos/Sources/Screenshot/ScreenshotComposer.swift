import AppKit
import CoreGraphics

/// Flattens the captured screen, the selected region and all annotations into one bitmap.
enum ScreenshotComposer {
    static func compose(
        captured: CGImage,
        screenSize: CGSize,
        selection: CGRect,
        annotations: [ScreenshotAnnotation],
        scale: CGFloat,
        pixelated: NSImage? = nil
    ) -> CGImage? {
        let screenBounds = CGRect(origin: .zero, size: screenSize)
        let clamped = selection.standardized.intersection(screenBounds)
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1 else { return nil }

        let effectiveScale = max(scale, 1)
        let pixelWidth = max(1, Int((clamped.width * effectiveScale).rounded(.up)))
        let pixelHeight = max(1, Int((clamped.height * effectiveScale).rounded(.up)))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        guard let baseContext = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let cg = baseContext.cgContext
        let flippedContext = NSGraphicsContext(cgContext: cg, flipped: true)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flippedContext

        // Map the context's user space to screen-local, top-left origin points so that
        // annotations (which live in view coordinates) can be drawn without conversion.
        cg.interpolationQuality = .high
        cg.translateBy(x: 0, y: CGFloat(pixelHeight))
        cg.scaleBy(x: effectiveScale, y: -effectiveScale)
        cg.translateBy(x: -clamped.minX, y: -clamped.minY)

        let screenImage = NSImage(cgImage: captured, size: screenSize)
        screenImage.draw(
            in: screenBounds,
            from: .zero,
            operation: .copy,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )

        let mosaicSource = pixelated ?? pixelatedImage(from: captured, pointSize: screenSize)
        for annotation in annotations {
            annotation.draw(in: screenBounds, pixelated: mosaicSource)
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    /// A heavily downscaled copy of the screenshot. When drawn back at full size with
    /// nearest-neighbour interpolation it produces the classic WeChat mosaic blocks.
    static func pixelatedImage(from image: CGImage, pointSize: CGSize, factor: CGFloat = 14) -> NSImage? {
        let safeFactor = max(factor, 2)
        let width = max(1, Int((CGFloat(image.width) / safeFactor).rounded()))
        let height = max(1, Int((CGFloat(image.height) / safeFactor).rounded()))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let downscaled = context.makeImage() else { return nil }
        return NSImage(cgImage: downscaled, size: pointSize)
    }

    static func pngData(from image: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:])
    }

    static func tiffData(from image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).tiffRepresentation
    }
}
