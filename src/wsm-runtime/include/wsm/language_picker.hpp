#pragma once
// Recognizes the language picker that macOS Recovery (Tahoe) shows before its Utilities window.
// While it is on screen, Recovery has no menu bar, so Shift+Cmd+T and the Utilities menu do nothing
// and setup failed at 42 % with "WSM couldn't take control of the macOS installer" (#260, #268, #270).
//
// The picker is a dark screen with a blue globe (about 0,122,255) above a list whose selected row is
// a darker blue (about 0,89,209). Both colours are measured as fractions of the screen and their
// positions are derived from the list itself, so it holds for 16:9 (reims-vgpu) and 16:10
// (VMware SVGA, 1280x800) screens alike. Header-only so it can be tested without a VM.
#include <cstddef>
#include <cstdint>
#include <cstdlib>

namespace wsm::runtime {

struct LanguagePicker {
    bool visible = false;
    // Suggested click on the Continue arrow, as fractions (0..1) of the screen.
    double continue_x = 0.0, continue_y = 0.0;
};

inline LanguagePicker find_language_picker(const uint8_t* rgb, int w, int h) {
    LanguagePicker out;
    if (!rgb || w <= 0 || h <= 0) return out;
    const int step = w >= 1280 ? 2 : 1;
    size_t n = 0, dark = 0, globe = 0, sel = 0;
    double globe_y = 0, sel_y = 0;
    int sel_min_x = w, sel_max_x = -1;
    for (int y = 0; y < h; y += step)
        for (int x = 0; x < w; x += step, ++n) {
            const uint8_t* p = &rgb[(static_cast<size_t>(y) * w + x) * 3];
            const int r = p[0], g = p[1], b = p[2];
            if (r < 48 && g < 48 && b < 48) { ++dark; continue; }
            if (r <= 20 && std::abs(g - 122) <= 16 && b >= 235) { ++globe; globe_y += y; continue; }
            if (r <= 20 && std::abs(g - 89) <= 14 && std::abs(b - 209) <= 16) {
                ++sel; sel_y += y;
                if (x < sel_min_x) sel_min_x = x;
                if (x > sel_max_x) sel_max_x = x;
            }
        }
    if (!n) return out;
    // Measured on a real Tahoe 26.7.4 picker at 1280x800: globe 0.24 %, selected row 0.54 %,
    // dark 95 %. The thresholds leave a wide margin while staying far from Terminal (slate
    // 38,44,56 is "dark" here but has no globe) and from Recovery's grey Utilities window.
    const bool colours = globe * 1000 > n && sel * 1000 > n * 2 && dark * 100 > n * 75;
    if (!colours) return out;
    globe_y /= static_cast<double>(globe);
    sel_y /= static_cast<double>(sel);
    if (globe_y >= sel_y) return out;                 // the globe is always above the list
    const int list_w = sel_max_x - sel_min_x;
    if (list_w <= 0 || list_w > w * 3 / 4) return out;
    // The arrow sits at the panel's bottom right. In list widths from the selected row's centre
    // it is +1.54 across and +1.34 down (1006,670 for a 509..753 row at y 343 in 1280x800).
    const double cx = (sel_min_x + sel_max_x) / 2.0 + 1.537 * list_w;
    const double cy = sel_y + 1.34 * list_w;
    out.visible = true;
    out.continue_x = cx < w ? cx / w : 0.78;
    out.continue_y = cy < h ? cy / h : 0.84;
    return out;
}

} // namespace wsm::runtime
