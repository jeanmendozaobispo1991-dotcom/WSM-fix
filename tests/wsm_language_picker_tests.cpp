// Tests for wsm::runtime::find_language_picker (#260, #268, #270).
// The fixture is a real screendump of Tahoe 26.7.4 Recovery on VMware SVGA graphics (1280x800),
// taken by WSM 0.2.8 at the moment setup failed at 42 %.
#include "wsm/language_picker.hpp"

#include <cmath>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#ifndef WSM_TEST_FIXTURE_DIR
#define WSM_TEST_FIXTURE_DIR "tests/fixtures/recovery"
#endif

static int failures = 0;
#define CHECK(c) do { if (!(c)) { ++failures; std::cerr << "FAILED: " #c " (line " << __LINE__ << ")\n"; } } while (0)

struct Image { int w = 0, h = 0; std::vector<uint8_t> rgb; };

static bool read_ppm(const std::string& path, Image& img) {
    std::ifstream f(path, std::ios::binary);
    std::string magic; int maxv = 0;
    f >> magic >> img.w >> img.h >> maxv; f.get();
    if (magic != "P6" || img.w <= 0 || img.h <= 0) return false;
    img.rgb.resize(static_cast<size_t>(img.w) * img.h * 3);
    f.read(reinterpret_cast<char*>(img.rgb.data()), img.rgb.size());
    return static_cast<size_t>(f.gcount()) == img.rgb.size();
}

static Image filled(int w, int h, uint8_t r, uint8_t g, uint8_t b) {
    Image img; img.w = w; img.h = h; img.rgb.resize(static_cast<size_t>(w) * h * 3);
    for (size_t i = 0; i < img.rgb.size(); i += 3) { img.rgb[i] = r; img.rgb[i + 1] = g; img.rgb[i + 2] = b; }
    return img;
}

// Nearest-neighbour scale, centred on a canvas of the picker's own background colour.
static Image placed(const Image& src, double scale, int cw, int ch) {
    Image out = filled(cw, ch, 19, 19, 19);
    const int sw = static_cast<int>(src.w * scale), sh = static_cast<int>(src.h * scale);
    const int ox = (cw - sw) / 2, oy = (ch - sh) / 2;
    for (int y = 0; y < sh; ++y)
        for (int x = 0; x < sw; ++x) {
            const int sx = static_cast<int>(x / scale), sy = static_cast<int>(y / scale);
            const int dx = x + ox, dy = y + oy;
            if (dx < 0 || dy < 0 || dx >= cw || dy >= ch) continue;
            for (int c = 0; c < 3; ++c)
                out.rgb[(static_cast<size_t>(dy) * cw + dx) * 3 + c] = src.rgb[(static_cast<size_t>(sy) * src.w + sx) * 3 + c];
        }
    return out;
}

int main() {
    using wsm::runtime::find_language_picker;
    Image picker;
    const bool loaded = read_ppm(std::string(WSM_TEST_FIXTURE_DIR) + "/language_picker_tahoe_1280x800.ppm", picker);
    CHECK(loaded);
    if (!loaded) return 1;

    // The real picker is recognized, and the click lands on its Continue arrow (1006,670).
    const auto real = find_language_picker(picker.rgb.data(), picker.w, picker.h);
    CHECK(real.visible);
    CHECK(std::abs(real.continue_x * picker.w - 1006) < 25);
    CHECK(std::abs(real.continue_y * picker.h - 670) < 25);

    // The same picker on a 16:9 reims-vgpu screen and on a smaller one.
    const Image wide = placed(picker, 1.35, 1920, 1080);
    const auto on_wide = find_language_picker(wide.rgb.data(), wide.w, wide.h);
    CHECK(on_wide.visible);
    CHECK(on_wide.continue_x > 0.5 && on_wide.continue_x < 1.0 && on_wide.continue_y > 0.5 && on_wide.continue_y < 1.0);
    const Image small = placed(picker, 0.68, 872, 544);
    CHECK(find_language_picker(small.rgb.data(), small.w, small.h).visible);

    // Screens that are not the picker.
    const Image black = filled(1280, 800, 0, 0, 0);
    CHECK(!find_language_picker(black.rgb.data(), black.w, black.h).visible);
    const Image terminal = filled(1280, 800, 38, 44, 56);              // Recovery Terminal's slate
    CHECK(!find_language_picker(terminal.rgb.data(), terminal.w, terminal.h).visible);
    const Image utilities = filled(1280, 800, 200, 200, 200);          // Recovery's grey Utilities window
    CHECK(!find_language_picker(utilities.rgb.data(), utilities.w, utilities.h).visible);

    // Without its globe the dark list alone is not taken for the picker.
    Image no_globe = picker;
    for (size_t i = 0; i < no_globe.rgb.size(); i += 3)
        if (no_globe.rgb[i] <= 20 && no_globe.rgb[i + 2] >= 235) { no_globe.rgb[i] = no_globe.rgb[i + 1] = no_globe.rgb[i + 2] = 30; }
    CHECK(!find_language_picker(no_globe.rgb.data(), no_globe.w, no_globe.h).visible);

    // Nothing is claimed for empty input.
    CHECK(!find_language_picker(nullptr, 0, 0).visible);

    if (failures) { std::cerr << failures << " check(s) failed\n"; return 1; }
    std::cout << "wsm_language_picker_tests: all checks passed\n";
    return 0;
}
