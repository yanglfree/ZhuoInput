import Carbon.HIToolbox
import Cocoa
import Darwin
import SwiftUI
import XCTest
@testable import ZhuoInput

@MainActor
final class MockScreenshotDelegate: ScreenshotCanvasDelegate {
    var primaryRequests = 0
    var copyRequests = 0
    var saveRequests = 0
    var cancelRequests = 0

    func screenshotCanvasSelectionDidChange(_ canvas: ScreenshotCanvasView) {}
    func screenshotCanvasRequestPrimary(_ canvas: ScreenshotCanvasView) { primaryRequests += 1 }
    func screenshotCanvasRequestCopy(_ canvas: ScreenshotCanvasView) { copyRequests += 1 }
    func screenshotCanvasRequestSave(_ canvas: ScreenshotCanvasView) { saveRequests += 1 }
    func screenshotCanvasRequestCancel(_ canvas: ScreenshotCanvasView) { cancelRequests += 1 }
}

final class ScreenshotTests: XCTestCase {
    // MARK: - Selection geometry

    func testSelectionNormalizesAndClampsToBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        let reversed = ScreenshotSelection(
            start: CGPoint(x: 100, y: 100),
            current: CGPoint(x: 50, y: 40),
            bounds: bounds
        )
        XCTAssertEqual(reversed.rect, CGRect(x: 50, y: 40, width: 50, height: 60))

        let clipped = ScreenshotSelection(rect: CGRect(x: -20, y: -10, width: 50, height: 50), bounds: bounds)
        XCTAssertEqual(clipped.rect, CGRect(x: 0, y: 0, width: 30, height: 40))
        XCTAssertTrue(clipped.isValid)
    }

    func testSelectionRequiresMinimumSize() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        XCTAssertFalse(ScreenshotSelection(rect: CGRect(x: 10, y: 10, width: 5, height: 5), bounds: bounds).isValid)
        XCTAssertTrue(ScreenshotSelection(rect: CGRect(x: 10, y: 10, width: 12, height: 12), bounds: bounds).isValid)
    }

    func testSelectionResizeAndMoveStayInsideBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        let selection = ScreenshotSelection(rect: CGRect(x: 50, y: 50, width: 100, height: 100), bounds: bounds)

        let resized = selection.resized(handle: .topLeft, to: CGPoint(x: 10, y: 10))
        XCTAssertEqual(resized.rect, CGRect(x: 10, y: 10, width: 140, height: 140))

        let collapsed = selection.resized(handle: .topLeft, to: CGPoint(x: 500, y: 500))
        XCTAssertEqual(collapsed.rect.width, ScreenshotSelection.minSize)
        XCTAssertEqual(collapsed.rect.height, ScreenshotSelection.minSize)

        let moved = selection.moved(by: CGSize(width: 500, height: -500))
        XCTAssertEqual(moved.rect, CGRect(x: 100, y: 0, width: 100, height: 100))
        XCTAssertEqual(moved.rect.maxX, bounds.maxX)
    }

    func testSelectionHandleHitTesting() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        let selection = ScreenshotSelection(rect: CGRect(x: 40, y: 40, width: 120, height: 80), bounds: bounds)

        XCTAssertEqual(selection.hitTestHandle(CGPoint(x: 40, y: 40)), .topLeft)
        XCTAssertEqual(selection.hitTestHandle(CGPoint(x: 160, y: 80)), .right)
        XCTAssertEqual(selection.hitTestHandle(CGPoint(x: 100, y: 120)), .bottom)
        XCTAssertNil(selection.hitTestHandle(CGPoint(x: 100, y: 80)))
        XCTAssertEqual(selection.sizeLabel, "120 × 80")
    }

    // MARK: - Shortcut

    func testDefaultShortcutAndDisplay() {
        let shortcut = ScreenshotShortcut.default
        XCTAssertEqual(shortcut.keyCode, UInt32(kVK_ANSI_A))
        XCTAssertEqual(shortcut.displayString, "⌃⌥A")
        XCTAssertTrue(shortcut.isValid)
        XCTAssertTrue(shortcut.hasStrongModifier)
    }

    func testShortcutFromEventRejectsWeakModifiers() {
        let commandShift = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "A",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_A)
        )
        let shortcut = ScreenshotShortcut(event: commandShift!)
        XCTAssertNotNil(shortcut)
        XCTAssertEqual(shortcut?.displayString, "⇧⌘A")
        XCTAssertEqual(shortcut?.carbonModifiers, UInt32(cmdKey | shiftKey))

        let shiftOnly = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "A",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_A)
        )
        XCTAssertNil(ScreenshotShortcut(event: shiftOnly!))

        let commandOnly = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "c",
            charactersIgnoringModifiers: "c",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_C)
        )
        XCTAssertNil(ScreenshotShortcut(event: commandOnly!), "⌘C must never become a global hotkey")
    }

    func testReservedSystemChordsAreRejected() {
        let logOut = ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_Q), carbonModifiers: UInt32(cmdKey | shiftKey))
        XCTAssertTrue(logOut.isReserved)
        XCTAssertFalse(logOut.isValid)

        let singleModifier = ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_C), carbonModifiers: UInt32(cmdKey))
        XCTAssertFalse(singleModifier.isValid)

        let safe = ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(controlKey | optionKey))
        XCTAssertTrue(safe.isValid)
    }

    func testFallbackCandidatesExcludePrimary() {
        let candidates = ScreenshotShortcut.fallbackCandidates(excluding: .default)
        XCTAssertFalse(candidates.isEmpty)
        XCTAssertFalse(candidates.contains(.default))
    }

    // MARK: - Config

    func testConfigDecodesLegacyJSONWithScreenshotDefaults() throws {
        let json = #"{"page_size":9,"pinyin_schema":"xiaohe"}"#.data(using: .utf8)!
        let config = try JSONDecoder().decode(ZhuoAppConfig.self, from: json)
        XCTAssertEqual(config.page_size, 9)
        XCTAssertTrue(config.screenshot_enabled)
        XCTAssertEqual(config.screenshot_shortcut, .default)
        XCTAssertEqual(config.screenshot_action, .copyToClipboard)
        XCTAssertEqual(config.screenshot_ink_color, "FF3B30")
    }

    func testConfigRoundTripsScreenshotSettings() throws {
        var config = ZhuoAppConfig()
        config.screenshot_enabled = false
        config.screenshot_shortcut = ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_X), carbonModifiers: UInt32(cmdKey | shiftKey))
        config.screenshot_action = .saveToFile
        config.screenshot_ink_width = 7

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(ZhuoAppConfig.self, from: data)
        XCTAssertEqual(decoded, config)
    }

    @MainActor
    func testCarbonGlobalHotKeyRegistersAndDetectsConflicts() {
        let chord = ScreenshotShortcut(
            keyCode: UInt32(kVK_F12),
            carbonModifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey)
        )
        let first = ScreenshotHotKey.register(chord) {}
        XCTAssertNotNil(first, "Carbon RegisterEventHotKey should accept a free chord")
        let duplicate = ScreenshotHotKey.register(chord) {}
        XCTAssertNil(duplicate, "A chord already owned by this process must not register twice")
        first?.unregister()

        let reacquired = ScreenshotHotKey.register(chord) {}
        XCTAssertNotNil(reacquired, "The chord must be reusable after unregistering")
        reacquired?.unregister()
    }

    // MARK: - Window geometry

    func testWindowBoundsConvertToScreenLocalCoordinates() {
        let primaryHeight: CGFloat = 900
        let primaryScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)

        let onPrimary = ScreenshotWindowGeometry.localRect(
            cgBounds: CGRect(x: 100, y: 50, width: 200, height: 100),
            screenFrame: primaryScreen,
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(onPrimary, CGRect(x: 100, y: 50, width: 200, height: 100))

        let secondaryScreen = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let onSecondary = ScreenshotWindowGeometry.localRect(
            cgBounds: CGRect(x: 1540, y: 100, width: 300, height: 200),
            screenFrame: secondaryScreen,
            primaryScreenHeight: primaryHeight
        )
        XCTAssertEqual(onSecondary, CGRect(x: 100, y: 280, width: 300, height: 200))
    }

    // MARK: - Annotation document

    func testDocumentUndoAndRenderableFiltering() {
        let document = ScreenshotDocument()
        let color = ScreenshotColor.red

        document.add(ScreenshotAnnotation(tool: .rectangle, points: [.zero], color: color, lineWidth: 4))
        XCTAssertTrue(document.annotations.isEmpty)

        document.add(ScreenshotAnnotation(
            tool: .rectangle,
            points: [CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 40)],
            color: color,
            lineWidth: 4
        ))
        XCTAssertEqual(document.annotations.count, 1)
        XCTAssertTrue(document.canUndo)
        XCTAssertTrue(document.undo())
        XCTAssertFalse(document.canUndo)

        document.add(ScreenshotAnnotation(
            tool: .text,
            points: [CGPoint(x: 5, y: 5)],
            color: color,
            lineWidth: 4,
            text: "卓"
        ))
        XCTAssertEqual(document.annotations.count, 1)
        document.removeAll()
        XCTAssertTrue(document.annotations.isEmpty)
    }

    // MARK: - Composer

    func testComposerPreservesOrientation() throws {
        let source = try XCTUnwrap(makeTwoToneImage(width: 40, height: 40))
        let output = try XCTUnwrap(ScreenshotComposer.compose(
            captured: source,
            screenSize: CGSize(width: 40, height: 40),
            selection: CGRect(x: 0, y: 0, width: 40, height: 40),
            annotations: [],
            scale: 1
        ))

        XCTAssertEqual(output.width, 40)
        XCTAssertEqual(output.height, 40)

        let top = try pixel(of: output, x: 20, y: 4)
        XCTAssertGreaterThan(top.red, 200, "Top half must stay red (image is not vertically flipped)")
        XCTAssertLessThan(top.blue, 60)

        let bottom = try pixel(of: output, x: 20, y: 35)
        XCTAssertGreaterThan(bottom.blue, 200)
        XCTAssertLessThan(bottom.red, 60)
    }

    func testComposerCropsAndScalesSelection() throws {
        let source = try XCTUnwrap(makeTwoToneImage(width: 40, height: 40))
        let output = try XCTUnwrap(ScreenshotComposer.compose(
            captured: source,
            screenSize: CGSize(width: 40, height: 40),
            selection: CGRect(x: 10, y: 10, width: 20, height: 20),
            annotations: [],
            scale: 2
        ))

        XCTAssertEqual(output.width, 40)
        XCTAssertEqual(output.height, 40)

        // Output y=2 maps to source y=11 (red), output y=30 maps to source y=25 (blue).
        let top = try pixel(of: output, x: 20, y: 2)
        XCTAssertGreaterThan(top.red, 200)

        let bottom = try pixel(of: output, x: 20, y: 30)
        XCTAssertGreaterThan(bottom.blue, 200)
    }

    func testComposerDrawsRectangleAnnotation() throws {
        let source = try XCTUnwrap(makeSolidImage(width: 100, height: 100, red: 1, green: 1, blue: 1))
        let annotation = ScreenshotAnnotation(
            tool: .rectangle,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 60, y: 60)],
            color: .red,
            lineWidth: 6
        )
        let output = try XCTUnwrap(ScreenshotComposer.compose(
            captured: source,
            screenSize: CGSize(width: 100, height: 100),
            selection: CGRect(x: 0, y: 0, width: 100, height: 100),
            annotations: [annotation],
            scale: 1
        ))

        let border = try pixel(of: output, x: 20, y: 40)
        XCTAssertGreaterThan(border.red, 200)
        XCTAssertLessThan(border.green, 90)

        let interior = try pixel(of: output, x: 40, y: 40)
        XCTAssertGreaterThan(interior.red, 220)
        XCTAssertGreaterThan(interior.green, 220)
        XCTAssertGreaterThan(interior.blue, 220)
    }

    func testComposerEmitsPNGData() throws {
        let source = try XCTUnwrap(makeSolidImage(width: 20, height: 20, red: 0.2, green: 0.4, blue: 0.6))
        let output = try XCTUnwrap(ScreenshotComposer.compose(
            captured: source,
            screenSize: CGSize(width: 20, height: 20),
            selection: CGRect(x: 2, y: 2, width: 10, height: 10),
            annotations: [],
            scale: 1
        ))
        let png = try XCTUnwrap(ScreenshotComposer.pngData(from: output))
        XCTAssertGreaterThan(png.count, 8)
    }

    func testMosaicPreservesOrientation() throws {
        let source = try XCTUnwrap(makeTwoToneImage(width: 40, height: 40))
        let annotation = ScreenshotAnnotation(
            tool: .mosaic,
            points: [CGPoint(x: 5, y: 20), CGPoint(x: 35, y: 20)],
            color: .red,
            lineWidth: 4
        )
        let output = try XCTUnwrap(ScreenshotComposer.compose(
            captured: source,
            screenSize: CGSize(width: 40, height: 40),
            selection: CGRect(x: 0, y: 0, width: 40, height: 40),
            annotations: [annotation],
            scale: 1
        ))

        let top = try pixel(of: output, x: 20, y: 12)
        XCTAssertGreaterThan(top.red, 180, "Mosaic must sample the same orientation as the screenshot")
        XCTAssertLessThan(top.blue, 80)

        let bottom = try pixel(of: output, x: 20, y: 28)
        XCTAssertGreaterThan(bottom.blue, 180)
        XCTAssertLessThan(bottom.red, 80)
    }

    @MainActor
    func testToolbarHasIntrinsicSize() {
        let state = ScreenshotEditorState()
        let hosting = NSHostingView(
            rootView: ScreenshotToolbarView(state: state, actions: ScreenshotToolbarActions())
        )
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(hosting.fittingSize.width, 300)
        XCTAssertGreaterThan(hosting.fittingSize.height, 20)
    }

    @MainActor
    func testOverlayWindowAndToolbarLayout() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let source = try XCTUnwrap(makeSolidImage(width: 64, height: 64, red: 0.9, green: 0.9, blue: 0.9))
        let captured = CapturedScreen(
            image: source,
            pointSize: screen.frame.size,
            scale: 1,
            displayID: screen.zhuoDisplayID ?? 0
        )
        let controller = ScreenshotOverlayController(
            screen: screen,
            captured: captured,
            config: ZhuoAppConfig(),
            onInkChange: { _, _ in }
        )
        defer { controller.close() }

        XCTAssertEqual(controller.overlayWindow.level.rawValue, Int(CGShieldingWindowLevel()) + 3)
        XCTAssertTrue(controller.overlayWindow.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertTrue(controller.overlayWindow.canBecomeKey)

        let canvas = controller.canvasView
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, canvasPoint: CGPoint(x: 120, y: 120), in: canvas))
        canvas.mouseDragged(with: mouseEvent(.leftMouseDragged, canvasPoint: CGPoint(x: 520, y: 420), in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, canvasPoint: CGPoint(x: 520, y: 420), in: canvas))

        controller.layoutToolbarForTesting()
        let toolbar = try XCTUnwrap(controller.toolbarView)
        XCTAssertFalse(toolbar.isHidden)
        XCTAssertGreaterThan(toolbar.frame.width, 300)
        XCTAssertGreaterThan(toolbar.frame.height, 20)
        XCTAssertTrue(controller.overlayWindow.contentView!.bounds.contains(toolbar.frame))
    }

    // MARK: - Canvas interaction

    @MainActor
    func testCanvasDragSelectionAnnotationAndPrimaryAction() throws {
        let source = try XCTUnwrap(makeSolidImage(width: 200, height: 200, red: 1, green: 1, blue: 1))
        let captured = CapturedScreen(
            image: source,
            pointSize: CGSize(width: 200, height: 200),
            scale: 1,
            displayID: 0
        )
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let state = ScreenshotEditorState()
        let canvas = ScreenshotCanvasView(screen: screen, captured: captured, state: state, highlightWindows: false)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas
        let delegate = MockScreenshotDelegate()
        canvas.delegate = delegate

        canvas.mouseDown(with: mouseEvent(.leftMouseDown, canvasPoint: CGPoint(x: 20, y: 20), in: canvas))
        canvas.mouseDragged(with: mouseEvent(.leftMouseDragged, canvasPoint: CGPoint(x: 120, y: 100), in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, canvasPoint: CGPoint(x: 120, y: 100), in: canvas))

        let selection = try XCTUnwrap(canvas.selectionRect)
        XCTAssertEqual(selection.origin.x, 20, accuracy: 0.5)
        XCTAssertEqual(selection.origin.y, 20, accuracy: 0.5)
        XCTAssertEqual(selection.width, 100, accuracy: 0.5)
        XCTAssertEqual(selection.height, 80, accuracy: 0.5)
        XCTAssertTrue(state.hasSelection)

        canvas.setTool(.rectangle)
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, canvasPoint: CGPoint(x: 40, y: 40), in: canvas))
        canvas.mouseDragged(with: mouseEvent(.leftMouseDragged, canvasPoint: CGPoint(x: 90, y: 80), in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, canvasPoint: CGPoint(x: 90, y: 80), in: canvas))
        XCTAssertEqual(canvas.document.annotations.count, 1)

        let rendered = try XCTUnwrap(canvas.renderedImage())
        XCTAssertEqual(rendered.width, 100)
        XCTAssertEqual(rendered.height, 80)

        canvas.mouseDown(with: mouseEvent(.leftMouseDown, canvasPoint: CGPoint(x: 60, y: 60), in: canvas, clickCount: 2))
        XCTAssertEqual(delegate.primaryRequests, 1)

        canvas.performUndo()
        XCTAssertTrue(canvas.document.annotations.isEmpty)
    }

    @MainActor
    private func mouseEvent(
        _ type: NSEvent.EventType,
        canvasPoint: CGPoint,
        in view: NSView,
        clickCount: Int = 1
    ) -> NSEvent {
        let windowPoint = view.convert(canvasPoint, to: nil)
        return NSEvent.mouseEvent(
            with: type,
            location: windowPoint,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0,
            context: nil,
            eventNumber: 0,
            clickCount: clickCount,
            pressure: 1
        )!
    }

    // MARK: - Helpers

    private struct RGBA {
        let red: Int
        let green: Int
        let blue: Int
        let alpha: Int
    }

    private func pixel(of image: CGImage, x: Int, y: Int) throws -> RGBA {
        let cropped = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return RGBA(red: Int(bytes[0]), green: Int(bytes[1]), blue: Int(bytes[2]), alpha: Int(bytes[3]))
    }

    private func makeTwoToneImage(width: Int, height: Int) -> CGImage? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                if y < height / 2 {
                    pixels[index] = 255
                    pixels[index + 1] = 0
                    pixels[index + 2] = 0
                } else {
                    pixels[index] = 0
                    pixels[index + 1] = 0
                    pixels[index + 2] = 255
                }
                pixels[index + 3] = 255
            }
        }
        return makeImage(width: width, height: height, pixels: pixels)
    }

    private func makeSolidImage(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = UInt8(red * 255)
            pixels[index + 1] = UInt8(green * 255)
            pixels[index + 2] = UInt8(blue * 255)
            pixels[index + 3] = 255
        }
        return makeImage(width: width, height: height, pixels: pixels)
    }

    private func makeImage(width: Int, height: Int, pixels: [UInt8]) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private func currentFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : 0
    }

    @MainActor
    func testLazyPermissionCheckDefersUntilCaptureOrSettings() {
        let coordinator = ScreenshotCoordinator.shared
        // Stop cleanly if previously started in process
        coordinator.stop()
        XCTAssertFalse(coordinator.hasCheckedPermission)
        XCTAssertFalse(coordinator.permissionGranted)

        // Saving unrelated config updates must not probe TCC screen capture access
        ZhuoEngineBridge.shared.preferences?.saveAndSyncConfig()
        XCTAssertFalse(coordinator.hasCheckedPermission)

        // Explicit refresh (as invoked on Settings open or hotkey capture) updates the flag
        coordinator.refreshPermission()
        XCTAssertTrue(coordinator.hasCheckedPermission)
    }

    @MainActor
    func testFiveKOverlaySingleAndRepeatedLifecycleReclaimsMemoryAndIsolatesKeys() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("No NSScreen available in headless test environment")
        }

        // Allocate the 5K test bitmap once outside the measured session window so the test helper's
        // pixel buffer itself doesn't skew session retention measurements, and warm CA once.
        guard let img5k = makeSolidImage(width: 5120, height: 2880, red: 0.15, green: 0.25, blue: 0.35) else {
            XCTFail("Failed to allocate 5K CGImage")
            return
        }
        autoreleasepool {
            let cap = CapturedScreen(
                image: img5k,
                pointSize: screen.frame.size,
                scale: 2.0,
                displayID: screen.zhuoDisplayID ?? CGMainDisplayID()
            )
            let warm = ScreenshotSession(
                captures: [(screen, cap)],
                config: ZhuoAppConfig(),
                onInkChange: { _, _ in },
                completion: { _ in }
            )
            warm.show()
            warm.finish(.cancelled)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let baselineBytes = currentFootprintBytes()

        // 1x 5K capture canvas interaction + Esc key isolation + release
        autoreleasepool {
            let cap = CapturedScreen(
                image: img5k,
                pointSize: screen.frame.size,
                scale: 2.0,
                displayID: screen.zhuoDisplayID ?? CGMainDisplayID()
            )
            let delegate = MockScreenshotDelegate()
            let canvas = ScreenshotCanvasView(
                screen: screen,
                captured: cap,
                state: ScreenshotEditorState(),
                highlightWindows: false
            )
            canvas.delegate = delegate
            if let esc = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}",
                isARepeat: false,
                keyCode: UInt16(kVK_Escape)
            ) {
                canvas.keyDown(with: esc)
            }
            XCTAssertEqual(delegate.cancelRequests, 1)
            canvas.releaseResources()
            XCTAssertNil(canvas.captured)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let afterSingleBytes = currentFootprintBytes()
        let deltaSingleMB = Double(Int64(afterSingleBytes) - Int64(baselineBytes)) / (1024.0 * 1024.0)
        XCTAssertLessThan(deltaSingleMB, 10.0, "1x 5K canvas lifecycle retained \(deltaSingleMB) MB")

        // 10x repeated 5K ScreenshotSession open/close cycles
        for _ in 0..<10 {
            autoreleasepool {
                let cap = CapturedScreen(
                    image: img5k,
                    pointSize: screen.frame.size,
                    scale: 2.0,
                    displayID: screen.zhuoDisplayID ?? CGMainDisplayID()
                )
                let sess = ScreenshotSession(
                    captures: [(screen, cap)],
                    config: ZhuoAppConfig(),
                    onInkChange: { _, _ in },
                    completion: { _ in }
                )
                sess.show()
                sess.finish(.cancelled)
            }
        }

        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let afterBytes = currentFootprintBytes()
        let deltaMB = Double(Int64(afterBytes) - Int64(baselineBytes)) / (1024.0 * 1024.0)
        XCTAssertLessThan(
            deltaMB,
            10.0,
            "10x 5K screenshot session lifecycle retained \(deltaMB) MB above baseline (target < +10 MB)"
        )
    }
}
