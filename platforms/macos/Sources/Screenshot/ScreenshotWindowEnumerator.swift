import AppKit
import CoreGraphics

public struct ScreenshotWindowCandidate: Equatable, Sendable {
    /// Screen-local, top-left origin point rectangle.
    public let rect: CGRect
    public let ownerName: String
    public let title: String

    public init(rect: CGRect, ownerName: String, title: String) {
        self.rect = rect
        self.ownerName = ownerName
        self.title = title
    }
}

public enum ScreenshotWindowGeometry {
    /// Converts CoreGraphics global window bounds (top-left origin of the primary display)
    /// into screen-local top-left origin point coordinates.
    public static func localRect(
        cgBounds: CGRect,
        screenFrame: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        let appKitY = primaryScreenHeight - cgBounds.minY - cgBounds.height
        return CGRect(
            x: cgBounds.minX - screenFrame.minX,
            y: screenFrame.maxY - appKitY - cgBounds.height,
            width: cgBounds.width,
            height: cgBounds.height
        )
    }
}

public enum ScreenshotWindowEnumerator {
    private static let excludedOwners: Set<String> = [
        "Window Server", "Dock", "SystemUIServer", "Control Center",
        "Notification Center", "Spotlight", "loginwindow",
    ]

    public static func candidates(for screen: NSScreen, excludingPID: pid_t) -> [ScreenshotWindowCandidate] {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let screenRect = CGRect(origin: .zero, size: screen.frame.size)
        var result: [ScreenshotWindowCandidate] = []

        for info in rawList {
            guard let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0 else {
                continue
            }
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID != excludingPID
            else {
                continue
            }
            guard let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha > 0.01 else {
                continue
            }
            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else {
                continue
            }

            let owner = info[kCGWindowOwnerName as String] as? String ?? ""
            if excludedOwners.contains(owner) { continue }

            let local = ScreenshotWindowGeometry.localRect(
                cgBounds: cgRect,
                screenFrame: screen.frame,
                primaryScreenHeight: primaryHeight
            )
            let clipped = local.intersection(screenRect)
            guard !clipped.isNull, clipped.width >= 40, clipped.height >= 40 else { continue }

            result.append(
                ScreenshotWindowCandidate(
                    rect: clipped,
                    ownerName: owner,
                    title: info[kCGWindowName as String] as? String ?? ""
                )
            )
        }
        return result
    }

    /// Returns the frontmost candidate containing the point.
    public static func candidate(at point: CGPoint, in candidates: [ScreenshotWindowCandidate]) -> ScreenshotWindowCandidate? {
        candidates.first { $0.rect.contains(point) }
    }
}
