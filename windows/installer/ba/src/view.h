#pragma once

#include "application.h"
#include "graphics.h"

namespace verqis::setup {

constexpr float kWidth = 420;
constexpr float kHeight = 600;
constexpr float kMargin = 36;
constexpr float kTitleBar = 40;

enum class Command {
  None,
  Minimize,
  Close,
  Install,
  Uninstall,
  Cancel,
  Launch,
  Restart,
  License,
  Log,
  ToggleShortcut,
  ToggleAutostart,
  ToggleRemoveData,
  Answer,
  Languages,
  Back,
  PickLanguage,
};

enum class Kind { Text, Rule, Primary, Secondary, Link, Toggle, Minimize, Close, Globe, Option };

enum class Slot { None, Percent, Status };

struct Element {
  Kind kind = Kind::Text;
  Command command = Command::None;
  int answer = 0;
  Slot slot = Slot::None;
  std::wstring text;
  std::wstring hint;
  D2D1_RECT_F bounds{};
  D2D1_COLOR_F color = Ink(0.96f);
  Com<IDWriteTextLayout> layout;
  Com<IDWriteTextLayout> hintLayout;
  bool on = false;
  float knob = 0;
  const wchar_t* flag = nullptr;
  bool scrolls = false;

  bool Focusable() const { return kind != Kind::Text && kind != Kind::Rule; }
};

enum class PageKind { Blank, Loading, Help, Install, Modify, Progress, Success, Failure, Languages };

struct Rail {
  std::array<std::wstring, 3> labels;
  std::array<D2D1_POINT_2F, 3> marks{};
  std::array<std::pair<float, float>, 2> links{};
  int current = 0;
  bool shown = false;
};

struct Page {
  PageKind kind = PageKind::Blank;
  Rail rail;
  float heroSize = 0;
  D2D1_POINT_2F hero{};
  D2D1_RECT_F bar{};
  D2D1_RECT_F clip{};
  float content = 0;
  std::vector<Element> elements;
  std::wstring name;
};

struct Choices {
  bool shortcut = true;
  bool autostart = false;
  bool removeData = false;
};

struct Overlay {
  std::wstring text;
  std::vector<Element> elements;
  D2D1_RECT_F panel{};
  int escape = IDCANCEL;
};

Page BuildPage(const Snapshot& snapshot, const Strings& strings, Graphics& graphics,
               const Choices& choices, bool passive);

/// The list of languages the window can speak, each under its own flag.
Page BuildLanguagePage(const Strings& strings, Graphics& graphics);

/// Rebuilds only what the progress page shows changing.
void RefreshProgress(Page& page, const Snapshot& snapshot, int percent, const Strings& strings,
                     Graphics& graphics);

Overlay BuildPrompt(const std::wstring& text, UINT buttons, const Strings& strings, Graphics& graphics);
Overlay BuildConfirmCancel(const Strings& strings, Graphics& graphics);

std::wstring FailureText(const Snapshot& snapshot);

/// Flips a page left for right, for the languages written right to left.
void Mirror(Page& page);
void Mirror(Overlay& overlay);

}  // namespace verqis::setup
