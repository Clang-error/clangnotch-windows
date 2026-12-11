#ifndef TEXT_SHIM_H
#define TEXT_SHIM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Coverage of a line of text drawn by DirectWrite (grayscale antialiasing), one byte a pixel.
typedef struct {
    int width;
    int height;
    uint8_t *coverage;
} CNTextMask;

/// `mono` picks the fixed-width face; `weight` is a DirectWrite weight (400, 500, 600);
/// `sizePx` is the em size in pixels. Returns 0 on failure. Free with `cn_text_free`.
int cn_text_mask(const uint16_t *text, int length, int mono, int weight, float sizePx, CNTextMask *out);
void cn_text_free(CNTextMask *mask);

/// The line's advance in pixels, measured without drawing it; -1 on failure.
float cn_text_width(const uint16_t *text, int length, int mono, int weight, float sizePx);

#ifdef __cplusplus
}
#endif

#endif
