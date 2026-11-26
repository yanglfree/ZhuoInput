#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace zhuo::win {

struct ScreenPointF {
    float x = 0.0f;
    float y = 0.0f;
};

struct ScreenRectF {
    float x = 0.0f;
    float y = 0.0f;
    float width = 0.0f;
    float height = 0.0f;

    float Right() const { return x + width; }
    float Bottom() const { return y + height; }
    bool IsEmpty() const { return width <= 0.5f || height <= 0.5f; }
    bool Contains(float px, float py) const {
        return px >= x && px <= Right() && py >= y && py <= Bottom();
    }
};

enum class SelectionHandle : uint8_t {
    None = 0,
    TopLeft,
    Top,
    TopRight,
    Right,
    BottomRight,
    Bottom,
    BottomLeft,
    Left,
    Inside,
};

enum class AnnotationTool : uint8_t {
    Select = 0,
    Rect,
    Ellipse,
    Arrow,
    Pen,
    Mosaic,
    Text,
};

struct AnnotationItem {
    AnnotationTool tool = AnnotationTool::Rect;
    uint32_t color_rgba = 0xFF3B30FF; // RRGGBBAA
    float stroke_width = 4.0f;
    ScreenRectF bounds{};
    ScreenPointF start{};
    ScreenPointF end{};
    std::vector<ScreenPointF> points;
    std::string text;
};

struct ScreenshotSelection {
    static ScreenRectF Normalize(ScreenPointF a, ScreenPointF b);
    static ScreenRectF ClampToBounds(ScreenRectF rect, ScreenRectF bounds);
    static ScreenRectF MoveClamped(ScreenRectF rect, float dx, float dy, ScreenRectF bounds);
    static SelectionHandle HitTestHandle(ScreenRectF rect, float px, float py, float tolerance = 8.0f);
    static ScreenRectF ResizeByHandle(ScreenRectF rect, SelectionHandle handle, float dx, float dy, ScreenRectF bounds, float min_size = 8.0f);
    static std::string FormatSizeLabel(ScreenRectF rect);
};

class ScreenshotDocument {
public:
    void SetSelection(ScreenRectF rect);
    ScreenRectF Selection() const { return selection_; }
    void ClearSelection();

    void AddAnnotation(AnnotationItem item);
    bool Undo();
    void ClearAnnotations();
    const std::vector<AnnotationItem>& Annotations() const { return annotations_; }
    bool CanUndo() const { return !annotations_.empty(); }

private:
    ScreenRectF selection_{};
    std::vector<AnnotationItem> annotations_{};
};

struct ScreenshotHotkeySpec {
    uint32_t vk = 0x41;       // 'A'
    uint32_t modifiers = 0x3; // MOD_ALT (1) | MOD_CONTROL (2)

    bool operator==(const ScreenshotHotkeySpec& other) const {
        return vk == other.vk && modifiers == other.modifiers;
    }
};

// Win32 MOD_* constants duplicated portably for host tests
inline constexpr uint32_t ZHUO_HOTKEY_MOD_ALT = 0x0001;
inline constexpr uint32_t ZHUO_HOTKEY_MOD_CONTROL = 0x0002;
inline constexpr uint32_t ZHUO_HOTKEY_MOD_SHIFT = 0x0004;
inline constexpr uint32_t ZHUO_HOTKEY_MOD_WIN = 0x0008;

bool ValidateScreenshotHotkey(ScreenshotHotkeySpec spec, std::string* out_error = nullptr);
std::vector<ScreenshotHotkeySpec> GetDefaultScreenshotHotkeyFallbacks();
std::string FormatScreenshotHotkey(ScreenshotHotkeySpec spec);
uint32_t ParseHexRgbColor(const std::string& hex_rgb, uint32_t fallback_rgba = 0xFF3B30FF);
const std::vector<std::string>& ScreenshotInkPaletteHex();

} // namespace zhuo::win
