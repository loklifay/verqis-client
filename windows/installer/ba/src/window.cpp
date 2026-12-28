#include "window.h"

#include "automation.h"
#include "languages.h"
#include "status.h"
#include "resource.h"

namespace verqis::setup {

namespace {

constexpr wchar_t kClassName[] = L"VerqisSetupWindow";
constexpr UINT_PTR kTwinkleTimer = 1;
constexpr UINT_PTR kCreepTimer = 2;
constexpr UINT kCreepInterval = 250;
constexpr UINT kTwinkleInterval = 66;
constexpr double kScatterSeconds = 0.6;
constexpr double kFlashSeconds = 1.1;

using DpiForWindow = UINT(WINAPI*)(HWND);

UINT WindowDpi(HWND hwnd) {
  static const auto query = reinterpret_cast<DpiForWindow>(
      ::GetProcAddress(::GetModuleHandleW(L"user32.dll"), "GetDpiForWindow"));
  if (query && hwnd) {
    return query(hwnd);
  }
  const HDC screen = ::GetDC(nullptr);
  const UINT dpi = static_cast<UINT>(::GetDeviceCaps(screen, LOGPIXELSX));
  ::ReleaseDC(nullptr, screen);
  return dpi;
}

int Scale(float dips, UINT dpi) {
  return static_cast<int>(std::lround(dips * dpi / USER_DEFAULT_SCREEN_DPI));
}

float Ease(double t) {
  t = std::clamp(t, 0.0, 1.0);
  return static_cast<float>(1 - std::pow(1 - t, 3));
}

D2D1_RECT_F Inflate(const D2D1_RECT_F& rect, float by) {
  return D2D1::RectF(rect.left - by, rect.top - by, rect.right + by, rect.bottom + by);
}

bool Contains(const D2D1_RECT_F& rect, D2D1_POINT_2F point) {
  return point.x >= rect.left && point.x < rect.right && point.y >= rect.top && point.y < rect.bottom;
}

float TextHeight(IDWriteTextLayout* layout) {
  DWRITE_TEXT_METRICS metrics{};
  return layout && SUCCEEDED(layout->GetMetrics(&metrics)) ? metrics.height : 0;
}

}  // namespace

Window::Window(Application& application) : application_(application) {
  ::QueryPerformanceFrequency(&frequency_);
  ::QueryPerformanceCounter(&started_);
}

Window::~Window() {
  if (automation_) {
    automation_->Detach();
    automation_->Release();
    automation_ = nullptr;
  }
  application_.End();
  if (hwnd_) {
    ::DestroyWindow(hwnd_);
  }
}

HRESULT Window::Create() {
  showsUi_ = application_.showsWindow();
  const HINSTANCE instance = ::GetModuleHandleW(nullptr);
  WNDCLASSEXW windowClass{sizeof(windowClass)};
  windowClass.style = CS_DBLCLKS;
  windowClass.lpfnWndProc = Procedure;
  windowClass.hInstance = instance;
  windowClass.hIcon = ::LoadIconW(instance, MAKEINTRESOURCEW(IDI_SETUP));
  windowClass.hIconSm = static_cast<HICON>(::LoadImageW(instance, MAKEINTRESOURCEW(IDI_SETUP), IMAGE_ICON,
                                                       ::GetSystemMetrics(SM_CXSMICON),
                                                       ::GetSystemMetrics(SM_CYSMICON), 0));
  windowClass.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  windowClass.lpszClassName = kClassName;
  if (!::RegisterClassExW(&windowClass) && ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return HRESULT_FROM_WIN32(::GetLastError());
  }

  if (showsUi_) {
    UseLightPalette(SystemPrefersLight());
    UseRightToLeft(application_.strings().RightToLeft());
    const HRESULT hr = graphics_.Initialize();
    if (FAILED(hr)) {
      return hr;
    }
    if (FAILED(logo_.Load(graphics_.imaging(), IDR_LOGO))) {
      BalLog(BOOTSTRAPPER_LOG_LEVEL_STANDARD, "The logo did not load; the window goes without it.");
    }
    stars_.Arrange(kWidth, kHeight, 150);
    ReadMotionSetting();
  }

  const std::wstring caption = application_.strings().Text(L"Caption");
  hwnd_ = ::CreateWindowExW(0, kClassName, caption.c_str(),
                            WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_CLIPCHILDREN,
                            CW_USEDEFAULT, CW_USEDEFAULT, 100, 100, nullptr, nullptr, instance, this);
  if (!hwnd_) {
    return HRESULT_FROM_WIN32(::GetLastError());
  }
  application_.Begin(this);
  taskbarCreated_ = ::RegisterWindowMessageW(L"TaskbarButtonCreated");

  dpi_ = WindowDpi(hwnd_);
  const POINT cursor = [] {
    POINT point{};
    ::GetCursorPos(&point);
    return point;
  }();
  MONITORINFO monitor{sizeof(monitor)};
  ::GetMonitorInfoW(::MonitorFromPoint(cursor, MONITOR_DEFAULTTOPRIMARY), &monitor);
  const int width = Scale(kWidth, dpi_);
  const int height = Scale(kHeight, dpi_);
  const RECT& area = monitor.rcWork;
  ::SetWindowPos(hwnd_, nullptr, area.left + (area.right - area.left - width) / 2,
                 area.top + (area.bottom - area.top - height) / 2, width, height,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);

  if (showsUi_) {
    const MARGINS margins{0, 0, 1, 0};
    ::DwmExtendFrameIntoClientArea(hwnd_, &margins);
    const DWORD round = 2;
    ::DwmSetWindowAttribute(hwnd_, 33, &round, sizeof(round));
    ApplyFrameTheme();
    const HRESULT hr = graphics_.Attach(hwnd_, dpi_);
    if (FAILED(hr)) {
      return hr;
    }
  }
  return S_OK;
}

void Window::Show() {
  if (!showsUi_ || visible_) {
    return;
  }
  visible_ = true;
  Rebuild();
  ::ShowWindow(hwnd_, SW_SHOWNORMAL);
  ::SetForegroundWindow(hwnd_);
  if (!still_) {
    ::SetTimer(hwnd_, kTwinkleTimer, kTwinkleInterval, nullptr);
  }
}

void Window::Loop() {
  MSG message{};
  for (;;) {
    if (visible_ && Animating() && !::IsIconic(hwnd_)) {
      while (::PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        if (message.message == WM_QUIT) {
          return;
        }
        ::TranslateMessage(&message);
        ::DispatchMessageW(&message);
      }
      Render();
      continue;
    }
    const BOOL result = ::GetMessageW(&message, nullptr, 0, 0);
    if (result <= 0) {
      return;
    }
    ::TranslateMessage(&message);
    ::DispatchMessageW(&message);
  }
}

LRESULT CALLBACK Window::Procedure(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
  if (message == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCTW*>(lParam);
    auto* window = static_cast<Window*>(create->lpCreateParams);
    window->hwnd_ = hwnd;
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(window));
  }
  auto* window = reinterpret_cast<Window*>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (!window) {
    return ::DefWindowProcW(hwnd, message, wParam, lParam);
  }
  return window->Handle(message, wParam, lParam);
}

LRESULT Window::Handle(UINT message, WPARAM wParam, LPARAM lParam) {
  if (message == taskbarCreated_ && taskbarCreated_ != 0) {
    taskbar_.Reset();
    if (SUCCEEDED(::CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS(taskbar_.GetAddressOf())))) {
      taskbar_->HrInit();
      UpdateTaskbar(snapshot_);
    }
    return 0;
  }

  switch (message) {
    case WM_NCCALCSIZE:
      if (wParam) {
        return 0;
      }
      break;

    case WM_NCHITTEST: {
      const LRESULT hit = ::DefWindowProcW(hwnd_, message, wParam, lParam);
      if (hit != HTCLIENT) {
        return hit;
      }
      POINT point{GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
      ::ScreenToClient(hwnd_, &point);
      const D2D1_POINT_2F dips{point.x * 96.0f / dpi_, point.y * 96.0f / dpi_};
      if (overlay_ || HitTest(dips) >= 0) {
        return HTCLIENT;
      }
      return HTCAPTION;
    }

    case WM_NCMOUSEMOVE:
    case WM_NCMOUSELEAVE:
      SetHover(-1);
      break;

    case WM_DPICHANGED:
      OnDpi(HIWORD(wParam), reinterpret_cast<const RECT*>(lParam));
      return 0;

    case WM_SIZE:
      graphics_.Resize(dpi_);
      return 0;

    case WM_PAINT: {
      PAINTSTRUCT paint;
      ::BeginPaint(hwnd_, &paint);
      Render();
      ::EndPaint(hwnd_, &paint);
      return 0;
    }

    case WM_ERASEBKGND:
      return 1;

    case WM_TIMER:
      if (wParam == kCreepTimer) {
        Creep();
      } else if (wParam == kTwinkleTimer && visible_ && !Animating() && !::IsIconic(hwnd_)) {
        Render();
      }
      return 0;

    case WM_SETTINGCHANGE:
      ReadMotionSetting();
      if (showsUi_ && lParam && std::wstring_view(reinterpret_cast<const wchar_t*>(lParam)) == L"ImmersiveColorSet" &&
          SystemPrefersLight() != Colors().light) {
        UseLightPalette(!Colors().light);
        ApplyFrameTheme();
        Rebuild();
        ::InvalidateRect(hwnd_, nullptr, FALSE);
      }
      break;

    case WM_MOUSEMOVE: {
      if (!tracking_) {
        TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, hwnd_, 0};
        tracking_ = ::TrackMouseEvent(&track) != FALSE;
      }
      SetHover(HitTest(ToDips(lParam)));
      return 0;
    }

    case WM_MOUSEWHEEL:
      if (page_.content > 0) {
        Scroll(-static_cast<float>(GET_WHEEL_DELTA_WPARAM(wParam)) / WHEEL_DELTA * 40);
      }
      return 0;

    case WM_MOUSELEAVE:
      tracking_ = false;
      SetHover(-1);
      return 0;

    case WM_SETCURSOR:
      if (LOWORD(lParam) == HTCLIENT && hover_ >= 0) {
        ::SetCursor(::LoadCursorW(nullptr, IDC_HAND));
        return TRUE;
      }
      break;

    case WM_LBUTTONDOWN:
    case WM_LBUTTONDBLCLK:
      pressed_ = HitTest(ToDips(lParam));
      if (pressed_ >= 0) {
        ::SetCapture(hwnd_);
        focusVisible_ = false;
        ::InvalidateRect(hwnd_, nullptr, FALSE);
      }
      return 0;

    case WM_LBUTTONUP: {
      const int released = HitTest(ToDips(lParam));
      const int pressed = pressed_;
      pressed_ = -1;
      ::ReleaseCapture();
      if (pressed >= 0 && released == pressed) {
        focus_ = pressed;
        Activate(pressed);
      }
      ::InvalidateRect(hwnd_, nullptr, FALSE);
      return 0;
    }

    case WM_KEYDOWN:
      switch (wParam) {
        case VK_TAB:
          MoveFocus(::GetKeyState(VK_SHIFT) < 0 ? -1 : 1);
          return 0;
        case VK_DOWN:
        case VK_RIGHT:
          MoveFocus(1);
          return 0;
        case VK_UP:
        case VK_LEFT:
          MoveFocus(-1);
          return 0;
        case VK_RETURN:
        case VK_SPACE:
          if (focus_ >= 0) {
            focusVisible_ = true;
            Activate(focus_);
          }
          return 0;
        case VK_ESCAPE:
          if (overlay_) {
            Answer(overlay_->escape);
          } else if (picking_) {
            picking_ = false;
            Rebuild();
            ::InvalidateRect(hwnd_, nullptr, FALSE);
          } else {
            ::PostMessageW(hwnd_, WM_CLOSE, 0, 0);
          }
          return 0;
      }
      break;

    case WM_GETOBJECT:
      if (static_cast<long>(lParam) == static_cast<long>(UiaRootObjectId)) {
        if (!automation_) {
          automation_ = new AutomationRoot(this);
        }
        return ::UiaReturnRawElementProvider(hwnd_, wParam, lParam, automation_);
      }
      break;

    case WM_CLOSE:
      OnClose();
      return 0;

    case WM_DESTROY:
      ::KillTimer(hwnd_, kTwinkleTimer);
      ::KillTimer(hwnd_, kCreepTimer);
      if (prompt_) {
        prompt_->answer = overlay_ ? overlay_->escape : IDCANCEL;
        ::SetEvent(prompt_->answered);
        prompt_ = nullptr;
      }
      if (confirming_) {
        confirming_ = false;
        application_.ReleaseCancel(true);
      }
      if (automation_) {
        ::UiaReturnRawElementProvider(hwnd_, 0, 0, nullptr);
      }
      application_.End();
      ::PostQuitMessage(0);
      hwnd_ = nullptr;
      return 0;

    case kShowRequested:
      Show();
      return 0;

    case kDetectRequested:
      application_.Detect();
      return 0;

    case kPlanRequested:
      application_.Plan(static_cast<BOOTSTRAPPER_ACTION>(wParam));
      return 0;

    case kApplyRequested:
      application_.Apply();
      return 0;

    case kStageChanged:
      OnStage();
      return 0;

    case kProgressChanged:
      OnProgress();
      return 0;

    case kPromptPosted:
      OnPrompt(reinterpret_cast<Prompt*>(lParam));
      return 0;

    case kAutomationInvoke:
      if (static_cast<int>(lParam) == generation_) {
        focus_ = static_cast<int>(wParam);
        Activate(focus_);
      }
      return 0;
  }
  return ::DefWindowProcW(hwnd_, message, wParam, lParam);
}

void Window::OnStage() {
  const PageKind before = page_.kind;
  snapshot_ = application_.Read();
  if (snapshot_.stage >= Stage::Applied && application_.display() != BOOTSTRAPPER_DISPLAY_FULL) {
    ::PostMessageW(hwnd_, WM_CLOSE, 0, 0);
    return;
  }
  if (snapshot_.stage == Stage::Detected && !choicesRead_) {
    choicesRead_ = true;
    choices_.shortcut = EngineFlag(L"DESKTOPSHORTCUT");
    choices_.autostart = EngineFlag(L"AUTOSTART");
    choices_.removeData = EngineFlag(L"REMOVEUSERDATA");
  }
  if (!showsUi_) {
    return;
  }
  if (snapshot_.stage == Stage::Failed || snapshot_.stage == Stage::Help) {
    Show();
  }
  if (!visible_) {
    return;
  }
  Rebuild();
  const double time = now_;
  if (page_.kind == PageKind::Progress && before != PageKind::Progress) {
    scatterFrom_ = before == PageKind::Blank ? 0.0f : assembled_;
    scatterStart_ = before == PageKind::Blank ? -1 : time;
    if (before == PageKind::Blank) {
      assembled_ = 0;
    }
    shownProgress_ = 0;
    displayed_ = 0;
    realProgress_ = -1;
    shownPercent_ = -1;
    Creep();
    ::SetTimer(hwnd_, kCreepTimer, kCreepInterval, nullptr);
  } else if (page_.kind == PageKind::Success && before != PageKind::Success) {
    flashStart_ = time + 0.25;
  } else if (page_.kind == PageKind::Failure) {
    scatterStart_ = -1;
  }
  if (page_.kind != PageKind::Progress) {
    ::KillTimer(hwnd_, kCreepTimer);
  } else {
    shownPercent_ = -1;
    Creep();
  }
  UpdateTaskbar(snapshot_);
  ::InvalidateRect(hwnd_, nullptr, FALSE);
}

void Window::OnProgress() {
  snapshot_ = application_.Read();
  if (!visible_ || page_.kind != PageKind::Progress) {
    return;
  }
  const bool footer = std::any_of(page_.elements.begin(), page_.elements.end(),
                                  [](const Element& element) { return element.command == Command::Cancel; });
  if (footer != (snapshot_.cancellable && !snapshot_.canceled)) {
    Rebuild();
    shownPercent_ = -1;
  }
  RefreshProgress(page_, snapshot_, std::max(0, shownPercent_), application_.strings(), graphics_);
  Creep();
  ::InvalidateRect(hwnd_, nullptr, FALSE);
}

void Window::OnPrompt(Prompt* prompt) {
  if (!showsUi_ || !visible_ || prompt_) {
    ::SetEvent(prompt->answered);
    return;
  }
  prompt_ = prompt;
  overlay_ = BuildPrompt(prompt->text, prompt->buttons, application_.strings(), graphics_);
  if (RightToLeft()) {
    Mirror(*overlay_);
  }
  focus_ = static_cast<int>(overlay_->elements.size()) - 1;
  hover_ = -1;
  ++generation_;
  NotifyAutomation(true);
  ::InvalidateRect(hwnd_, nullptr, FALSE);
}

void Window::OnClose() {
  if (overlay_) {
    Answer(overlay_->escape);
    return;
  }
  switch (application_.RequestClose()) {
    case CloseRequest::Close:
      ::DestroyWindow(hwnd_);
      break;
    case CloseRequest::Confirm:
      overlay_ = BuildConfirmCancel(application_.strings(), graphics_);
      if (RightToLeft()) {
        Mirror(*overlay_);
      }
      confirming_ = true;
      application_.HoldCancel();
      focus_ = static_cast<int>(overlay_->elements.size()) - 1;
      for (int i = 0; i < static_cast<int>(overlay_->elements.size()); ++i) {
        if (overlay_->elements[i].answer == IDYES) {
          focus_ = i;
        }
      }
      hover_ = -1;
      ++generation_;
      NotifyAutomation(true);
      ::InvalidateRect(hwnd_, nullptr, FALSE);
      break;
    case CloseRequest::Ignore:
      break;
  }
}

void Window::Answer(int answer) {
  if (!overlay_) {
    return;
  }
  overlay_.reset();
  hover_ = -1;
  pressed_ = -1;
  if (prompt_) {
    prompt_->answer = answer;
    ::SetEvent(prompt_->answered);
    prompt_ = nullptr;
  }
  if (confirming_) {
    confirming_ = false;
    application_.ReleaseCancel(answer == IDNO);
    snapshot_ = application_.Read();
  }
  Rebuild();
  ::InvalidateRect(hwnd_, nullptr, FALSE);
}

void Window::OnDpi(UINT dpi, const RECT* suggested) {
  dpi_ = dpi;
  ::SetWindowPos(hwnd_, nullptr, suggested->left, suggested->top, Scale(kWidth, dpi),
                 Scale(kHeight, dpi), SWP_NOZORDER | SWP_NOACTIVATE);
  graphics_.Resize(dpi_);
  ::InvalidateRect(hwnd_, nullptr, FALSE);
}

void Window::Rebuild() {
  if (!showsUi_) {
    return;
  }
  const PageKind before = page_.kind;
  const Command focused =
      focus_ >= 0 && focus_ < static_cast<int>(page_.elements.size()) && !overlay_
          ? page_.elements[focus_].command
          : Command::None;
  if (picking_ && snapshot_.stage > Stage::Detected) {
    picking_ = false;
  }
  page_ = picking_ ? BuildLanguagePage(application_.strings(), graphics_)
                   : BuildPage(snapshot_, application_.strings(), graphics_, choices_,
                               application_.display() == BOOTSTRAPPER_DISPLAY_PASSIVE);
  if (RightToLeft()) {
    Mirror(page_);
  }
  ::SetWindowTextW(hwnd_, application_.strings().Text(L"Caption").c_str());
  ++generation_;
  if (overlay_) {
    NotifyAutomation(true);
    return;
  }
  if (before != page_.kind) {
    focusVisible_ = false;
  }
  focus_ = -1;
  for (int i = 0; i < static_cast<int>(page_.elements.size()); ++i) {
    const Element& element = page_.elements[i];
    if (before == page_.kind && focused != Command::None && element.command == focused) {
      focus_ = i;
      break;
    }
    if (focus_ < 0 && (element.kind == Kind::Primary || (element.kind == Kind::Option && element.on))) {
      focus_ = i;
    }
  }
  if (focus_ < 0) {
    for (int i = 0; i < static_cast<int>(page_.elements.size()); ++i) {
      if (page_.elements[i].Focusable() && page_.elements[i].kind != Kind::Minimize &&
          page_.elements[i].kind != Kind::Close) {
        focus_ = i;
        break;
      }
    }
  }
  hover_ = -1;
  NotifyAutomation(true);
}

const std::vector<Element>& Window::Elements() const {
  return overlay_ ? overlay_->elements : page_.elements;
}

int Window::HitTest(D2D1_POINT_2F point) const {
  const auto& elements = Elements();
  for (int i = static_cast<int>(elements.size()) - 1; i >= 0; --i) {
    const Element& element = elements[i];
    if (element.scrolls && !Contains(page_.clip, point)) {
      continue;
    }
    if (element.Focusable() && Contains(Inflate(Visible(element), element.kind == Kind::Link ? 4.0f : 0.0f), point)) {
      return i;
    }
  }
  return -1;
}

D2D1_RECT_F Window::Visible(const Element& element) const {
  if (!element.scrolls) {
    return element.bounds;
  }
  return D2D1::RectF(element.bounds.left, element.bounds.top - scroll_, element.bounds.right,
                     element.bounds.bottom - scroll_);
}

void Window::Scroll(float by) {
  const float room = page_.clip.bottom - page_.clip.top;
  const float limit = std::max(0.0f, page_.content - room);
  const float next = std::clamp(scroll_ + by, 0.0f, limit);
  if (next != scroll_) {
    scroll_ = next;
    hover_ = -1;
    ::InvalidateRect(hwnd_, nullptr, FALSE);
  }
}

void Window::Reveal(int index) {
  const auto& elements = Elements();
  if (index < 0 || index >= static_cast<int>(elements.size()) || !elements[index].scrolls) {
    return;
  }
  const D2D1_RECT_F shown = Visible(elements[index]);
  if (shown.top < page_.clip.top) {
    Scroll(shown.top - page_.clip.top);
  } else if (shown.bottom > page_.clip.bottom) {
    Scroll(shown.bottom - page_.clip.bottom);
  }
}

D2D1_POINT_2F Window::ToDips(LPARAM lParam) const {
  return D2D1::Point2F(GET_X_LPARAM(lParam) * 96.0f / dpi_, GET_Y_LPARAM(lParam) * 96.0f / dpi_);
}

void Window::SetHover(int index) {
  if (hover_ != index) {
    hover_ = index;
    ::InvalidateRect(hwnd_, nullptr, FALSE);
  }
}

void Window::MoveFocus(int direction) {
  const auto& elements = Elements();
  const int count = static_cast<int>(elements.size());
  if (count == 0) {
    return;
  }
  focusVisible_ = true;
  int index = focus_;
  for (int step = 0; step < count; ++step) {
    index = (index + direction + count) % count;
    if (elements[index].Focusable()) {
      focus_ = index;
      break;
    }
  }
  Reveal(focus_);
  NotifyAutomation(false);
  ::InvalidateRect(hwnd_, nullptr, FALSE);
}

void Window::FocusElement(int index) {
  const auto& elements = Elements();
  if (index >= 0 && index < static_cast<int>(elements.size()) && elements[index].Focusable()) {
    focus_ = index;
    ::InvalidateRect(hwnd_, nullptr, FALSE);
  }
}

void Window::Activate(int index) {
  const auto& elements = Elements();
  if (index < 0 || index >= static_cast<int>(elements.size())) {
    return;
  }
  const Element element = elements[index];
  switch (element.command) {
    case Command::Minimize:
      ::ShowWindow(hwnd_, SW_MINIMIZE);
      break;
    case Command::Close:
    case Command::Cancel:
      ::PostMessageW(hwnd_, WM_CLOSE, 0, 0);
      break;
    case Command::Install:
      BalSetNumericVariable(L"DESKTOPSHORTCUT", choices_.shortcut ? 1 : 0);
      BalSetNumericVariable(L"AUTOSTART", choices_.autostart ? 1 : 0);
      application_.Plan(BOOTSTRAPPER_ACTION_INSTALL);
      break;
    case Command::Uninstall:
      BalSetNumericVariable(L"REMOVEUSERDATA", choices_.removeData ? 1 : 0);
      application_.Plan(BOOTSTRAPPER_ACTION_UNINSTALL);
      break;
    case Command::Launch:
      application_.Launch();
      ::DestroyWindow(hwnd_);
      break;
    case Command::Restart:
      application_.Restart();
      break;
    case Command::License:
      application_.OpenLicense();
      break;
    case Command::Log:
      application_.OpenLog();
      break;
    case Command::ToggleShortcut:
    case Command::ToggleAutostart:
    case Command::ToggleRemoveData: {
      bool& choice = element.command == Command::ToggleShortcut    ? choices_.shortcut
                     : element.command == Command::ToggleAutostart ? choices_.autostart
                                                                   : choices_.removeData;
      choice = !choice;
      page_.elements[index].on = choice;
      if (automation_) {
        automation_->ToggleChanged(index, choice);
      }
      break;
    }
    case Command::Answer:
      Answer(element.answer);
      break;
    case Command::Languages:
      picking_ = true;
      scroll_ = 0;
      Rebuild();
      Reveal(focus_);
      break;
    case Command::Back:
      picking_ = false;
      Rebuild();
      break;
    case Command::PickLanguage: {
      const auto languages = Languages();
      if (element.answer >= 0 && element.answer < static_cast<int>(languages.size()) &&
          SUCCEEDED(application_.SwitchLanguage(languages[element.answer].folder))) {
        UseRightToLeft(application_.strings().RightToLeft());
      }
      picking_ = false;
      Rebuild();
      break;
    }
    case Command::None:
      break;
  }
  if (hwnd_) {
    ::InvalidateRect(hwnd_, nullptr, FALSE);
  }
}

RECT Window::ScreenRect(const D2D1_RECT_F& bounds) const {
  RECT rect{Scale(bounds.left, dpi_), Scale(bounds.top, dpi_), Scale(bounds.right, dpi_),
            Scale(bounds.bottom, dpi_)};
  ::MapWindowPoints(hwnd_, nullptr, reinterpret_cast<POINT*>(&rect), 2);
  return rect;
}

int Window::ElementAt(POINT screen) const {
  ::ScreenToClient(hwnd_, &screen);
  const D2D1_POINT_2F point{screen.x * 96.0f / dpi_, screen.y * 96.0f / dpi_};
  const auto& elements = Elements();
  for (int i = static_cast<int>(elements.size()) - 1; i >= 0; --i) {
    if (elements[i].kind != Kind::Rule && Contains(Visible(elements[i]), point)) {
      return i;
    }
  }
  return -1;
}

void Window::ApplyFrameTheme() {
  const BOOL dark = Colors().light ? FALSE : TRUE;
  ::DwmSetWindowAttribute(hwnd_, 20, &dark, sizeof(dark));
  const COLORREF border = Colors().light ? RGB(218, 218, 224) : RGB(38, 38, 44);
  ::DwmSetWindowAttribute(hwnd_, 34, &border, sizeof(border));
}

void Window::ReadMotionSetting() {
  BOOL animations = TRUE;
  ::SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animations, 0);
  still_ = !animations || ::GetSystemMetrics(SM_REMOTESESSION) != 0;
  if (still_ && hwnd_) {
    ::KillTimer(hwnd_, kTwinkleTimer);
  } else if (!still_ && visible_) {
    ::SetTimer(hwnd_, kTwinkleTimer, kTwinkleInterval, nullptr);
  }
}

bool Window::Animating() const {
  if (still_) {
    return false;
  }
  if (page_.kind == PageKind::Progress) {
    return true;
  }
  if (flashStart_ >= 0 && now_ < flashStart_ + kFlashSeconds) {
    return true;
  }
  if (page_.kind == PageKind::Failure && grey_ < 0.999f) {
    return true;
  }
  if (page_.heroSize > 0 && page_.kind != PageKind::Failure && assembled_ < 0.999f) {
    return true;
  }
  return std::any_of(page_.elements.begin(), page_.elements.end(), [](const Element& element) {
    return element.kind == Kind::Toggle && std::abs(element.knob - (element.on ? 1.0f : 0.0f)) > 0.001f;
  });
}

double Window::Now() const {
  LARGE_INTEGER counter{};
  ::QueryPerformanceCounter(&counter);
  return static_cast<double>(counter.QuadPart - started_.QuadPart) / frequency_.QuadPart;
}

/// Moves the number shown towards the real one, or past it while Burn is
/// silent. It runs backwards only while the changes roll back.
void Window::Creep() {
  if (page_.kind != PageKind::Progress) {
    return;
  }
  const double now = Now();
  if (snapshot_.progress != realProgress_) {
    realProgress_ = snapshot_.progress;
    realSince_ = now;
  }
  const float creeping = snapshot_.rollingBack || snapshot_.canceled
                             ? static_cast<float>(realProgress_)
                             : CreepingProgress(realProgress_, now - realSince_);
  displayed_ = snapshot_.rollingBack ? creeping : std::max(displayed_, creeping);
  const int percent = static_cast<int>(displayed_);
  if (percent == shownPercent_) {
    return;
  }
  shownPercent_ = percent;
  RefreshProgress(page_, snapshot_, percent, application_.strings(), graphics_);
  UpdateTaskbar(snapshot_);
  ::InvalidateRect(hwnd_, nullptr, FALSE);
}

void Window::Advance() {
  now_ = Now();
  const float delta = static_cast<float>(std::clamp(now_ - lastFrame_, 0.0, 0.1));
  lastFrame_ = now_;
  const float follow = std::min(1.0f, delta * 3.5f);

  const float progress = std::clamp(displayed_ / 100.0f, 0.0f, 1.0f);
  shownProgress_ += (progress - shownProgress_) * std::min(1.0f, delta * 6.0f);

  if (page_.kind == PageKind::Progress) {
    if (scatterStart_ >= 0 && now_ < scatterStart_ + kScatterSeconds) {
      assembled_ = scatterFrom_ * (1 - Ease((now_ - scatterStart_) / kScatterSeconds));
    } else {
      scatterStart_ = -1;
      assembled_ += (shownProgress_ - assembled_) * follow;
    }
  } else if (page_.kind == PageKind::Failure) {
    grey_ = std::min(1.0f, grey_ + delta * 2.5f);
  } else {
    assembled_ += (1 - assembled_) * std::min(1.0f, delta * 4.0f);
    if (1 - assembled_ < 0.001f) {
      assembled_ = 1;
    }
  }
  if (still_) {
    assembled_ = 1;
    grey_ = page_.kind == PageKind::Failure ? 1.0f : 0.0f;
  }
  for (Element& element : page_.elements) {
    if (element.kind == Kind::Toggle) {
      const float target = element.on ? 1.0f : 0.0f;
      element.knob = still_ ? target : element.knob + (target - element.knob) * std::min(1.0f, delta * 14.0f);
      if (std::abs(target - element.knob) < 0.001f) {
        element.knob = target;
      }
    }
  }
}

void Window::Render() {
  ID2D1HwndRenderTarget* target = graphics_.target();
  if (!target || !visible_) {
    return;
  }
  Advance();
  const float scatterBottom =
      page_.bar.bottom > 0 ? page_.bar.top - 16 : page_.hero.y + page_.heroSize / 2 + 40;
  if (page_.heroSize > 0 && (page_.heroSize != arrangedHero_ || scatterBottom != arrangedBottom_)) {
    arrangedHero_ = page_.heroSize;
    arrangedBottom_ = scatterBottom;
    logo_.Arrange(page_.heroSize, D2D1::RectF(20, kTitleBar + 8, kWidth - 20, scatterBottom));
  }

  target->BeginDraw();
  target->Clear(Colors().background);
  stars_.Draw(graphics_, static_cast<float>(now_), still_, page_.kind == PageKind::Failure ? 0.6f : 1.0f);

  if (page_.heroSize > 0) {
    FieldFrame frame;
    frame.time = static_cast<float>(now_);
    frame.assembled = assembled_;
    frame.grey = grey_;
    frame.still = still_;
    frame.lit = page_.kind == PageKind::Progress ? shownProgress_ : 1.0f;
    if (flashStart_ >= 0 && now_ >= flashStart_ && now_ < flashStart_ + kFlashSeconds) {
      frame.flash = static_cast<float>(std::sin((now_ - flashStart_) / kFlashSeconds * 3.14159265));
    }
    logo_.Draw(target, graphics_, page_.hero, frame);
  }

  if (page_.bar.right > page_.bar.left) {
    target->FillRectangle(page_.bar, graphics_.Brush(Ink(0.12f)));
    D2D1_RECT_F fill = page_.bar;
    fill.right = fill.left + (fill.right - fill.left) * shownProgress_;
    target->FillRectangle(fill, graphics_.Brush(snapshot_.rollingBack ? Ink(0.45f) : Ink(0.92f)));
  }

  DrawRail();
  for (int i = 0; i < static_cast<int>(page_.elements.size()); ++i) {
    const Element& element = page_.elements[i];
    if (!element.scrolls) {
      DrawElement(element, overlay_ ? -1 : i);
      continue;
    }
    target->PushAxisAlignedClip(page_.clip, D2D1_ANTIALIAS_MODE_ALIASED);
    target->SetTransform(D2D1::Matrix3x2F::Translation(0, -scroll_));
    DrawElement(element, overlay_ ? -1 : i);
    target->SetTransform(D2D1::Matrix3x2F::Identity());
    target->PopAxisAlignedClip();
  }
  if (overlay_) {
    DrawOverlay();
  }
  DrawFocus();

  const HRESULT hr = target->EndDraw();
  if (hr == D2DERR_RECREATE_TARGET) {
    graphics_.Discard();
    graphics_.Attach(hwnd_, dpi_);
  }
}

void Window::DrawRail() {
  if (!page_.rail.shown) {
    return;
  }
  ID2D1HwndRenderTarget* target = graphics_.target();
  const Rail& rail = page_.rail;
  for (int i = 0; i < 2; ++i) {
    const auto [from, to] = rail.links[i];
    if (to > from) {
      const float y = rail.marks[i].y;
      target->DrawLine(D2D1::Point2F(from, y), D2D1::Point2F(to, y), graphics_.Brush(Ink(0.2f)), 1.0f,
                       graphics_.dashed());
    }
  }
  for (int i = 0; i < 3; ++i) {
    const D2D1_ELLIPSE mark = D2D1::Ellipse(rail.marks[i], 4, 4);
    if (i == rail.current) {
      target->FillEllipse(D2D1::Ellipse(rail.marks[i], 8, 8), graphics_.Brush(Ink(0.1f)));
      target->FillEllipse(mark, graphics_.Brush(Ink(0.96f)));
    } else if (i < rail.current) {
      target->FillEllipse(mark, graphics_.Brush(Ink(0.62f)));
    } else {
      target->DrawEllipse(D2D1::Ellipse(rail.marks[i], 3.5f, 3.5f), graphics_.Brush(Ink(0.3f)), 1.4f);
    }
  }
}

void Window::DrawElement(const Element& element, int index) {
  ID2D1HwndRenderTarget* target = graphics_.target();
  const bool hovered = index >= 0 && index == hover_;
  const bool pressed = hovered && index == pressed_;
  const D2D1_RECT_F& r = element.bounds;
  const float height = r.bottom - r.top;
  const auto centered = [&](IDWriteTextLayout* layout, D2D1_COLOR_F color) {
    const float textHeight = TextHeight(layout);
    target->DrawTextLayout(D2D1::Point2F(r.left, r.top + (height - textHeight) / 2), layout,
                           graphics_.Brush(color));
  };

  switch (element.kind) {
    case Kind::Text:
      if (element.layout) {
        target->DrawTextLayout(D2D1::Point2F(r.left, r.top), element.layout.Get(), graphics_.Brush(element.color));
      }
      break;

    case Kind::Rule:
      target->DrawLine(D2D1::Point2F(r.left, r.top + 0.5f), D2D1::Point2F(r.right, r.top + 0.5f),
                       graphics_.Brush(Ink(0.16f)), 1.0f, graphics_.dashed());
      break;

    case Kind::Primary:
      target->FillRoundedRectangle(D2D1::RoundedRect(r, height / 2, height / 2),
                                   graphics_.Brush(pressed ? Colors().solidPressed : hovered ? Colors().solidHover : Colors().solid));
      centered(element.layout.Get(), Colors().onSolid);
      break;

    case Kind::Secondary:
      if (hovered) {
        target->FillRoundedRectangle(D2D1::RoundedRect(r, height / 2, height / 2),
                                     graphics_.Brush(Ink(pressed ? 0.11f : 0.06f)));
      }
      target->DrawRoundedRectangle(D2D1::RoundedRect(Inflate(r, -0.5f), height / 2, height / 2),
                                   graphics_.Brush(Ink(0.2f)), 1.0f);
      centered(element.layout.Get(), Ink(0.96f));
      break;

    case Kind::Link:
      target->DrawTextLayout(D2D1::Point2F(r.left, r.top), element.layout.Get(),
                             graphics_.Brush(hovered ? Ink(0.9f) : element.color));
      break;

    case Kind::Toggle: {
      if (hovered) {
        target->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(r.left - 10, r.top + 3, r.right + 10, r.bottom - 3), 8, 8),
                                     graphics_.Brush(Ink(0.035f)));
      }
      const bool mirrored = RightToLeft();
      const float labelLeft = mirrored ? r.left + 56 : r.left;
      const float labelHeight = TextHeight(element.layout.Get());
      if (element.hintLayout) {
        target->DrawTextLayout(D2D1::Point2F(labelLeft, r.top + 12), element.layout.Get(), graphics_.Brush(Ink(0.96f)));
        target->DrawTextLayout(D2D1::Point2F(labelLeft, r.top + 14 + labelHeight), element.hintLayout.Get(),
                               graphics_.Brush(Ink(0.42f)));
      } else {
        target->DrawTextLayout(D2D1::Point2F(labelLeft, r.top + (height - labelHeight) / 2), element.layout.Get(),
                               graphics_.Brush(Ink(0.96f)));
      }
      const float centerY = element.hintLayout ? r.top + 12 + labelHeight / 2 : r.top + height / 2;
      const D2D1_RECT_F track = mirrored ? D2D1::RectF(r.left, centerY - 10, r.left + 34, centerY + 10)
                                         : D2D1::RectF(r.right - 34, centerY - 10, r.right, centerY + 10);
      const float k = mirrored ? 1 - element.knob : element.knob;
      const float fill = element.knob;
      target->FillRoundedRectangle(D2D1::RoundedRect(track, 10, 10), graphics_.Brush(Ink(0.96f * fill)));
      target->DrawRoundedRectangle(D2D1::RoundedRect(Inflate(track, -0.5f), 9.5f, 9.5f),
                                   graphics_.Brush(Ink(0.3f + 0.66f * fill)), 1.0f);
      const float knobX = track.left + 3 + (track.right - track.left - 18) * k;
      const D2D1_COLOR_F off = Ink(0.45f);
      const D2D1_COLOR_F on = Colors().background;
      target->FillEllipse(D2D1::Ellipse(D2D1::Point2F(knobX + 6, centerY), 6, 6),
                          graphics_.Brush(D2D1_COLOR_F{off.r + (on.r - off.r) * fill, off.g + (on.g - off.g) * fill,
                                                       off.b + (on.b - off.b) * fill, off.a + (1 - off.a) * fill}));
      break;
    }

    case Kind::Globe:
      DrawGlobe(r, hovered, pressed);
      break;

    case Kind::Option:
      DrawOption(element, hovered, pressed);
      break;

    case Kind::Minimize:
    case Kind::Close: {
      if (hovered) {
        target->FillRoundedRectangle(D2D1::RoundedRect(r, 6, 6), graphics_.Brush(Ink(pressed ? 0.14f : 0.08f)));
      }
      const D2D1_POINT_2F c{(r.left + r.right) / 2, (r.top + r.bottom) / 2};
      ID2D1SolidColorBrush* stroke = graphics_.Brush(hovered ? Ink(0.92f) : Ink(0.55f));
      if (element.kind == Kind::Minimize) {
        target->DrawLine(D2D1::Point2F(c.x - 5, c.y), D2D1::Point2F(c.x + 5, c.y), stroke, 1.1f);
      } else {
        target->DrawLine(D2D1::Point2F(c.x - 4.5f, c.y - 4.5f), D2D1::Point2F(c.x + 4.5f, c.y + 4.5f), stroke, 1.1f);
        target->DrawLine(D2D1::Point2F(c.x - 4.5f, c.y + 4.5f), D2D1::Point2F(c.x + 4.5f, c.y - 4.5f), stroke, 1.1f);
      }
      break;
    }
  }
}

void Window::DrawGlobe(const D2D1_RECT_F& r, bool hovered, bool pressed) {
  ID2D1HwndRenderTarget* target = graphics_.target();
  if (hovered) {
    target->FillRoundedRectangle(D2D1::RoundedRect(r, 6, 6), graphics_.Brush(Ink(pressed ? 0.14f : 0.08f)));
  }
  const D2D1_POINT_2F c{(r.left + r.right) / 2, (r.top + r.bottom) / 2};
  ID2D1SolidColorBrush* stroke = graphics_.Brush(hovered ? Ink(0.92f) : Ink(0.55f));
  target->DrawEllipse(D2D1::Ellipse(c, 6.5f, 6.5f), stroke, 1.1f);
  target->DrawEllipse(D2D1::Ellipse(c, 2.8f, 6.5f), stroke, 1.0f);
  target->DrawLine(D2D1::Point2F(c.x - 6.5f, c.y), D2D1::Point2F(c.x + 6.5f, c.y), stroke, 1.0f);
  target->DrawLine(D2D1::Point2F(c.x - 5.4f, c.y - 3.3f), D2D1::Point2F(c.x + 5.4f, c.y - 3.3f), stroke, 1.0f);
  target->DrawLine(D2D1::Point2F(c.x - 5.4f, c.y + 3.3f), D2D1::Point2F(c.x + 5.4f, c.y + 3.3f), stroke, 1.0f);
}

void Window::DrawOption(const Element& element, bool hovered, bool pressed) {
  ID2D1HwndRenderTarget* target = graphics_.target();
  const D2D1_RECT_F& r = element.bounds;
  const bool mirrored = RightToLeft();
  const float centerY = (r.top + r.bottom) / 2;
  target->DrawLine(D2D1::Point2F(r.left, r.top + 0.5f), D2D1::Point2F(r.right, r.top + 0.5f),
                   graphics_.Brush(Ink(0.12f)), 1.0f, graphics_.dashed());
  if (hovered || element.on) {
    target->FillRoundedRectangle(
        D2D1::RoundedRect(D2D1::RectF(r.left - 10, r.top + 3, r.right + 10, r.bottom - 3), 8, 8),
        graphics_.Brush(Ink(element.on ? (pressed ? 0.1f : 0.07f) : (pressed ? 0.08f : 0.04f))));
  }
  const D2D1_RECT_F flag = mirrored ? D2D1::RectF(r.right - 24, centerY - 8, r.right, centerY + 8)
                                    : D2D1::RectF(r.left, centerY - 8, r.left + 24, centerY + 8);
  if (ID2D1Bitmap* bitmap = graphics_.Flag(element.flag)) {
    target->DrawBitmap(bitmap, flag, 1.0f, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
  }
  target->DrawRectangle(D2D1::RectF(flag.left + 0.5f, flag.top + 0.5f, flag.right - 0.5f, flag.bottom - 0.5f),
                        graphics_.Brush(Ink(0.14f)), 1.0f);
  const float labelHeight = TextHeight(element.layout.Get());
  const float labelLeft = mirrored ? r.left + 44 : r.left + 36;
  target->DrawTextLayout(D2D1::Point2F(labelLeft, centerY - labelHeight / 2), element.layout.Get(),
                         graphics_.Brush(Ink(element.on ? 0.98f : 0.8f)));
  if (element.on) {
    const float x = mirrored ? r.left + 6 : r.right - 14;
    ID2D1SolidColorBrush* stroke = graphics_.Brush(Ink(0.9f));
    target->DrawLine(D2D1::Point2F(x, centerY), D2D1::Point2F(x + 3.5f, centerY + 3.5f), stroke, 1.4f);
    target->DrawLine(D2D1::Point2F(x + 3.5f, centerY + 3.5f), D2D1::Point2F(x + 10, centerY - 3.5f), stroke, 1.4f);
  }
}

void Window::DrawOverlay() {
  ID2D1HwndRenderTarget* target = graphics_.target();
  target->FillRectangle(D2D1::RectF(0, 0, kWidth, kHeight), graphics_.Brush(Colors().scrim));
  const D2D1_ROUNDED_RECT panel = D2D1::RoundedRect(overlay_->panel, 16, 16);
  target->FillRoundedRectangle(panel, graphics_.Brush(Colors().panel));
  target->DrawRoundedRectangle(panel, graphics_.Brush(Ink(0.1f)), 1.0f);
  for (int i = 0; i < static_cast<int>(overlay_->elements.size()); ++i) {
    DrawElement(overlay_->elements[i], i);
  }
}

void Window::DrawFocus() {
  const auto& elements = Elements();
  if (!focusVisible_ || focus_ < 0 || focus_ >= static_cast<int>(elements.size())) {
    return;
  }
  const Element& element = elements[focus_];
  if (!element.Focusable()) {
    return;
  }
  if (element.scrolls) {
    graphics_.target()->PushAxisAlignedClip(page_.clip, D2D1_ANTIALIAS_MODE_ALIASED);
  }
  D2D1_RECT_F ring = Visible(element);
  float radius = 6;
  switch (element.kind) {
    case Kind::Primary:
    case Kind::Secondary:
      ring = Inflate(ring, 3);
      radius = (ring.bottom - ring.top) / 2;
      break;
    case Kind::Toggle:
    case Kind::Option:
      ring = D2D1::RectF(ring.left - 10, ring.top + 3, ring.right + 10, ring.bottom - 3);
      radius = 8;
      break;
    case Kind::Link:
      ring = Inflate(ring, 3);
      radius = 4;
      break;
    default:
      break;
  }
  graphics_.target()->DrawRoundedRectangle(D2D1::RoundedRect(ring, radius, radius),
                                           graphics_.Brush(Ink(0.85f)), 1.5f);
  if (element.scrolls) {
    graphics_.target()->PopAxisAlignedClip();
  }
}

void Window::UpdateTaskbar(const Snapshot& snapshot) {
  if (!taskbar_) {
    return;
  }
  if (page_.kind == PageKind::Progress) {
    TBPFLAG state = TBPF_NORMAL;
    if (snapshot.canceled) {
      state = TBPF_PAUSED;
    } else if (snapshot.rollingBack) {
      state = TBPF_ERROR;
    }
    taskbar_->SetProgressState(hwnd_, state);
    taskbar_->SetProgressValue(hwnd_, static_cast<ULONGLONG>(std::clamp(static_cast<int>(displayed_), 0, 100)), 100);
  } else if (page_.kind == PageKind::Failure) {
    taskbar_->SetProgressState(hwnd_, TBPF_ERROR);
    taskbar_->SetProgressValue(hwnd_, 100, 100);
  } else {
    taskbar_->SetProgressState(hwnd_, TBPF_NOPROGRESS);
  }
}

void Window::NotifyAutomation(bool structure) {
  if (automation_) {
    automation_->Changed(structure);
  }
}

}  // namespace verqis::setup
