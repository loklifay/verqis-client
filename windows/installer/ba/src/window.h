#pragma once

#include "application.h"
#include "dots.h"
#include "graphics.h"
#include "view.h"

namespace verqis::setup {

constexpr UINT kDetectRequested = WM_APP + 1;
constexpr UINT kPlanRequested = WM_APP + 2;
constexpr UINT kApplyRequested = WM_APP + 3;
constexpr UINT kStageChanged = WM_APP + 4;
constexpr UINT kProgressChanged = WM_APP + 5;
constexpr UINT kPromptPosted = WM_APP + 6;
constexpr UINT kShowRequested = WM_APP + 7;
constexpr UINT kAutomationInvoke = WM_APP + 8;

class AutomationRoot;

class Window {
 public:
  explicit Window(Application& application);
  ~Window();
  Window(const Window&) = delete;
  Window& operator=(const Window&) = delete;

  HRESULT Create();
  void Show();
  void Loop();
  HWND hwnd() const { return hwnd_; }

  const std::vector<Element>& Elements() const;
  int Focused() const { return focus_; }
  int Generation() const { return generation_; }
  const std::wstring& Name() const { return page_.name; }
  RECT ScreenRect(const D2D1_RECT_F& bounds) const;
  int ElementAt(POINT screen) const;
  D2D1_RECT_F Visible(const Element& element) const;
  void FocusElement(int index);
  void Activate(int index);

 private:
  static LRESULT CALLBACK Procedure(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam);
  LRESULT Handle(UINT message, WPARAM wParam, LPARAM lParam);

  void OnStage();
  void OnProgress();
  void OnPrompt(Prompt* prompt);
  void OnClose();
  void OnDpi(UINT dpi, const RECT* suggested);
  void Rebuild();
  void Answer(int answer);
  void MoveFocus(int direction);
  void Scroll(float by);
  void Reveal(int index);
  void SetHover(int index);
  int HitTest(D2D1_POINT_2F point) const;
  D2D1_POINT_2F ToDips(LPARAM lParam) const;
  bool Animating() const;
  void Advance();
  double Now() const;
  void Creep();
  void Render();
  void DrawElement(const Element& element, int index);
  void DrawRail();
  void DrawGlobe(const D2D1_RECT_F& r, bool hovered, bool pressed);
  void DrawOption(const Element& element, bool hovered, bool pressed);
  void DrawOverlay();
  void DrawFocus();
  void UpdateTaskbar(const Snapshot& snapshot);
  void ReadMotionSetting();
  void ApplyFrameTheme();
  void NotifyAutomation(bool structure);

  Application& application_;
  HWND hwnd_ = nullptr;
  UINT dpi_ = USER_DEFAULT_SCREEN_DPI;
  bool showsUi_ = false;
  bool visible_ = false;
  bool still_ = false;
  Graphics graphics_;
  LogoField logo_;
  StarField stars_;
  float arrangedHero_ = -1;
  float arrangedBottom_ = -1;

  Page page_;
  Snapshot snapshot_;
  Choices choices_;
  bool choicesRead_ = false;
  std::optional<Overlay> overlay_;
  Prompt* prompt_ = nullptr;
  bool confirming_ = false;
  bool picking_ = false;
  float scroll_ = 0;

  int hover_ = -1;
  int pressed_ = -1;
  int focus_ = -1;
  bool focusVisible_ = false;
  bool tracking_ = false;
  int generation_ = 0;

  LARGE_INTEGER frequency_{};
  LARGE_INTEGER started_{};
  double now_ = 0;
  double lastFrame_ = 0;
  float assembled_ = 1;
  float scatterFrom_ = 1;
  double scatterStart_ = -1;
  double flashStart_ = -1;
  float grey_ = 0;
  float shownProgress_ = 0;
  int realProgress_ = -1;
  double realSince_ = 0;
  float displayed_ = 0;
  int shownPercent_ = -1;

  UINT taskbarCreated_ = 0;
  Com<ITaskbarList3> taskbar_;
  AutomationRoot* automation_ = nullptr;
};

}  // namespace verqis::setup
