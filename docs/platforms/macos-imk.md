# macOS Client Architecture (`InputMethodKit`)

## 1. Bundle & Lifecycle
- **Bundle ID**: `com.youdroid.inputmethod.zhuo`
- **Installation Path**: `~/Library/Input Methods/ZhuoInput.app` (user-space only; never touches `/Library/Input Methods/SogouInput.app`)
- **Info.plist Keys**:
  - `InputMethodConnectionName`: `com.youdroid.inputmethod.zhuo_Connection`
  - `InputMethodServerControllerClass`: `ZhuoInputController`
  - `InputMethodServerDelegateClass`: `ZhuoInputController`
  - `LSUIElement`: `true` (background agent without Dock icon, while still allowing focusable SwiftUI Settings window and non-activating candidate `NSPanel`)
  - `ComponentInputModeDict`: registers `com.youdroid.inputmethod.zhuo.pinyin` with monochrome template `MenuIcon.pdf`.

## 2. Single-Process Architecture
macOS runs an `IMKServer` XPC/Mach service inside `ZhuoInput.app`. We statically link `libzhuo_ffi.a` directly into the app executable:
- `AppDelegate` creates one `ZhuoEngineBridge` instance mapping `Contents/Resources/system.zdict` via `mmap` and reading/writing `~/Library/Application Support/ZhuoInput/` (`config.json`, `user_lexicon.*`, `custom_phrases.tsv`).
- Each client app context gets a lightweight `ZhuoSession*` inside `ZhuoInputController` (keyed by client bundle ID on `activateServer`).

## 3. Critical macOS IME Details
1. **Bare `Shift` Detection**: `IMKInputController.recognizedEvents(_:)` must include `.flagsChanged` alongside `.keyDown`. The Rust `InputSession` tracks `shift_down` + `other_key_pressed_while_shift_down` so `Shift` down -> `Shift` up toggles `中`/`英`, whereas `Shift + A` produces uppercase `A`.
2. **UTF-16 Caret Alignment**: `IMKTextInput.setMarkedText(_:selectionRange:replacementRange:)` expects UTF-16 offsets. `ZhuoKeyResult.preedit_caret_utf16` guarantees exact cursor placement even with CJK locked segments + ASCII pinyin.
3. **Non-Activating Candidate & HUD Panels**: `NSPanel` configured with `.nonactivatingPanel`, `.borderless`, level `CGShieldingWindowLevel() + 1`, `.canJoinAllSpaces`, `.fullScreenAuxiliary` so it floats smoothly over full-screen apps (Xcode, Terminal, Safari) without stealing key focus.
4. **Multi-Monitor Caret Positioning**: `client.attributes(forCharacterIndex:lineHeightRectangle:)` returns global screen coordinates; panel positioning clamps horizontally/vertically against the enclosing `NSScreen.visibleFrame` and flips above the caret when near the bottom edge.

## 4. WeChat-style Screenshot
- **Entry points**: Carbon global hotkey (default `⌃⌥A`, re-recordable) and the IME menu item `截图`. `ScreenshotCoordinator` is started from `AppDelegate` after `ZhuoEngineBridge` and stopped on termination; it is skipped under XCTest.
- **Capture**: `ScreenCaptureKit` `SCScreenshotManager` per `NSScreen`, after hiding the candidate bar/HUD and a 140 ms settle delay. The app is activated only after all displays are captured, so the overlay can never capture itself.
- **Overlay**: one borderless non-activating `NSPanel` per display at `CGShieldingWindowLevel() + 3`, hosting `ScreenshotCanvasView` (dim mask, selection chrome, annotations, inline text editor) plus a SwiftUI `ScreenshotToolbarView`.
- **Output**: `ScreenshotComposer` flattens the selected region and annotations at Retina scale into a `CGImage`; copied as PNG + TIFF, or saved through `NSSavePanel`; the previously focused app is re-activated afterwards.
- **Permissions**: `CGPreflightScreenCaptureAccess` / `CGRequestScreenCaptureAccess` with a System Settings deep link; no Accessibility permission is used. See `docs/platforms/screenshot.md` for the full design, tests and platform-parity notes.
