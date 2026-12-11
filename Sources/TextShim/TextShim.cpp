#include "TextShim.h"

#include <windows.h>
#include <d2d1.h>
#include <dwrite.h>
#include <cmath>
#include <cstdlib>
#include <cstring>

namespace {

IDWriteFactory *writeFactory = nullptr;
ID2D1Factory *drawFactory = nullptr;
ID2D1DCRenderTarget *target = nullptr;
const wchar_t *uiFamily = nullptr;
const wchar_t *monoFamily = nullptr;

bool hasFamily(IDWriteFontCollection *fonts, const wchar_t *name) {
    UINT32 index = 0;
    BOOL exists = FALSE;
    return SUCCEEDED(fonts->FindFamilyName(name, &index, &exists)) && exists;
}

/// Windows 11's UI face and fixed-width face, else the ones every Windows has.
bool setUp() {
    if (target) return true;
    if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                                   reinterpret_cast<IUnknown **>(&writeFactory)))) return false;
    if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &drawFactory))) return false;
    D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96);
    if (FAILED(drawFactory->CreateDCRenderTarget(&props, &target))) return false;
    target->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    IDWriteFontCollection *fonts = nullptr;
    writeFactory->GetSystemFontCollection(&fonts);
    uiFamily = fonts && hasFamily(fonts, L"Segoe UI Variable Text") ? L"Segoe UI Variable Text" : L"Segoe UI";
    monoFamily = fonts && hasFamily(fonts, L"Cascadia Mono") ? L"Cascadia Mono" : L"Consolas";
    if (fonts) fonts->Release();
    return true;
}

}

/// One line, unwrapped, in the pill's faces; nullptr on failure.
static IDWriteTextLayout *lineLayout(const uint16_t *text, int length, int mono, int weight, float sizePx) {
    if (length <= 0 || !setUp()) return nullptr;
    IDWriteTextFormat *format = nullptr;
    if (FAILED(writeFactory->CreateTextFormat(mono ? monoFamily : uiFamily, nullptr,
                                              static_cast<DWRITE_FONT_WEIGHT>(weight), DWRITE_FONT_STYLE_NORMAL,
                                              DWRITE_FONT_STRETCH_NORMAL, sizePx, L"", &format))) return nullptr;
    format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
    IDWriteTextLayout *layout = nullptr;
    HRESULT made = writeFactory->CreateTextLayout(reinterpret_cast<const wchar_t *>(text), length, format,
                                                  100000.0f, 1000.0f, &layout);
    format->Release();
    return SUCCEEDED(made) ? layout : nullptr;
}

extern "C" float cn_text_width(const uint16_t *text, int length, int mono, int weight, float sizePx) {
    if (length <= 0) return 0;
    IDWriteTextLayout *layout = lineLayout(text, length, mono, weight, sizePx);
    if (!layout) return -1;
    DWRITE_TEXT_METRICS metrics = {};
    HRESULT measured = layout->GetMetrics(&metrics);
    layout->Release();
    return SUCCEEDED(measured) ? metrics.widthIncludingTrailingWhitespace : -1;
}

extern "C" int cn_text_mask(const uint16_t *text, int length, int mono, int weight, float sizePx, CNTextMask *out) {
    std::memset(out, 0, sizeof(*out));
    IDWriteTextLayout *layout = lineLayout(text, length, mono, weight, sizePx);
    if (!layout) return 0;

    DWRITE_TEXT_METRICS metrics = {};
    layout->GetMetrics(&metrics);
    // One pixel of room each side for antialiasing that spills past the advance.
    int width = static_cast<int>(std::ceil(metrics.widthIncludingTrailingWhitespace)) + 2;
    int height = static_cast<int>(std::ceil(metrics.height));
    if (width <= 2 || height <= 0) { layout->Release(); return 0; }

    BITMAPINFO info = {};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void *bits = nullptr;
    HDC screen = GetDC(nullptr);
    HDC dc = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    ReleaseDC(nullptr, screen);
    int ok = 0;
    if (dc && bitmap && bits) {
        HGDIOBJ old = SelectObject(dc, bitmap);
        RECT rect = {0, 0, width, height};
        ID2D1SolidColorBrush *white = nullptr;
        if (SUCCEEDED(target->BindDC(dc, &rect)) &&
            SUCCEEDED(target->CreateSolidColorBrush(D2D1::ColorF(1, 1, 1, 1), &white))) {
            target->BeginDraw();
            target->Clear(D2D1::ColorF(0, 0, 0, 0));
            target->DrawTextLayout(D2D1::Point2F(1, 0), layout, white);
            if (SUCCEEDED(target->EndDraw())) {
                GdiFlush();
                out->width = width;
                out->height = height;
                out->coverage = static_cast<uint8_t *>(std::malloc(static_cast<size_t>(width) * height));
                const uint8_t *pixels = static_cast<const uint8_t *>(bits);
                for (int i = 0; i < width * height; i++) out->coverage[i] = pixels[i * 4 + 3];
                ok = 1;
            }
            white->Release();
        }
        SelectObject(dc, old);
    }
    if (bitmap) DeleteObject(bitmap);
    if (dc) DeleteDC(dc);
    layout->Release();
    return ok;
}

extern "C" void cn_text_free(CNTextMask *mask) {
    std::free(mask->coverage);
    mask->coverage = nullptr;
}
