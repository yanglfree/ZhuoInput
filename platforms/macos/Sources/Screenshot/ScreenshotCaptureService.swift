import AppKit
import CoreGraphics
import ScreenCaptureKit

public struct CapturedScreen: @unchecked Sendable {
    public let image: CGImage
    public let pointSize: CGSize
    public let scale: CGFloat
    public let displayID: CGDirectDisplayID
}

public enum ScreenshotCaptureError: LocalizedError {
    case permissionDenied
    case displayNotFound
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "未获得“屏幕录制”权限"
        case .displayNotFound:
            return "找不到对应的显示器"
        case .captureFailed(let message):
            return "截屏失败：\(message)"
        }
    }
}

public enum ScreenshotPermission {
    public static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Triggers the system prompt on first use. Subsequent denials must be fixed in
    /// System Settings → Privacy & Security → Screen Recording.
    @discardableResult
    public static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public static func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        if let url {
            NSWorkspace.shared.open(url)
        }
    }
}

public enum ScreenshotCaptureService {
    @MainActor
    public static func capture(screen: NSScreen) async throws -> CapturedScreen {
        guard let displayID = screen.zhuoDisplayID else {
            throw ScreenshotCaptureError.displayNotFound
        }
        let pointSize = screen.frame.size
        let scale = max(screen.backingScaleFactor, 1)
        return try await capture(displayID: displayID, pointSize: pointSize, scale: scale)
    }

    public static func capture(
        displayID: CGDirectDisplayID,
        pointSize: CGSize,
        scale: CGFloat
    ) async throws -> CapturedScreen {
        guard ScreenshotPermission.isGranted else {
            throw ScreenshotCaptureError.permissionDenied
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenshotCaptureError.captureFailed(error.localizedDescription)
        }

        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenshotCaptureError.displayNotFound
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = SCStreamConfiguration()
        let effectiveScale = max(scale, 1)
        configuration.width = max(1, Int((pointSize.width * effectiveScale).rounded()))
        configuration.height = max(1, Int((pointSize.height * effectiveScale).rounded()))
        configuration.showsCursor = false
        configuration.scalesToFit = false
        configuration.captureResolution = .best

        do {
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )
            return CapturedScreen(
                image: image,
                pointSize: pointSize,
                scale: effectiveScale,
                displayID: displayID
            )
        } catch {
            throw ScreenshotCaptureError.captureFailed(error.localizedDescription)
        }
    }
}

public extension NSScreen {
    var zhuoDisplayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
