#include "view.h"

#include "languages.h"

namespace verqis::setup {

namespace {

constexpr float kContent = kWidth - 2 * kMargin;
constexpr float kButtonTop = 494;
constexpr float kButtonHeight = 44;
constexpr float kFooterTop = 552;
constexpr float kRailTop = 54;
constexpr float kRowHeight = 44;
constexpr float kLargeHero = 150;
constexpr float kSmallHero = 108;
constexpr float kSmallestHero = 72;

D2D1_COLOR_F Primary() { return Ink(0.96f); }
D2D1_COLOR_F Secondary() { return Ink(0.62f); }
D2D1_COLOR_F Tertiary() { return Ink(0.42f); }

#ifdef VERQIS_ARCH_ARM64
constexpr wchar_t kArch[] = L"arm64";
#else
constexpr wchar_t kArch[] = L"x64";
#endif

const TextStyle kHeroTitle{Face::Sans, 30, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_TEXT_ALIGNMENT_CENTER, 0, -0.03f};
const TextStyle kHeading{Face::Sans, 24, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_TEXT_ALIGNMENT_CENTER, 30, -0.025f};
const TextStyle kEyebrow{Face::Mono, 11, DWRITE_FONT_WEIGHT_MEDIUM, DWRITE_TEXT_ALIGNMENT_CENTER, 0, 0.14f};
const TextStyle kBody{Face::Sans, 13, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_TEXT_ALIGNMENT_CENTER, 19, 0};
const TextStyle kRowLabel{Face::Sans, 13, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_TEXT_ALIGNMENT_LEADING, 18, 0};
const TextStyle kRowHint{Face::Sans, 11.5f, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_TEXT_ALIGNMENT_LEADING, 16, 0};
const TextStyle kButton{Face::Sans, 14, DWRITE_FONT_WEIGHT_MEDIUM, DWRITE_TEXT_ALIGNMENT_CENTER, 0, 0};
const TextStyle kFooter{Face::Sans, 11.5f, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_TEXT_ALIGNMENT_LEADING, 0, 0};
const TextStyle kRail{Face::Sans, 12, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_TEXT_ALIGNMENT_LEADING, 0, 0};
const TextStyle kPercent{Face::Mono, 46, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_TEXT_ALIGNMENT_CENTER, 0, -0.04f};
const TextStyle kStatus{Face::Sans, 14, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_TEXT_ALIGNMENT_CENTER, 20, 0};
const TextStyle kCode{Face::Mono, 11, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_TEXT_ALIGNMENT_CENTER, 0, 0};
const TextStyle kHelpTitle{Face::Sans, 24, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_TEXT_ALIGNMENT_LEADING, 30, -0.025f};
const TextStyle kHelpText{Face::Mono, 11.5f, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_TEXT_ALIGNMENT_LEADING, 18, 0};
const TextStyle kPromptText{Face::Sans, 14, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_TEXT_ALIGNMENT_LEADING, 21, 0};

float Measure(IDWriteTextLayout* layout, bool width = false) {
  DWRITE_TEXT_METRICS metrics{};
  if (!layout || FAILED(layout->GetMetrics(&metrics))) {
    return 0;
  }
  return width ? metrics.widthIncludingTrailingWhitespace : metrics.height;
}

std::wstring Upper(std::wstring text) {
  if (!text.empty()) {
    ::CharUpperBuffW(text.data(), static_cast<DWORD>(text.size()));
  }
  return text;
}

class Builder {
 public:
  Builder(Graphics& graphics, Page& page) : graphics_(graphics), page_(page) {}

  float Text(const std::wstring& text, const TextStyle& style, D2D1_COLOR_F color, float top,
             float left = kMargin, float width = kContent, Slot slot = Slot::None) {
    Element element;
    element.kind = Kind::Text;
    element.slot = slot;
    element.text = text;
    element.color = color;
    element.layout = graphics_.Layout(text, style, width);
    const float height = Measure(element.layout.Get());
    element.bounds = D2D1::RectF(left, top, left + width, top + height);
    page_.elements.push_back(std::move(element));
    return top + height;
  }

  void Button(Kind kind, Command command, const std::wstring& text,
              D2D1_RECT_F bounds = D2D1::RectF(kMargin, kButtonTop, kWidth - kMargin,
                                               kButtonTop + kButtonHeight)) {
    Element element;
    element.kind = kind;
    element.command = command;
    element.text = text;
    element.bounds = bounds;
    element.layout = graphics_.Layout(text, kButton, bounds.right - bounds.left);
    page_.elements.push_back(std::move(element));
  }

  void Rule(float top) {
    Element element;
    element.kind = Kind::Rule;
    element.bounds = D2D1::RectF(kMargin, top, kWidth - kMargin, top + 1);
    page_.elements.push_back(std::move(element));
  }

  float Toggle(Command command, const std::wstring& label, const std::wstring& hint, bool on, float top) {
    Element element;
    element.kind = Kind::Toggle;
    element.command = command;
    element.text = label;
    element.hint = hint;
    element.on = on;
    element.knob = on ? 1.0f : 0.0f;
    element.layout = graphics_.Layout(label, kRowLabel, kContent - 56);
    float height = kRowHeight;
    if (!hint.empty()) {
      element.hintLayout = graphics_.Layout(hint, kRowHint, kContent - 56);
      height = std::max(kRowHeight, 26 + Measure(element.layout.Get()) + Measure(element.hintLayout.Get()));
    }
    element.bounds = D2D1::RectF(kMargin, top, kWidth - kMargin, top + height);
    page_.elements.push_back(std::move(element));
    return top + height;
  }

  void Footer(const std::vector<std::pair<std::wstring, Command>>& items) {
    constexpr float kPad = 8;
    std::vector<Element> row;
    float width = 0;
    for (size_t i = 0; i < items.size(); ++i) {
      if (i > 0) {
        row.push_back(Piece(L"\u00B7", Command::None));
        width += Measure(row.back().layout.Get(), true) + 2 * kPad;
      }
      row.push_back(Piece(items[i].first, items[i].second));
      width += Measure(row.back().layout.Get(), true);
    }
    float left = (kWidth - width) / 2;
    for (size_t i = 0; i < row.size(); ++i) {
      Element& element = row[i];
      const bool separator = i % 2 == 1;
      if (separator) {
        left += kPad;
      }
      const float pieceWidth = Measure(element.layout.Get(), true);
      element.layout->SetMaxWidth(pieceWidth + 1);
      element.bounds = D2D1::RectF(left, kFooterTop, left + pieceWidth,
                                   kFooterTop + Measure(element.layout.Get()));
      left += pieceWidth + (separator ? kPad : 0);
      page_.elements.push_back(std::move(element));
    }
  }

  void TitleBar(const Strings& strings, bool globe = false) {
    if (globe) {
      Element languages;
      languages.kind = Kind::Globe;
      languages.command = Command::Languages;
      languages.text = strings.Text(L"WindowLanguage");
      languages.bounds = D2D1::RectF(6, 6, 44, 34);
      page_.elements.push_back(std::move(languages));
    }
    Element minimize;
    minimize.kind = Kind::Minimize;
    minimize.command = Command::Minimize;
    minimize.text = strings.Text(L"WindowMinimize");
    minimize.bounds = D2D1::RectF(kWidth - 84, 6, kWidth - 46, 34);
    page_.elements.push_back(std::move(minimize));
    Element close;
    close.kind = Kind::Close;
    close.command = Command::Close;
    close.text = strings.Text(L"WindowClose");
    close.bounds = D2D1::RectF(kWidth - 44, 6, kWidth - 6, 34);
    page_.elements.push_back(std::move(close));
  }

  void RailRow(const std::array<std::wstring, 3>& labels, int current) {
    page_.rail.labels = labels;
    page_.rail.current = current;
    page_.rail.shown = true;
    std::array<Com<IDWriteTextLayout>, 3> layouts;
    float total = 0;
    for (size_t i = 0; i < labels.size(); ++i) {
      layouts[i] = graphics_.Layout(labels[i], kRail, kContent);
      total += 15 + Measure(layouts[i].Get(), true);
    }
    const float connector = std::max(14.0f, (kContent - total - 40) / 2);
    float left = kMargin + std::max(0.0f, (kContent - total - 2 * connector - 40) / 2);
    for (size_t i = 0; i < labels.size(); ++i) {
      Element element;
      element.kind = Kind::Text;
      element.text = labels[i];
      element.color = static_cast<int>(i) == current ? Primary()
                      : static_cast<int>(i) < current ? Secondary()
                                                      : Tertiary();
      element.layout = layouts[i];
      const float width = Measure(layouts[i].Get(), true);
      const float height = Measure(layouts[i].Get());
      layouts[i]->SetMaxWidth(width + 1);
      element.bounds = D2D1::RectF(left + 15, kRailTop, left + 15 + width, kRailTop + height);
      page_.rail.marks[i] = D2D1::Point2F(left + 4, kRailTop + height / 2);
      if (i > 0) {
        page_.rail.links[i - 1].second = left - 10;
      }
      if (i + 1 < labels.size()) {
        page_.rail.links[i].first = left + 15 + width + 10;
      }
      page_.elements.push_back(std::move(element));
      left += 15 + width + 20 + connector;
    }
  }

 private:
  Element Piece(const std::wstring& text, Command command) {
    Element element;
    element.kind = command == Command::None ? Kind::Text : Kind::Link;
    element.command = command;
    element.text = text;
    element.color = command == Command::None ? Ink(0.32f) : Tertiary();
    element.layout = graphics_.Layout(text, kFooter, kContent);
    if (command != Command::None && element.layout) {
      element.layout->SetUnderline(TRUE, DWRITE_TEXT_RANGE{0, static_cast<UINT32>(text.size())});
    }
    return element;
  }

  Graphics& graphics_;
  Page& page_;
};

std::array<std::wstring, 3> RailLabels(Flow flow, const Strings& strings) {
  switch (flow) {
    case Flow::Upgrade:
      return {strings.Text(L"StepOptions"), strings.Text(L"StepUpgrade"), strings.Text(L"StepDone")};
    case Flow::Uninstall:
    case Flow::Installed:
      return {strings.Text(L"StepConfirm"), strings.Text(L"StepRemove"), strings.Text(L"StepDone")};
    case Flow::Install:
      break;
  }
  return {strings.Text(L"StepOptions"), strings.Text(L"StepInstall"), strings.Text(L"StepDone")};
}

std::wstring VersionLine() {
  return Upper(L"v" + EngineString(L"DisplayVersion") + L" · " + kArch);
}

void PlaceHero(Page& page, float size) {
  page.heroSize = size;
  const float top = page.rail.shown ? 84.0f : 56.0f;
  page.hero = D2D1::Point2F(kWidth / 2, top + size / 2);
}

float HeroBottom(const Page& page) {
  return page.hero.y + page.heroSize / 2;
}

using Layout = std::function<float(Builder&, Page&)>;

/// Lays the page out with the largest hero whose content still clears the
/// buttons: long translations shrink the logo rather than overlap. With a
/// [floor] the hero and the content stand in the middle of the room above it.
Page Fit(PageKind kind, float hero, Graphics& graphics, const std::function<void(Builder&, Page&)>& frame,
         const Layout& content, float floor = 0) {
  for (float size = hero;; size = std::max(kSmallestHero, size - 12)) {
    Page page;
    page.kind = kind;
    Builder builder(graphics, page);
    frame(builder, page);
    const size_t framed = page.elements.size();
    PlaceHero(page, size);
    const float bottom = content(builder, page);
    if (bottom <= kButtonTop - 14 || size <= kSmallestHero) {
      const float offset = floor > bottom ? (floor - bottom) / 2 : 0;
      if (offset > 0) {
        page.hero.y += offset;
        page.bar.top += offset;
        page.bar.bottom += offset;
        for (size_t i = framed; i < page.elements.size(); ++i) {
          page.elements[i].bounds.top += offset;
          page.elements[i].bounds.bottom += offset;
        }
      }
      return page;
    }
  }
}

std::wstring ErrorText(HRESULT result) {
  LPWSTR text = nullptr;
  std::wstring message;
  if (SUCCEEDED(StrAllocFromError(&text, result, nullptr)) && text) {
    message = text;
  }
  ReleaseStr(text);
  while (!message.empty() && (message.back() == L'\n' || message.back() == L'\r' || message.back() == L' ')) {
    message.pop_back();
  }
  return message;
}

bool Canceled(HRESULT result) {
  return result == HRESULT_FROM_WIN32(ERROR_INSTALL_USEREXIT);
}

}  // namespace

std::wstring FailureText(const Snapshot& snapshot) {
  if (!snapshot.failure.empty()) {
    return snapshot.failure;
  }
  return ErrorText(snapshot.result);
}

Page BuildPage(const Snapshot& snapshot, const Strings& strings, Graphics& graphics,
               const Choices& choices, bool passive) {
  const auto rail = RailLabels(snapshot.flow, strings);
  const auto withRail = [&](int current) {
    return [&, current](Builder& builder, Page&) {
      builder.TitleBar(strings);
      builder.RailRow(rail, current);
    };
  };
  const auto bare = [&](Builder& builder, Page&) { builder.TitleBar(strings); };
  const auto choosing = [&](Builder& builder, Page&) { builder.TitleBar(strings, true); };
  const auto choosingWithRail = [&](Builder& builder, Page&) {
    builder.TitleBar(strings, true);
    builder.RailRow(rail, 0);
  };

  Stage stage = snapshot.stage;
  if (passive && (stage == Stage::Detected || stage == Stage::Detecting)) {
    stage = Stage::Planning;
  }

  switch (stage) {
    case Stage::Initializing:
    case Stage::Detecting: {
      Page page = Fit(PageKind::Loading, kLargeHero, graphics, choosing, [&](Builder& builder, Page& p) {
        float y = builder.Text(strings.Text(L"Title"), kHeroTitle, Primary(), HeroBottom(p) + 15);
        return builder.Text(VersionLine(), kEyebrow, Tertiary(), y + 6);
      }, kFooterTop - 16);
      Builder(graphics, page).Footer({{strings.Text(L"FooterCancel"), Command::Cancel}});
      page.name = strings.Text(L"Caption");
      return page;
    }

    case Stage::Help: {
      Page page;
      page.kind = PageKind::Help;
      Builder builder(graphics, page);
      builder.TitleBar(strings);
      const float y = builder.Text(strings.Text(L"HelpHeader"), kHelpTitle, Primary(), 64);
      builder.Text(strings.Text(L"HelpText"), kHelpText, Secondary(), y + 16);
      builder.Button(Kind::Secondary, Command::Close, strings.Text(L"HelpCloseButton"));
      page.name = strings.Text(L"HelpHeader");
      return page;
    }

    case Stage::Detected:
      if (snapshot.flow == Flow::Uninstall || snapshot.flow == Flow::Installed) {
        const bool asked = snapshot.flow == Flow::Uninstall;
        Page page = Fit(PageKind::Modify, kSmallHero, graphics,
                        asked ? std::function<void(Builder&, Page&)>(choosingWithRail) : choosing,
                        [&](Builder& builder, Page& p) {
                          float y = builder.Text(
                              strings.Text(asked ? L"ModifyHeader" : L"ModifyInstalledHeader"),
                              kHeading, Primary(), HeroBottom(p) + 14);
                          y = builder.Text(
                              strings.Text(asked ? L"ModifyMessage" : L"ModifyInstalledMessage"),
                              kBody, Secondary(), y + 8);
                          builder.Rule(y + 16);
                          y = builder.Toggle(Command::ToggleRemoveData, strings.Text(L"ModifyRemoveUserData"),
                                             strings.Text(L"ModifyRemoveUserDataHint"), choices.removeData,
                                             y + 16);
                          builder.Rule(y);
                          return y;
                        });
        Builder builder(graphics, page);
        builder.Button(Kind::Secondary, Command::Uninstall, strings.Text(L"ModifyUninstallButton"));
        builder.Footer({{strings.Text(asked ? L"FooterCancel" : L"FooterClose"), Command::Cancel}});
        page.name = strings.Text(asked ? L"ModifyHeader" : L"ModifyInstalledHeader");
        return page;
      } else {
        const bool upgrade = snapshot.flow == Flow::Upgrade;
        Page page = Fit(PageKind::Install, kLargeHero, graphics, choosingWithRail, [&](Builder& builder, Page& p) {
          float y = builder.Text(strings.Text(L"Title"), kHeroTitle, Primary(), HeroBottom(p) + 15);
          y = builder.Text(VersionLine(), kEyebrow, Tertiary(), y + 6);
          y = builder.Text(strings.Text(upgrade ? L"InstallUpgradeMessage" : L"InstallMessage"), kBody,
                           Secondary(), y + 14);
          y += 16;
          builder.Rule(y);
          y = builder.Toggle(Command::ToggleShortcut, strings.Text(L"InstallDesktopShortcut"), L"",
                             choices.shortcut, y);
          builder.Rule(y);
          y = builder.Toggle(Command::ToggleAutostart, strings.Text(L"InstallAutostart"), L"",
                             choices.autostart, y);
          builder.Rule(y);
          return y;
        });
        Builder builder(graphics, page);
        builder.Button(Kind::Primary, Command::Install,
                       strings.Text(upgrade ? L"InstallUpgradeButton" : L"InstallInstallButton"));
        builder.Footer({{strings.Text(L"FooterCancel"), Command::Cancel},
                        {strings.Text(L"LicenseName"), Command::None},
                        {strings.Text(L"FooterLicense"), Command::License}});
        page.name = strings.Text(upgrade ? L"InstallUpgradeHeader" : L"InstallHeader");
        return page;
      }

    case Stage::Planning:
    case Stage::Applying: {
      Page page = Fit(PageKind::Progress, kLargeHero, graphics, withRail(1), [&](Builder& builder, Page& p) {
        float y = builder.Text(L"0%", kPercent, Primary(), HeroBottom(p) + 14, kMargin, kContent, Slot::Percent);
        y = builder.Text(L" ", kStatus, Secondary(), y + 2, kMargin, kContent, Slot::Status);
        p.bar = D2D1::RectF(kMargin, y + 22, kWidth - kMargin, y + 24);
        return y + 24;
      }, kFooterTop - 16);
      if (snapshot.cancellable && !snapshot.canceled) {
        Builder(graphics, page).Footer({{strings.Text(L"FooterCancel"), Command::Cancel}});
      }
      page.name = strings.Text(snapshot.removing ? L"ProgressUninstallHeader"
                               : snapshot.flow == Flow::Upgrade ? L"ProgressUpgradeHeader"
                                                                : L"ProgressHeader");
      RefreshProgress(page, snapshot, snapshot.progress, strings, graphics);
      return page;
    }

    case Stage::Applied: {
      const wchar_t* header = snapshot.removing                 ? L"SuccessUninstallHeader"
                              : snapshot.flow == Flow::Upgrade ? L"SuccessUpgradeHeader"
                                                               : L"SuccessInstallHeader";
      Page page = Fit(PageKind::Success, kLargeHero, graphics, withRail(2), [&](Builder& builder, Page& p) {
        float y = builder.Text(strings.Text(header), kHeading, Primary(), HeroBottom(p) + 16);
        if (snapshot.restartRequired) {
          y = builder.Text(strings.Text(L"SuccessRestartText"), kBody, Secondary(), y + 8);
        }
        return y;
      }, kButtonTop - 14);
      Builder builder(graphics, page);
      if (snapshot.launchOffered) {
        builder.Button(Kind::Primary, Command::Launch, strings.Text(L"SuccessLaunchButton"));
      } else if (snapshot.restartOffered) {
        builder.Button(Kind::Primary, Command::Restart, strings.Text(L"SuccessRestartButton"));
      } else {
        builder.Button(Kind::Primary, Command::Close, strings.Text(L"SuccessCloseButton"));
      }
      if (snapshot.launchOffered || snapshot.restartOffered) {
        builder.Footer({{strings.Text(L"FooterClose"), Command::Close},
                        {strings.Text(L"FooterLog"), Command::Log}});
      } else {
        builder.Footer({{strings.Text(L"FooterLog"), Command::Log}});
      }
      page.name = strings.Text(header);
      return page;
    }

    case Stage::Failed: {
      const bool canceled = Canceled(snapshot.result);
      const wchar_t* header = canceled                          ? L"FailureCanceledHeader"
                              : snapshot.removing               ? L"FailureUninstallHeader"
                              : snapshot.flow == Flow::Upgrade ? L"FailureUpgradeHeader"
                                                               : L"FailureInstallHeader";
      Page page = Fit(PageKind::Failure, kSmallHero, graphics, bare, [&](Builder& builder, Page& p) {
        float y = builder.Text(strings.Text(header), kHeading, Primary(), HeroBottom(p) + 14);
        y = builder.Text(canceled ? strings.Text(L"FailureCanceledMessage") : FailureText(snapshot), kBody,
                         Secondary(), y + 8);
        if (!canceled && snapshot.failure.empty()) {
          wchar_t code[24] = {};
          ::StringCchPrintfW(code, ARRAYSIZE(code), L"0x%08X", static_cast<unsigned>(snapshot.result));
          y = builder.Text(code, kCode, Tertiary(), y + 8);
        }
        if (snapshot.restartRequired) {
          y = builder.Text(strings.Text(L"FailureRestartText"), kBody, Secondary(), y + 10);
        }
        return y;
      }, kButtonTop - 14);
      Builder builder(graphics, page);
      if (snapshot.restartOffered) {
        builder.Button(Kind::Primary, Command::Restart, strings.Text(L"FailureRestartButton"));
        builder.Footer({{strings.Text(L"FooterClose"), Command::Close},
                        {strings.Text(L"FooterLog"), Command::Log}});
      } else {
        builder.Button(Kind::Primary, Command::Close, strings.Text(L"FailureCloseButton"));
        builder.Footer({{strings.Text(L"FooterLog"), Command::Log}});
      }
      page.name = strings.Text(header);
      return page;
    }
  }
  return Page{};
}

Page BuildLanguagePage(const Strings& strings, Graphics& graphics) {
  constexpr float kListTop = 100;
  constexpr float kOptionHeight = 40;
  Page page;
  page.kind = PageKind::Languages;
  Builder builder(graphics, page);
  builder.TitleBar(strings);

  Element back;
  back.kind = Kind::Link;
  back.command = Command::Back;
  back.text = (RightToLeft() ? L"\u203A  " : L"\u2039  ") + strings.Text(L"LanguageBack");
  back.color = Secondary();
  back.layout = graphics.Layout(back.text, kRowLabel, kContent);
  const float backWidth = Measure(back.layout.Get(), true);
  back.layout->SetMaxWidth(backWidth + 1);
  back.bounds = D2D1::RectF(18, 11, 18 + backWidth, 11 + Measure(back.layout.Get()));
  page.elements.push_back(std::move(back));

  builder.Text(strings.Text(L"LanguageHeader"), kHelpTitle, Primary(), 50);

  const LANGID current = strings.Language();
  const auto languages = Languages();
  for (size_t i = 0; i < languages.size(); ++i) {
    Element option;
    option.kind = Kind::Option;
    option.command = Command::PickLanguage;
    option.answer = static_cast<int>(i);
    option.text = languages[i].name;
    option.flag = languages[i].flag;
    option.on = languages[i].id == current || (i == 0 && &LanguageOf(current) == &languages[0]);
    option.scrolls = true;
    option.layout = graphics.Layout(option.text, kRowLabel, kContent - 80);
    const float top = kListTop + static_cast<float>(i) * kOptionHeight;
    option.bounds = D2D1::RectF(kMargin, top, kWidth - kMargin, top + kOptionHeight);
    page.elements.push_back(std::move(option));
  }
  page.clip = D2D1::RectF(0, kListTop - 4, kWidth, kHeight - 16);
  page.content = static_cast<float>(languages.size()) * kOptionHeight + 8;
  page.name = strings.Text(L"LanguageHeader");
  return page;
}

void RefreshProgress(Page& page, const Snapshot& snapshot, int percent, const Strings& strings,
                     Graphics& graphics) {
  for (Element& element : page.elements) {
    if (element.slot == Slot::Percent) {
      const std::wstring number = std::to_wstring(std::clamp(percent, 0, 100));
      element.text = number + L"%";
      const float width = element.bounds.right - element.bounds.left;
      element.layout = graphics.Layout(element.text, kPercent, width);
      if (element.layout) {
        element.layout->SetFontSize(22, DWRITE_TEXT_RANGE{static_cast<UINT32>(number.size()), 1});
      }
    } else if (element.slot == Slot::Status) {
      std::wstring id = snapshot.rollingBack ? L"StatusRollingBack" : snapshot.status;
      if (id.empty()) {
        id = L"StatusPreparing";
      }
      element.text = strings.Text(id);
      element.layout = graphics.Layout(element.text, kStatus, element.bounds.right - element.bounds.left);
    }
  }
}

namespace {

void MirrorElements(std::vector<Element>& elements) {
  for (Element& element : elements) {
    const float left = element.bounds.left;
    element.bounds.left = kWidth - element.bounds.right;
    element.bounds.right = kWidth - left;
  }
}

}  // namespace

void Mirror(Page& page) {
  MirrorElements(page.elements);
  for (D2D1_POINT_2F& mark : page.rail.marks) {
    mark.x = kWidth - mark.x;
  }
  for (auto& [from, to] : page.rail.links) {
    const float start = from;
    from = kWidth - to;
    to = kWidth - start;
  }
}

void Mirror(Overlay& overlay) {
  MirrorElements(overlay.elements);
}

Overlay BuildPrompt(const std::wstring& text, UINT buttons, const Strings& strings, Graphics& graphics) {
  struct Choice {
    int answer;
    const wchar_t* label;
  };
  std::vector<Choice> choices;
  switch (buttons & MB_TYPEMASK) {
    case MB_OKCANCEL:
      choices = {{IDCANCEL, L"ButtonCancel"}, {IDOK, L"ButtonOk"}};
      break;
    case MB_ABORTRETRYIGNORE:
      choices = {{IDABORT, L"ButtonAbort"}, {IDIGNORE, L"ButtonIgnore"}, {IDRETRY, L"ButtonRetry"}};
      break;
    case MB_YESNOCANCEL:
      choices = {{IDCANCEL, L"ButtonCancel"}, {IDNO, L"ButtonNo"}, {IDYES, L"ButtonYes"}};
      break;
    case MB_YESNO:
      choices = {{IDNO, L"ButtonNo"}, {IDYES, L"ButtonYes"}};
      break;
    case MB_RETRYCANCEL:
      choices = {{IDCANCEL, L"ButtonCancel"}, {IDRETRY, L"ButtonRetry"}};
      break;
    case MB_CANCELTRYCONTINUE:
      choices = {{IDCANCEL, L"ButtonCancel"}, {IDCONTINUE, L"ButtonContinue"}, {IDTRYAGAIN, L"ButtonTryAgain"}};
      break;
    default:
      choices = {{IDOK, L"ButtonOk"}};
      break;
  }
  Overlay overlay;
  overlay.text = text;
  overlay.escape = choices.front().answer;
  const float inner = kContent - 48;
  Element message;
  message.kind = Kind::Text;
  message.text = text;
  message.layout = graphics.Layout(text, kPromptText, inner);
  const float textHeight = std::min(Measure(message.layout.Get()), 300.0f);
  const float panelHeight = 24 + textHeight + 22 + 40 + 24;
  const float top = (kHeight - panelHeight) / 2;
  overlay.panel = D2D1::RectF(kMargin, top, kWidth - kMargin, top + panelHeight);
  message.bounds = D2D1::RectF(kMargin + 24, top + 24, kMargin + 24 + inner, top + 24 + textHeight);
  overlay.elements.push_back(std::move(message));
  const float gap = 8;
  const float width = (inner - gap * (choices.size() - 1)) / choices.size();
  float left = kMargin + 24;
  const float buttonTop = top + 24 + textHeight + 22;
  for (size_t i = 0; i < choices.size(); ++i) {
    Element button;
    button.kind = i + 1 == choices.size() ? Kind::Primary : Kind::Secondary;
    button.command = Command::Answer;
    button.answer = choices[i].answer;
    button.text = strings.Text(choices[i].label);
    button.bounds = D2D1::RectF(left, buttonTop, left + width, buttonTop + 40);
    button.layout = graphics.Layout(button.text, kButton, width);
    overlay.elements.push_back(std::move(button));
    left += width + gap;
  }
  return overlay;
}

Overlay BuildConfirmCancel(const Strings& strings, Graphics& graphics) {
  Overlay overlay = BuildPrompt(strings.Text(L"ConfirmCancelMessage"), MB_YESNO, strings, graphics);
  for (Element& element : overlay.elements) {
    if (element.command != Command::Answer) {
      continue;
    }
    element.text = strings.Text(element.answer == IDYES ? L"ConfirmCancelStay" : L"ConfirmCancelLeave");
    element.kind = element.answer == IDYES ? Kind::Primary : Kind::Secondary;
    element.layout = graphics.Layout(element.text, kButton, element.bounds.right - element.bounds.left);
  }
  overlay.escape = IDYES;
  return overlay;
}

}  // namespace verqis::setup
