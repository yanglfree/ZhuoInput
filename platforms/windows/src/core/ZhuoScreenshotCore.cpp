#include "ZhuoScreenshotCore.h"

#include <algorithm>
#include <cmath>
#include <cstdio>

namespace zhuo::win {

ScreenRectF ScreenshotSelection::Normalize(ScreenPointF a, ScreenPointF b) {
    const float x = std::min(a.x, b.x);
    const float y = std::min(a.y, b.y);
    const float w = std::abs(b.x - a.x);
    const float h = std::abs(b.y - a.y);
    return ScreenRectF{x, y, w, h};
}

ScreenRectF ScreenshotSelection::ClampToBounds(ScreenRectF rect, ScreenRectF bounds) {
    float x = std::max(bounds.x, rect.x);
    float y = std::max(bounds.y, rect.y);
    float r = std::min(bounds.Right(), rect.Right());
    float b = std::min(bounds.Bottom(), rect.Bottom());
    return ScreenRectF{x, y, std::max(0.0f, r - x), std::max(0.0f, b - y)};
}

ScreenRectF ScreenshotSelection::MoveClamped(ScreenRectF rect, float dx, float dy, ScreenRectF bounds) {
    float x = rect.x + dx;
    float y = rect.y + dy;
    x = std::clamp(x, bounds.x, std::max(bounds.x, bounds.Right() - rect.width));
    y = std::clamp(y, bounds.y, std::max(bounds.y, bounds.Bottom() - rect.height));
    return ScreenRectF{x, y, rect.width, rect.height};
}

SelectionHandle ScreenshotSelection::HitTestHandle(ScreenRectF rect, float px, float py, float tolerance) {
    if (rect.IsEmpty()) return SelectionHandle::None;
    const float mx = rect.x + rect.width * 0.5f;
    const float my = rect.y + rect.height * 0.5f;
    const float rx = rect.Right();
    const float by = rect.Bottom();

    auto near_pt = [tolerance, px, py](float tx, float ty) {
        return std::abs(px - tx) <= tolerance && std::abs(py - ty) <= tolerance;
    };

    if (near_pt(rect.x, rect.y)) return SelectionHandle::TopLeft;
    if (near_pt(mx, rect.y)) return SelectionHandle::Top;
    if (near_pt(rx, rect.y)) return SelectionHandle::TopRight;
    if (near_pt(rx, my)) return SelectionHandle::Right;
    if (near_pt(rx, by)) return SelectionHandle::BottomRight;
    if (near_pt(mx, by)) return SelectionHandle::Bottom;
    if (near_pt(rect.x, by)) return SelectionHandle::BottomLeft;
    if (near_pt(rect.x, my)) return SelectionHandle::Left;

    if (rect.Contains(px, py)) return SelectionHandle::Inside;
    return SelectionHandle::None;
}

ScreenRectF ScreenshotSelection::ResizeByHandle(
    ScreenRectF rect,
    SelectionHandle handle,
    float dx,
    float dy,
    ScreenRectF bounds,
    float min_size
) {
    float left = rect.x;
    float top = rect.y;
    float right = rect.Right();
    float bottom = rect.Bottom();

    switch (handle) {
        case SelectionHandle::TopLeft:
            left = std::min(left + dx, right - min_size);
            top = std::min(top + dy, bottom - min_size);
            break;
        case SelectionHandle::Top:
            top = std::min(top + dy, bottom - min_size);
            break;
        case SelectionHandle::TopRight:
            right = std::max(right + dx, left + min_size);
            top = std::min(top + dy, bottom - min_size);
            break;
        case SelectionHandle::Right:
            right = std::max(right + dx, left + min_size);
            break;
        case SelectionHandle::BottomRight:
            right = std::max(right + dx, left + min_size);
            bottom = std::max(bottom + dy, top + min_size);
            break;
        case SelectionHandle::Bottom:
            bottom = std::max(bottom + dy, top + min_size);
            break;
        case SelectionHandle::BottomLeft:
            left = std::min(left + dx, right - min_size);
            bottom = std::max(bottom + dy, top + min_size);
            break;
        case SelectionHandle::Left:
            left = std::min(left + dx, right - min_size);
            break;
        case SelectionHandle::Inside:
            return MoveClamped(rect, dx, dy, bounds);
        case SelectionHandle::None:
        default:
            return rect;
    }

    left = std::max(bounds.x, left);
    top = std::max(bounds.y, top);
    right = std::min(bounds.Right(), right);
    bottom = std::min(bounds.Bottom(), bottom);
    if (right - left < min_size) {
        right = std::min(bounds.Right(), left + min_size);
    }
    if (bottom - top < min_size) {
        bottom = std::min(bounds.Bottom(), top + min_size);
    }
    return ScreenRectF{left, top, std::max(0.0f, right - left), std::max(0.0f, bottom - top)};
}

std::string ScreenshotSelection::FormatSizeLabel(ScreenRectF rect) {
    const int w = std::max(0, static_cast<int>(std::lround(rect.width)));
    const int h = std::max(0, static_cast<int>(std::lround(rect.height)));
    return std::to_string(w) + " x " + std::to_string(h);
}

void ScreenshotDocument::SetSelection(ScreenRectF rect) {
    selection_ = rect;
}

void ScreenshotDocument::ClearSelection() {
    selection_ = ScreenRectF{};
    annotations_.clear();
}

void ScreenshotDocument::AddAnnotation(AnnotationItem item) {
    annotations_.push_back(std::move(item));
}

bool ScreenshotDocument::Undo() {
    if (annotations_.empty()) return false;
    annotations_.pop_back();
    return true;
}

void ScreenshotDocument::ClearAnnotations() {
    annotations_.clear();
}

bool ValidateScreenshotHotkey(ScreenshotHotkeySpec spec, std::string* out_error) {
    int mod_count = 0;
    if (spec.modifiers & ZHUO_HOTKEY_MOD_CONTROL) ++mod_count;
    if (spec.modifiers & ZHUO_HOTKEY_MOD_ALT) ++mod_count;
    if (spec.modifiers & ZHUO_HOTKEY_MOD_SHIFT) ++mod_count;
    if (spec.modifiers & ZHUO_HOTKEY_MOD_WIN) ++mod_count;

    if (mod_count < 2) {
        if (out_error) *out_error = "\xE9\x9C\x80\xE5\x90\x8C\xE6\x97\xB6\xE5\x8C\x85\xE5\x90\xAB\xE4\xB8\xA4\xE4\xB8\xAA\xE4\xBF\xAE\xE9\xA5\xB0\xE9\x94\xAE\xEF\xBC\x88\xE5\xA6\x82 Ctrl+Alt+A\xEF\xBC\x89";
        return false;
    }
    if (spec.vk == 0 || spec.vk == 0x10 || spec.vk == 0x11 || spec.vk == 0x12 ||
        spec.vk == 0x5B || spec.vk == 0x5C || spec.vk == 0xA0 || spec.vk == 0xA1 ||
        spec.vk == 0xA2 || spec.vk == 0xA3 || spec.vk == 0xA4 || spec.vk == 0xA5) {
        if (out_error) *out_error = "\xE8\xAF\xB7\xE6\x8C\x89\xE4\xB8\x8B\xE4\xB8\xBB\xE6\x8C\x89\xE9\x94\xAE\xEF\xBC\x88\xE4\xB8\x8D\xE8\x83\xBD\xE4\xBB\x85\xE4\xB8\xBA\xE4\xBF\xAE\xE9\xA5\xB0\xE9\x94\xAE\xEF\xBC\x89";
        return false;
    }
    // Reject Ctrl+Alt+Del (VK_DELETE=0x2E) and Win+L (0x4C with Win)
    if ((spec.modifiers & (ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT)) ==
            (ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT) &&
        spec.vk == 0x2E) {
        if (out_error) *out_error = "\xE8\xAF\xA5\xE7\xBB\x84\xE5\x90\x88\xE9\x94\xAE\xE4\xB8\xBA\xE7\xB3\xBB\xE7\xBB\x9F\xE4\xBF\x9D\xE7\x95\x99\xE5\xBF\xAB\xE6\x8D\xB7\xE9\x94\xAE\xEF\xBC\x8C\xE8\xAF\xB7\xE6\x9B\xB4\xE6\x8D\xA2";
        return false;
    }
    if ((spec.modifiers & ZHUO_HOTKEY_MOD_WIN) && spec.vk == 0x4C) {
        if (out_error) *out_error = "\xE8\xAF\xA5\xE7\xBB\x84\xE5\x90\x88\xE9\x94\xAE\xE4\xB8\xBA\xE7\xB3\xBB\xE7\xBB\x9F\xE4\xBF\x9D\xE7\x95\x99\xE5\xBF\xAB\xE6\x8D\xB7\xE9\x94\xAE\xEF\xBC\x8C\xE8\xAF\xB7\xE6\x9B\xB4\xE6\x8D\xA2";
        return false;
    }
    return true;
}

std::vector<ScreenshotHotkeySpec> GetDefaultScreenshotHotkeyFallbacks() {
    return {
        ScreenshotHotkeySpec{0x41, ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT},   // Ctrl+Alt+A
        ScreenshotHotkeySpec{0x53, ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT},   // Ctrl+Alt+S
        ScreenshotHotkeySpec{0x58, ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_ALT},   // Ctrl+Alt+X
        ScreenshotHotkeySpec{0x41, ZHUO_HOTKEY_MOD_CONTROL | ZHUO_HOTKEY_MOD_SHIFT}, // Ctrl+Shift+A
    };
}

std::string FormatScreenshotHotkey(ScreenshotHotkeySpec spec) {
    std::string out;
    if (spec.modifiers & ZHUO_HOTKEY_MOD_CONTROL) out += "Ctrl+";
    if (spec.modifiers & ZHUO_HOTKEY_MOD_ALT) out += "Alt+";
    if (spec.modifiers & ZHUO_HOTKEY_MOD_SHIFT) out += "Shift+";
    if (spec.modifiers & ZHUO_HOTKEY_MOD_WIN) out += "Win+";

    if (spec.vk >= 0x41 && spec.vk <= 0x5A) {
        out.push_back(static_cast<char>(spec.vk));
    } else if (spec.vk >= 0x30 && spec.vk <= 0x39) {
        out.push_back(static_cast<char>(spec.vk));
    } else if (spec.vk >= 0x70 && spec.vk <= 0x7B) {
        out += "F" + std::to_string(spec.vk - 0x70 + 1);
    } else {
        char buf[16];
        std::snprintf(buf, sizeof(buf), "0x%02X", spec.vk);
        out += buf;
    }
    return out;
}

uint32_t ParseHexRgbColor(const std::string& hex_rgb, uint32_t fallback_rgba) {
    if (hex_rgb.size() != 6) return fallback_rgba;
    uint32_t rgb = 0;
    for (char ch : hex_rgb) {
        rgb <<= 4;
        if (ch >= '0' && ch <= '9') rgb |= static_cast<uint32_t>(ch - '0');
        else if (ch >= 'a' && ch <= 'f') rgb |= static_cast<uint32_t>(ch - 'a' + 10);
        else if (ch >= 'A' && ch <= 'F') rgb |= static_cast<uint32_t>(ch - 'A' + 10);
        else return fallback_rgba;
    }
    return (rgb << 8) | 0xFFu;
}

const std::vector<std::string>& ScreenshotInkPaletteHex() {
    static const std::vector<std::string> palette = {
        "FF3B30", "FF9500", "FFCC00", "34C759",
        "0A84FF", "BF5AF2", "1C1C1E", "FFFFFF",
    };
    return palette;
}

} // namespace zhuo::win
