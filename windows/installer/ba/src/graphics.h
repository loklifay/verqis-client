#pragma once

#include "precomp.h"

#include <wrl/client.h>

namespace verqis::setup {

template <class T>
using Com = Microsoft::WRL::ComPtr<T>;

enum class Face { Sans, Mono };

struct TextStyle {
  Face face = Face::Sans;
  float size = 13;
  DWRITE_FONT_WEIGHT weight = DWRITE_FONT_WEIGHT_NORMAL;
  DWRITE_TEXT_ALIGNMENT alignment = DWRITE_TEXT_ALIGNMENT_LEADING;
  float lineHeight = 0;
  float tracking = 0;
};

/// The window follows the theme Windows gives applications. Every colour is
/// read through here, so a change of theme only rebuilds the page.
struct Palette {
  bool light;
  D2D1_COLOR_F ink;
  D2D1_COLOR_F background;
  D2D1_COLOR_F solid;
  D2D1_COLOR_F solidHover;
  D2D1_COLOR_F solidPressed;
  D2D1_COLOR_F onSolid;
  D2D1_COLOR_F panel;
  D2D1_COLOR_F scrim;
};

const Palette& Colors();
void UseLightPalette(bool light);
bool SystemPrefersLight();

/// Sans text reads right to left for the languages that do. Numbers, codes
/// and command lines in the mono face stay left to right.
void UseRightToLeft(bool rightToLeft);
bool RightToLeft();

inline D2D1_COLOR_F Ink(float alpha) {
  const D2D1_COLOR_F& ink = Colors().ink;
  return D2D1_COLOR_F{ink.r, ink.g, ink.b, alpha};
}

class Graphics {
 public:
  HRESULT Initialize();
  HRESULT Attach(HWND hwnd, UINT dpi);
  void Resize(UINT dpi);
  void Discard();

  ID2D1Factory* factory() const { return factory_.Get(); }
  IWICImagingFactory* imaging() const { return imaging_.Get(); }
  ID2D1HwndRenderTarget* target() const { return target_.Get(); }
  ID2D1StrokeStyle* dashed() const { return dashed_.Get(); }
  ID2D1SolidColorBrush* Brush(const D2D1_COLOR_F& color);
  ID2D1SolidColorBrush* Accent(const D2D1_COLOR_F& color);
  ID2D1Bitmap* Flag(const wchar_t* resource);

  Com<IDWriteTextLayout> Layout(const std::wstring& text, const TextStyle& style, float width,
                                float height = 10000);

 private:
  HRESULT LoadFonts();
  const std::wstring& Family(Face face) const { return face == Face::Mono ? mono_ : sans_; }

  Com<ID2D1Factory> factory_;
  Com<IDWriteFactory> writer_;
  Com<IWICImagingFactory> imaging_;
  Com<IDWriteInMemoryFontFileLoader> loader_;
  Com<IDWriteFontCollection> fonts_;
  std::wstring sans_ = L"Segoe UI";
  std::wstring mono_ = L"Consolas";
  Com<ID2D1HwndRenderTarget> target_;
  Com<ID2D1SolidColorBrush> brush_;
  Com<ID2D1SolidColorBrush> accent_;
  Com<ID2D1StrokeStyle> dashed_;
  std::map<std::wstring, Com<ID2D1Bitmap>> flags_;
  HWND hwnd_ = nullptr;
};

}  // namespace verqis::setup
