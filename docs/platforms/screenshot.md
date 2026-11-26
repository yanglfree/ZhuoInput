# WeChat-style Screenshot (`platforms/macos/Sources/Screenshot`)

## 1. Goal

Add a WeChat-like screenshot workflow to the input method: a global hotkey dims the
screen, lets the user pick a region or a window, annotate it, then copy it to the
clipboard or save it as PNG — without leaving the current app.

The feature is **opt-in** and entirely local:

- no network access, no upload, no telemetry;
- no Accessibility permission (the global hotkey uses Carbon `RegisterEventHotKey`);
- macOS **Screen Recording** is requested only when the user first presses the hotkey,
  because that is the only way the OS exposes screen pixels to an app.

## 2. UX (parity with WeChat)

| Capability | Behaviour |
| :--- | :--- |
| Global hotkey | Default `⌃⌥A`; re-recordable in **偏好设置 → 截图**. |
| Screen dimming | All displays dim to 46 % black; the hovered window / current drag region is shown crisp. |
| Region selection | Drag anywhere; live `宽 × 高` badge; eight resize handles; drag inside to move. |
| Window selection | Hovering a window highlights it; a click without dragging selects the whole window. |
| Annotation tools | Rectangle, ellipse, arrow, pen, mosaic (pixelate), text. |
| Ink | 8 colours (red default), 3 widths (2 / 4 / 7 pt); last choice persisted. |
| Undo | `⌘Z` / toolbar undo, annotation-level. |
| Confirm | `Enter`, double-click inside the selection, or the accent checkmark → copy (default) or save, per **偏好设置 → 截图 → 按 Enter 完成时**. |
| Copy / Save | `⌘C` copies PNG + TIFF; `⌘S` opens `NSSavePanel` (`ZhuoShot_yyyyMMdd_HHmmss.png`). |
| Cancel | `Esc`, toolbar ✕, right-click → 取消截图. |
| Keyboard | `V` select/move, `R` rectangle, `O` ellipse, `A` arrow, `P` pen, `M` mosaic, `T` text; arrows nudge the selection (⇧ = 10 pt); Delete clears annotations. |
| Multi-display | One overlay per display; a selection on one display clears selections on the others. |
| Feedback | System screen-capture sound (toggle) + bottom-centre HUD toast; the previously focused app is re-activated afterwards. |

## 3. Hotkey design

- `ScreenshotShortcut` stores a **Carbon virtual key code** + Carbon modifier mask, so
  the chord is layout-independent and survives input-source switches.
- A shortcut must combine **at least two** modifiers (⌃⌥, ⌘⇧, ⌃⇧, …). Single-modifier
  chords such as ⌘C / ⌘V / ⌘Q would hijack normal typing system-wide and are rejected,
  as are reserved system chords (⇧⌘Q, ⌃⌘Q, ⌥⌘Esc, ⇧⌘3/4/5).
- Display order follows Apple's canonical `⌃⌥⇧⌘` order.
- If the untouched default (`⌃⌥A`) cannot be registered, the coordinator tries
  `⌃⌥S`, `⌃⌥X`, `⌃⇧A`, `⇧⌘X`, `⇧⌘A` and tells the user which one is active. An
  explicitly recorded shortcut is never silently replaced; the warning is surfaced in
  Preferences instead.
- `⌘⇧A` (WeChat's default) is deliberately **not** the default because WeChat itself
  owns it on most Macs; users can still record it if WeChat is not running.

## 4. Pipeline

```
Carbon hotkey ──▶ ScreenshotCoordinator.beginCapture()
                     │  permission preflight (CGPreflightScreenCaptureAccess)
                     │  hide candidate bar + HUD, wait 140 ms
                     ▼
              ScreenCaptureKit (SCScreenshotManager) per NSScreen
                     │  CapturedScreen { CGImage, pointSize, scale, displayID }
                     ▼
              ScreenshotSession ──▶ ScreenshotOverlayController (1 / display)
                     │                   ├─ ScreenshotCanvasView (image, mask, selection, annotations)
                     │                   └─ NSHostingView(ScreenshotToolbarView) (SwiftUI toolbar)
                     ▼
              ScreenshotComposer.compose(captured, selection, annotations, scale)
                     ▼
              NSPasteboard (PNG + TIFF)  or  NSSavePanel → PNG
```

### 4.1 Coordinate systems

- `NSScreen.frame` / window frames: global AppKit points, origin bottom-left.
- Canvas and selection: **screen-local points, top-left origin** (the canvas is
  `isFlipped`). Annotations live in the same space.
- CoreGraphics window bounds: global points, origin top-left of the primary display.
  `ScreenshotWindowGeometry.localRect` performs the conversion (used for window hover).
- Composer: bitmap context of `selection.size × backingScaleFactor`; a translate/scale
  transform maps top-left point space onto the bitmap, so annotations need no per-pixel
  conversion. `respectFlipped: true` + a flipped `NSGraphicsContext` keeps both the
  captured image and text upright (covered by unit tests).

### 4.2 Window levels

The overlay is an `NSPanel` with `.borderless + .nonactivatingPanel`, level
`CGShieldingWindowLevel() + 3`, `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary,
.ignoresCycle]`, so it floats above full-screen apps without creating a Dock presence.
The app is activated only **after** the pixels have been captured, so the overlay can
never appear in its own screenshot.

### 4.3 Rendering

- Captured frame is drawn once; a 46 % black mask is painted over it; the selection (or
  hovered window / drag preview) is re-drawn crisp and clipped.
- Selection chrome: accent border + eight white/accent handles + size badge.
- Mosaic: a 1/14-scale copy of the frame drawn back with
  `NSImageInterpolation.none` inside a clipped, round-capped stroke path.
- Text: inline `NSTextField` at the click point; commits on Enter / focus loss, cancels
  on Esc.

## 5. Permission handling

1. `CGPreflightScreenCaptureAccess()` → granted, continue.
2. Otherwise `CGRequestScreenCaptureAccess()` triggers the system prompt once; an
   `NSAlert` then explains the permission and offers **打开系统设置**
   (`x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture`).
3. After granting, macOS may require restarting the input method; the Preferences tab
   shows the live status plus **重新检查权限**.

ScreenCaptureKit errors (`SCStreamError`) are surfaced in an alert; a denied preflight
never opens the overlay.

## 6. Files

| File | Responsibility |
| :--- | :--- |
| `ScreenshotConfig.swift` | `ScreenshotShortcut`, `ScreenshotAction`, key-name table, fallback list. |
| `ScreenshotGeometry.swift` | `ScreenshotSelection`: normalize / clamp / handles / resize / move / size label. |
| `ScreenshotAnnotation.swift` | `ScreenshotTool`, `ScreenshotColor` palette, annotation drawing, `ScreenshotDocument` undo stack. |
| `ScreenshotComposer.swift` | Crop + scale + flatten annotations into a `CGImage`; mosaic source; PNG/TIFF data. |
| `ScreenshotCaptureService.swift` | Screen Recording permission helpers + ScreenCaptureKit capture. |
| `ScreenshotWindowEnumerator.swift` | On-screen window list and CG→AppKit coordinate conversion. |
| `ScreenshotHotKey.swift` | Carbon global hotkey registration, conflict detection, dispatch. |
| `ScreenshotEditorState.swift` | Tool / colour / width / undo state shared with SwiftUI. |
| `ScreenshotToolbarView.swift` | SwiftUI WeChat-like toolbar. |
| `ScreenshotCanvasView.swift` | Full-screen canvas: drawing, mouse/keyboard, selection, annotations, text editing. |
| `ScreenshotSession.swift` | Overlay window/controller per display, multi-display arbitration, completion. |
| `ScreenshotCoordinator.swift` | Lifecycle, hotkey, permission, capture, clipboard/save, focus restore. |
| `Preferences/ShortcutRecorderView.swift` | AppKit shortcut recorder embedded in SwiftUI. |

## 7. Configuration (`config.json`)

```json
{
  "screenshot_enabled": true,
  "screenshot_shortcut": { "keyCode": 0, "carbonModifiers": 6144 },
  "screenshot_action": "copy_to_clipboard",
  "screenshot_highlight_windows": true,
  "screenshot_play_sound": true,
  "screenshot_ink_color": "FF3B30",
  "screenshot_ink_width": 4
}
```

`carbonModifiers` is the raw Carbon mask (`cmdKey = 256`, `shiftKey = 512`,
`optionKey = 2048`, `controlKey = 4096`), so the default `⌃⌥A` is `6144`.
Missing keys fall back to defaults, keeping older `config.json` files compatible.

## 8. Verification

`platforms/macos/Tests/ScreenshotTests.swift` covers:

- selection normalization, clamping, minimum size, resize/move bounds, handle hit-testing;
- shortcut display/validation/fallback and Carbon registration + conflict detection;
- legacy config decoding and screenshot config round-trip;
- CG→AppKit window coordinate conversion;
- composer orientation (no vertical flip), crop + Retina scaling, annotation rendering,
  PNG encoding;
- canvas drag → selection → annotation → rendered image → double-click primary action →
  undo, driven by synthetic `NSEvent`s.

Manual QA (requires Screen Recording):

1. Press the hotkey on each display; verify dim + crosshair, drag selection, size badge.
2. Hover/click a window; verify whole-window selection.
3. Draw each annotation, change colour/width, undo, move/resize the selection.
4. `Enter` → paste into TextEdit; `⌘S` → PNG opens correctly; `Esc` → nothing copied.
5. Toggle "高亮窗口"/"提示音"/"按 Enter 完成时" in Preferences and re-test.
6. Record a conflicting shortcut (e.g. `⌘⇧A` while WeChat runs) and verify the warning.

## 9. Platform parity (not implemented yet)

- **Windows**：已实现于 `platforms/windows/src/broker/ScreenshotOverlay.cpp` 与 `src/core/ZhuoScreenshotCore.cpp`（`RegisterHotKey` + 冲突自动回退、`BitBlt(CAPTUREBLT)` 虚拟屏懒采集、`EnumWindows` + `DwmGetWindowAttribute` 窗口捕捉、Direct2D 全屏遮罩与 6 种标注、WIC PNG 编码、`CF_DIBV5` + `"PNG"` 剪贴板写入及 `GetSaveFileNameW` 保存，结束后立即释放截图位图）。
- **HarmonyOS NEXT**: IME extensions cannot freely capture the screen; the planned path
  is an explicit user consent flow with `@ohos.screenshot` / `photoAccessHelper` and an
  in-IME overlay, or deferring to the system screenshot tool. Track separately.
- **iOS**: keyboard extensions cannot capture other apps' screens; the feature is
  intentionally out of scope.
