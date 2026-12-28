#pragma once

#include "graphics.h"

namespace verqis::setup {

/// How the logo is drawn in one frame. [assembled] runs from 0, every dot
/// scattered over the window, to 1, the logo whole.
struct FieldFrame {
  float time = 0;
  float assembled = 1;
  float flash = 0;
  float grey = 0;
  bool still = false;
  float lit = 1;
};

class LogoField {
 public:
  HRESULT Load(IWICImagingFactory* imaging, int resource);
  void Arrange(float size, D2D1_RECT_F scatter);
  void Draw(ID2D1RenderTarget* target, Graphics& graphics, D2D1_POINT_2F center,
            const FieldFrame& frame) const;
  float size() const { return size_; }

 private:
  struct Dot {
    float x;
    float y;
    float r;
    float g;
    float b;
    float glow;
    float key;
    float scatterX;
    float scatterY;
    float phase;
    float row;
  };

  std::vector<uint8_t> pixels_;
  UINT width_ = 0;
  UINT height_ = 0;
  float size_ = 0;
  float step_ = 3;
  std::vector<Dot> dots_;
};

class StarField {
 public:
  void Arrange(float width, float height, int count);
  void Draw(Graphics& graphics, float time, bool still, float dim) const;

 private:
  struct Star {
    float x;
    float y;
    float size;
    float alpha;
    float phase;
    float speed;
  };
  std::vector<Star> stars_;
};

}  // namespace verqis::setup
