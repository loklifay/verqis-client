#include "dots.h"

namespace verqis::setup {

namespace {

constexpr float kWindow = 0.18f;
constexpr float kDrift = 5.0f;

class Random {
 public:
  explicit Random(uint32_t seed) : state_(seed) {}
  float Next() {
    state_ ^= state_ << 13;
    state_ ^= state_ >> 17;
    state_ ^= state_ << 5;
    return static_cast<float>(state_ & 0xFFFFFF) / static_cast<float>(0x1000000);
  }

 private:
  uint32_t state_;
};

float Ease(float t) {
  return t < 0.5f ? 4 * t * t * t : 1 - std::pow(-2 * t + 2, 3.0f) / 2;
}

float Mix(float from, float to, float t) {
  return from + (to - from) * t;
}

}  // namespace

HRESULT LogoField::Load(IWICImagingFactory* imaging, int resource) {
  const HMODULE module = ::GetModuleHandleW(nullptr);
  const HRSRC found = ::FindResourceW(module, MAKEINTRESOURCEW(resource), RT_RCDATA);
  const HGLOBAL loaded = found ? ::LoadResource(module, found) : nullptr;
  const void* data = loaded ? ::LockResource(loaded) : nullptr;
  if (!data) {
    return HRESULT_FROM_WIN32(ERROR_RESOURCE_DATA_NOT_FOUND);
  }
  Com<IWICStream> stream;
  HRESULT hr = imaging->CreateStream(stream.GetAddressOf());
  if (SUCCEEDED(hr)) {
    hr = stream->InitializeFromMemory(static_cast<BYTE*>(const_cast<void*>(data)),
                                      ::SizeofResource(module, found));
  }
  Com<IWICBitmapDecoder> decoder;
  if (SUCCEEDED(hr)) {
    hr = imaging->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand,
                                          decoder.GetAddressOf());
  }
  Com<IWICBitmapFrameDecode> frame;
  if (SUCCEEDED(hr)) {
    hr = decoder->GetFrame(0, frame.GetAddressOf());
  }
  Com<IWICFormatConverter> converter;
  if (SUCCEEDED(hr)) {
    hr = imaging->CreateFormatConverter(converter.GetAddressOf());
  }
  if (SUCCEEDED(hr)) {
    hr = converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone,
                               nullptr, 0, WICBitmapPaletteTypeCustom);
  }
  if (SUCCEEDED(hr)) {
    hr = converter->GetSize(&width_, &height_);
  }
  if (SUCCEEDED(hr)) {
    pixels_.resize(static_cast<size_t>(width_) * height_ * 4);
    hr = converter->CopyPixels(nullptr, width_ * 4, static_cast<UINT>(pixels_.size()), pixels_.data());
  }
  return hr;
}

void LogoField::Arrange(float size, D2D1_RECT_F scatter) {
  dots_.clear();
  size_ = size;
  if (pixels_.empty() || size <= 0) {
    return;
  }
  step_ = size >= 120 ? 3.2f : 2.6f;
  Random random(0x5EED1E55u);
  const int cells = static_cast<int>(size / step_);
  for (int row = 0; row < cells; ++row) {
    for (int column = 0; column < cells; ++column) {
      const float x = (column + 0.5f) * step_;
      const float y = (row + 0.5f) * step_;
      const UINT px = std::min(width_ - 1, static_cast<UINT>(x / size * width_));
      const UINT py = std::min(height_ - 1, static_cast<UINT>(y / size * height_));
      const uint8_t* pixel = &pixels_[(static_cast<size_t>(py) * width_ + px) * 4];
      const float jitter = (random.Next() - 0.5f) * 0.6f;
      const float key = random.Next();
      const float scatterX = Mix(scatter.left, scatter.right, random.Next());
      const float scatterY = Mix(scatter.top, scatter.bottom, random.Next());
      const float phase = random.Next() * 6.2832f;
      if (pixel[3] < 140) {
        continue;
      }
      const float r = pixel[2] / 255.0f;
      const float g = pixel[1] / 255.0f;
      const float b = pixel[0] / 255.0f;
      dots_.push_back(Dot{x - size / 2 + jitter, y - size / 2, r, g, b,
                          0.2126f * r + 0.7152f * g + 0.0722f * b, key, scatterX, scatterY, phase,
                          y / size});
    }
  }
}

void LogoField::Draw(ID2D1RenderTarget* target, Graphics& graphics, D2D1_POINT_2F center,
                     const FieldFrame& frame) const {
  const float full = step_ * 0.66f;
  const float swell = 1 + 0.06f * frame.flash;
  for (const Dot& dot : dots_) {
    float x = center.x + dot.x * swell;
    float y = center.y + dot.y * swell;
    float edge = full;
    float alpha = Colors().light ? 1.0f : 0.62f + dot.glow * 0.38f;
    bool lit = true;
    if (frame.still) {
      lit = dot.row >= 1 - frame.lit;
    } else {
      const float u = std::clamp((frame.assembled * (1 + kWindow) - dot.key) / kWindow, 0.0f, 1.0f);
      const float e = Ease(u);
      const float fromX = dot.scatterX + std::sin(frame.time * 0.35f + dot.phase) * kDrift;
      const float fromY = dot.scatterY + std::cos(frame.time * 0.29f + dot.phase * 1.3f) * kDrift;
      x = Mix(fromX, x, e);
      y = Mix(fromY, y, e);
      edge = Mix(1.4f, full, e);
      alpha = Mix(0.34f, alpha, e);
    }
    alpha = std::min(1.0f, alpha + frame.flash * 0.35f);
    D2D1_COLOR_F color{dot.r, dot.g, dot.b, alpha};
    if (!lit) {
      color = Ink(0.16f);
    } else if (frame.grey > 0) {
      const float level = Colors().light ? 0.62f - dot.glow * 0.3f : 0.35f + dot.glow * 0.35f;
      color = D2D1_COLOR_F{Mix(dot.r, level, frame.grey), Mix(dot.g, level, frame.grey),
                           Mix(dot.b, level, frame.grey), alpha * (1 - 0.5f * frame.grey)};
    }
    target->FillRectangle(D2D1::RectF(x, y, x + edge, y + edge), graphics.Brush(color));
  }
}

void StarField::Arrange(float width, float height, int count) {
  stars_.clear();
  Random random(0xC0FFEEu);
  for (int i = 0; i < count; ++i) {
    stars_.push_back(Star{random.Next() * width, random.Next() * height,
                          random.Next() < 0.86f ? 1.0f : 1.6f, 0.07f + random.Next() * 0.3f,
                          random.Next() * 6.2832f, 0.4f + random.Next() * 1.1f});
  }
}

void StarField::Draw(Graphics& graphics, float time, bool still, float dim) const {
  ID2D1RenderTarget* target = graphics.target();
  for (const Star& star : stars_) {
    const float twinkle = still ? 1 : 0.7f + 0.3f * std::sin(time * star.speed + star.phase);
    const float alpha = star.alpha * twinkle * dim;
    target->FillRectangle(D2D1::RectF(star.x, star.y, star.x + star.size, star.y + star.size),
                          graphics.Brush(Ink(alpha)));
  }
}

}  // namespace verqis::setup
