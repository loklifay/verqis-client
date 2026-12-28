#include "graphics.h"

#include "resource.h"

namespace verqis::setup {

namespace {

std::pair<const void*, DWORD> Resource(int id) {
  const HMODULE module = ::GetModuleHandleW(nullptr);
  const HRSRC found = ::FindResourceW(module, MAKEINTRESOURCEW(id), RT_RCDATA);
  if (!found) {
    return {nullptr, 0};
  }
  const HGLOBAL loaded = ::LoadResource(module, found);
  return {loaded ? ::LockResource(loaded) : nullptr, ::SizeofResource(module, found)};
}

std::wstring FamilyName(IDWriteFontFamily* family) {
  Com<IDWriteLocalizedStrings> names;
  if (FAILED(family->GetFamilyNames(&names))) {
    return {};
  }
  UINT32 index = 0;
  BOOL exists = FALSE;
  names->FindLocaleName(L"en-us", &index, &exists);
  UINT32 length = 0;
  if (FAILED(names->GetStringLength(exists ? index : 0, &length))) {
    return {};
  }
  std::wstring name(length + 1, L'\0');
  if (FAILED(names->GetString(exists ? index : 0, name.data(), length + 1))) {
    return {};
  }
  name.resize(length);
  return name;
}

constexpr Palette kDark{
    false,
    {1, 1, 1, 1},
    {0, 0, 0, 1},
    {0.96f, 0.96f, 0.96f, 1},
    {1, 1, 1, 1},
    {0.86f, 0.86f, 0.86f, 1},
    {0.04f, 0.04f, 0.04f, 1},
    {0.05f, 0.05f, 0.063f, 1},
    {0, 0, 0, 0.74f},
};

constexpr Palette kLight{
    true,
    {0.078f, 0.078f, 0.09f, 1},
    {0.98f, 0.98f, 0.98f, 1},
    {0.12f, 0.12f, 0.12f, 1},
    {0.2f, 0.2f, 0.2f, 1},
    {0, 0, 0, 1},
    {0.98f, 0.98f, 0.98f, 1},
    {1, 1, 1, 1},
    {0, 0, 0, 0.32f},
};

const Palette* current = &kDark;
bool rightToLeft = false;

}  // namespace

const Palette& Colors() {
  return *current;
}

void UseLightPalette(bool light) {
  current = light ? &kLight : &kDark;
}

void UseRightToLeft(bool value) {
  rightToLeft = value;
}

bool RightToLeft() {
  return rightToLeft;
}

bool SystemPrefersLight() {
  DWORD value = 0;
  DWORD size = sizeof(value);
  return ::RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                        L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &value, &size) == ERROR_SUCCESS &&
         value != 0;
}

HRESULT Graphics::Initialize() {
  HRESULT hr = ::D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, factory_.GetAddressOf());
  if (SUCCEEDED(hr)) {
    hr = ::DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                               reinterpret_cast<IUnknown**>(writer_.GetAddressOf()));
  }
  if (SUCCEEDED(hr)) {
    hr = ::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                            IID_PPV_ARGS(imaging_.GetAddressOf()));
  }
  if (SUCCEEDED(hr)) {
    const float dashes[] = {3.0f, 3.0f};
    hr = factory_->CreateStrokeStyle(
        D2D1::StrokeStyleProperties(D2D1_CAP_STYLE_FLAT, D2D1_CAP_STYLE_FLAT, D2D1_CAP_STYLE_FLAT,
                                    D2D1_LINE_JOIN_MITER, 10.0f, D2D1_DASH_STYLE_CUSTOM, 0.0f),
        dashes, ARRAYSIZE(dashes), dashed_.GetAddressOf());
  }
  if (SUCCEEDED(hr) && FAILED(LoadFonts())) {
    BalLog(BOOTSTRAPPER_LOG_LEVEL_STANDARD, "The bundled fonts did not load; using the system ones.");
  }
  return hr;
}

HRESULT Graphics::LoadFonts() {
  Com<IDWriteFactory5> writer;
  HRESULT hr = writer_.As(&writer);
  if (FAILED(hr)) {
    return hr;
  }
  hr = writer->CreateInMemoryFontFileLoader(loader_.ReleaseAndGetAddressOf());
  if (SUCCEEDED(hr)) {
    hr = writer->RegisterFontFileLoader(loader_.Get());
  }
  Com<IDWriteFontSetBuilder1> builder;
  if (SUCCEEDED(hr)) {
    hr = writer->CreateFontSetBuilder(builder.GetAddressOf());
  }
  for (const int id : {IDR_FONT_SANS, IDR_FONT_MONO}) {
    if (FAILED(hr)) {
      break;
    }
    const auto [data, size] = Resource(id);
    if (!data) {
      hr = HRESULT_FROM_WIN32(ERROR_RESOURCE_DATA_NOT_FOUND);
      break;
    }
    Com<IDWriteFontFile> file;
    hr = loader_->CreateInMemoryFontFileReference(writer.Get(), data, size, nullptr, file.GetAddressOf());
    if (SUCCEEDED(hr)) {
      hr = builder->AddFontFile(file.Get());
    }
  }
  Com<IDWriteFontSet> set;
  if (SUCCEEDED(hr)) {
    hr = builder->CreateFontSet(set.GetAddressOf());
  }
  Com<IDWriteFontCollection1> collection;
  if (SUCCEEDED(hr)) {
    hr = writer->CreateFontCollectionFromFontSet(set.Get(), collection.GetAddressOf());
  }
  if (FAILED(hr)) {
    return hr;
  }
  std::wstring sans;
  std::wstring mono;
  for (UINT32 i = 0; i < collection->GetFontFamilyCount(); ++i) {
    Com<IDWriteFontFamily> family;
    if (FAILED(collection->GetFontFamily(i, family.GetAddressOf()))) {
      continue;
    }
    const std::wstring name = FamilyName(family.Get());
    if (name.find(L"Mono") != std::wstring::npos) {
      mono = name;
    } else if (!name.empty()) {
      sans = name;
    }
  }
  if (sans.empty() || mono.empty()) {
    return E_NOTFOUND;
  }
  fonts_ = collection;
  sans_ = sans;
  mono_ = mono;
  return S_OK;
}

HRESULT Graphics::Attach(HWND hwnd, UINT dpi) {
  hwnd_ = hwnd;
  RECT client{};
  ::GetClientRect(hwnd, &client);
  const auto properties = D2D1::RenderTargetProperties(
      D2D1_RENDER_TARGET_TYPE_DEFAULT,
      D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_IGNORE),
      static_cast<float>(dpi), static_cast<float>(dpi));
  const auto window = D2D1::HwndRenderTargetProperties(
      hwnd, D2D1::SizeU(client.right - client.left, client.bottom - client.top));
  HRESULT hr = factory_->CreateHwndRenderTarget(properties, window, target_.ReleaseAndGetAddressOf());
  if (SUCCEEDED(hr)) {
    target_->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    hr = target_->CreateSolidColorBrush(Ink(1), brush_.ReleaseAndGetAddressOf());
  }
  if (SUCCEEDED(hr)) {
    hr = target_->CreateSolidColorBrush(Ink(1), accent_.ReleaseAndGetAddressOf());
  }
  return hr;
}

void Graphics::Resize(UINT dpi) {
  if (!target_) {
    return;
  }
  RECT client{};
  ::GetClientRect(hwnd_, &client);
  target_->SetDpi(static_cast<float>(dpi), static_cast<float>(dpi));
  target_->Resize(D2D1::SizeU(client.right - client.left, client.bottom - client.top));
}

void Graphics::Discard() {
  flags_.clear();
  brush_.Reset();
  accent_.Reset();
  target_.Reset();
}

ID2D1SolidColorBrush* Graphics::Brush(const D2D1_COLOR_F& color) {
  brush_->SetColor(color);
  return brush_.Get();
}

ID2D1Bitmap* Graphics::Flag(const wchar_t* resource) {
  if (auto found = flags_.find(resource); found != flags_.end()) {
    return found->second.Get();
  }
  Com<ID2D1Bitmap>& bitmap = flags_[resource];
  const HMODULE module = ::GetModuleHandleW(nullptr);
  const HRSRC found = ::FindResourceW(module, resource, RT_RCDATA);
  const HGLOBAL loaded = found ? ::LoadResource(module, found) : nullptr;
  const void* data = loaded ? ::LockResource(loaded) : nullptr;
  if (!data || !target_) {
    return nullptr;
  }
  Com<IWICStream> stream;
  Com<IWICBitmapDecoder> decoder;
  Com<IWICBitmapFrameDecode> frame;
  Com<IWICFormatConverter> converter;
  if (FAILED(imaging_->CreateStream(stream.GetAddressOf())) ||
      FAILED(stream->InitializeFromMemory(static_cast<BYTE*>(const_cast<void*>(data)),
                                          ::SizeofResource(module, found))) ||
      FAILED(imaging_->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand,
                                               decoder.GetAddressOf())) ||
      FAILED(decoder->GetFrame(0, frame.GetAddressOf())) ||
      FAILED(imaging_->CreateFormatConverter(converter.GetAddressOf())) ||
      FAILED(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone,
                                   nullptr, 0, WICBitmapPaletteTypeCustom)) ||
      FAILED(target_->CreateBitmapFromWicBitmap(converter.Get(), bitmap.GetAddressOf()))) {
    return nullptr;
  }
  return bitmap.Get();
}

ID2D1SolidColorBrush* Graphics::Accent(const D2D1_COLOR_F& color) {
  accent_->SetColor(color);
  return accent_.Get();
}

Com<IDWriteTextLayout> Graphics::Layout(const std::wstring& text, const TextStyle& style,
                                        float width, float height) {
  Com<IDWriteTextFormat> format;
  if (FAILED(writer_->CreateTextFormat(Family(style.face).c_str(), fonts_.Get(), style.weight,
                                       DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL,
                                       style.size, L"", format.GetAddressOf()))) {
    return nullptr;
  }
  format->SetTextAlignment(style.alignment);
  if (rightToLeft && style.face == Face::Sans) {
    format->SetReadingDirection(DWRITE_READING_DIRECTION_RIGHT_TO_LEFT);
  }
  format->SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
  if (style.lineHeight > 0) {
    format->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM, style.lineHeight,
                           style.lineHeight * 0.78f);
  }
  Com<IDWriteTextLayout> layout;
  if (FAILED(writer_->CreateTextLayout(text.c_str(), static_cast<UINT32>(text.size()), format.Get(),
                                       std::max(width, 1.0f), std::max(height, 1.0f),
                                       layout.GetAddressOf()))) {
    return nullptr;
  }
  if (style.tracking != 0) {
    Com<IDWriteTextLayout1> spaced;
    if (SUCCEEDED(layout.As(&spaced))) {
      const float spacing = style.tracking * style.size;
      spaced->SetCharacterSpacing(spacing / 2, spacing / 2, 0,
                                  DWRITE_TEXT_RANGE{0, static_cast<UINT32>(text.size())});
    }
  }
  return layout;
}

}  // namespace verqis::setup
