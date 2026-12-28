// Minimal stb_truetype bridge for rasterizing installed system TrueType fonts
// into the CPU framebuffer. Built as a single object and linked into the UI
// binaries; never used for simulation/state logic.
#define STBTT_STATIC
#define STB_TRUETYPE_IMPLEMENTATION
#include "stb_truetype.h"

#include <string.h>

static stbtt_fontinfo g_font;
static int g_font_ok = 0;

int mfont_init(const unsigned char *data, int len) {
    if (!data || len <= 0) return 0;
    memset(&g_font, 0, sizeof(g_font));
    g_font_ok = stbtt_InitFont(&g_font, data, 0);
    return g_font_ok ? 1 : 0;
}

void mfont_metrics(int px, float *ascent, float *descent, float *line_gap) {
    float a = 0, d = 0, g = 0;
    if (g_font_ok && px > 0) {
        float scale = stbtt_ScaleForPixelHeight(&g_font, (float)px);
        int ia = 0, id = 0, ig = 0;
        stbtt_GetFontVMetrics(&g_font, &ia, &id, &ig);
        a = (float)ia * scale;
        d = (float)id * scale;
        g = (float)ig * scale;
    }
    if (ascent) *ascent = a;
    if (descent) *descent = d;
    if (line_gap) *line_gap = g;
}

int mfont_glyph(int px, int cp, unsigned char *out, int cap_w, int cap_h,
                int *out_w, int *out_h, int *xoff, int *yoff, float *advance) {
    if (out_w) *out_w = 0;
    if (out_h) *out_h = 0;
    if (xoff) *xoff = 0;
    if (yoff) *yoff = 0;
    if (advance) *advance = 0;
    if (!g_font_ok || px <= 0) return 0;
    float scale = stbtt_ScaleForPixelHeight(&g_font, (float)px);
    int adv = 0, lsb = 0;
    stbtt_GetCodepointHMetrics(&g_font, cp, &adv, &lsb);
    if (advance) *advance = (float)adv * scale;
    int x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    stbtt_GetCodepointBitmapBox(&g_font, cp, scale, scale, &x0, &y0, &x1, &y1);
    int w = x1 - x0;
    int h = y1 - y0;
    if (out_w) *out_w = w;
    if (out_h) *out_h = h;
    if (xoff) *xoff = x0;
    if (yoff) *yoff = y0;
    if (w <= 0 || h <= 0) return 1;
    if (!out || w > cap_w || h > cap_h) return 0;
    memset(out, 0, (size_t)(w * h));
    stbtt_MakeCodepointBitmap(&g_font, out, w, h, w, scale, scale, cp);
    return 1;
}
