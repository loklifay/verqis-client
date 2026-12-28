#include "window_plugin.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <propkey.h>
#include <propsys.h>
#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <deque>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "channel_arguments.h"
#include "utils.h"
#include "win32_window.h"

namespace window_plugin {
namespace {

using channel_arguments::Find;
using channel_arguments::Flag;
using channel_arguments::Number;
using channel_arguments::Text;
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

// Short enough that an engine which can no longer draw still leaves a window
// that can be closed.
constexpr UINT kRevealTimeoutMs = 1500;
constexpr UINT_PTR kRevealTimer = 1;
constexpr UINT_PTR kViewSubclass = 1;

// Tells a handed-over launch from data other programs send. A command line is
// at most 32767 characters.
constexpr ULONG_PTR kForwardedLaunch = 0x5651534C;
constexpr DWORD kForwardedLinkLimit = 4 * 32767;
constexpr UINT kForwardTimeoutMs = 3000;

// How long a handed-over launch waits for a copy to take it: a restarting copy
// has let go of the lock, and the one in its place has not yet said so.
constexpr ULONGLONG kHandOverWindowMs = 5000;
constexpr DWORD kHandOverRetryMs = 100;

// Handed-over launches wait here until the import takes them. Past this many a
// copy is told its link was not taken.
constexpr size_t kPendingLaunchLimit = 16;

// A drop of a whole folder's worth is not an import anybody meant.
constexpr UINT kDroppedLimit = 8;

// At 96 dpi: enough of the caption inside a work area to drag it back by.
constexpr LONG kReachableWidth = 120;
constexpr LONG kReachableHeight = 40;

// No shortcut may carry it: a window the taskbar ties to a shortcut is drawn
// with the shortcut's icon, and `WM_SETICON` no longer reaches its button.
constexpr wchar_t kAppUserModelId[] = L"Verqis.Client";

HWND g_window = nullptr;
HWND g_view = nullptr;
flutter::FlutterViewController* g_controller = nullptr;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;
std::deque<std::string> g_pending_launches;

// Set while Dart holds the single-instance lock. Only its holder imports a
// handed-over launch.
bool g_takes_launches = false;

// Held until Dart takes it: the loss may come before anything listens there.
std::atomic<bool> g_renderer_lost{false};

enum class Shape { kWindow, kPanel };

Shape g_shape = Shape::kWindow;

// Logical pixels, applied at the scale of the monitor the window is on.
SIZE g_minimum = {0, 0};
bool g_maximized = false;
bool g_sizing = false;

std::wstring g_icon_path;
HICON g_icon_small = nullptr;
HICON g_icon_big = nullptr;

std::unique_ptr<flutter::MethodResult<EncodableValue>> g_reveal;
bool g_reveal_activates = false;
unsigned g_reveal_generation = 0;

// Set around the reveal's own `ShowWindow`. Any other show is somebody else's.
bool g_revealing = false;

// Kept until Dart asks: a show may come before the engine exists.
constexpr size_t kForeignShowLimit = 8;
std::vector<EncodableValue> g_foreign_shows;
bool g_watching_shows = false;

std::optional<RECT> Frame(const EncodableMap& arguments) {
  const EncodableValue* value = Find(arguments, "frame");
  const auto* sides =
      value == nullptr ? nullptr : std::get_if<EncodableList>(value);
  if (sides == nullptr || sides->size() != 4) return std::nullopt;
  LONG edges[4];
  for (size_t index = 0; index < 4; ++index) {
    const std::optional<int64_t> side = channel_arguments::Integer((*sides)[index]);
    if (!side) return std::nullopt;
    edges[index] = static_cast<LONG>(*side);
  }
  if (edges[2] <= edges[0] || edges[3] <= edges[1]) return std::nullopt;
  return RECT{edges[0], edges[1], edges[2], edges[3]};
}

EncodableValue Encode(const RECT& rect) {
  return EncodableValue(EncodableList{
      EncodableValue(static_cast<int64_t>(rect.left)),
      EncodableValue(static_cast<int64_t>(rect.top)),
      EncodableValue(static_cast<int64_t>(rect.right)),
      EncodableValue(static_cast<int64_t>(rect.bottom)),
  });
}

double ScaleOf(HMONITOR monitor) {
  return FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
}

std::optional<RECT> WorkAreaOf(HMONITOR monitor) {
  MONITORINFO info = {};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfoW(monitor, &info)) return std::nullopt;
  return info.rcWork;
}

// A window filling the monitor reads as full screen and hides an auto-hide
// taskbar for good. The edge left free matches Chromium's.
constexpr int kHiddenTaskbarEdge = 2;

void LeaveHiddenTaskbarEdge(HMONITOR monitor, RECT& client) {
  APPBARDATA state = {};
  state.cbSize = sizeof(state);
  if (!(SHAppBarMessage(ABM_GETSTATE, &state) & ABS_AUTOHIDE)) return;
  MONITORINFO info = {};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfoW(monitor, &info)) return;
  for (const UINT edge : {ABE_BOTTOM, ABE_TOP, ABE_LEFT, ABE_RIGHT}) {
    APPBARDATA bar = {};
    bar.cbSize = sizeof(bar);
    bar.uEdge = edge;
    bar.rc = info.rcMonitor;
    if (SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &bar) == 0) continue;
    switch (edge) {
      case ABE_BOTTOM:
        client.bottom -= kHiddenTaskbarEdge;
        break;
      case ABE_TOP:
        client.top += kHiddenTaskbarEdge;
        break;
      case ABE_LEFT:
        client.left += kHiddenTaskbarEdge;
        break;
      case ABE_RIGHT:
        client.right -= kHiddenTaskbarEdge;
        break;
    }
    return;
  }
}

RECT OnScreen(const RECT& frame) {
  const HMONITOR monitor = MonitorFromRect(&frame, MONITOR_DEFAULTTONEAREST);
  const std::optional<RECT> area = WorkAreaOf(monitor);
  if (!area) return frame;
  const RECT& work = *area;
  const double scale = ScaleOf(monitor);
  // A visible bottom of the window cannot be dragged back by.
  const RECT caption{
      frame.left, frame.top, frame.right,
      std::min(frame.bottom,
               frame.top + std::lround(kReachableHeight * scale))};
  RECT shown;
  if (IntersectRect(&shown, &caption, &work) &&
      shown.right - shown.left >= std::lround(kReachableWidth * scale) &&
      shown.bottom - shown.top == caption.bottom - caption.top) {
    return frame;
  }
  const LONG width =
      std::min(frame.right - frame.left, work.right - work.left);
  const LONG height =
      std::min(frame.bottom - frame.top, work.bottom - work.top);
  const LONG left = std::clamp(frame.left, work.left, work.right - width);
  const LONG top = std::clamp(frame.top, work.top, work.bottom - height);
  return RECT{left, top, left + width, top + height};
}

// Logical size, at the scale of the window's monitor.
RECT Centered(double width, double height) {
  const HMONITOR monitor = MonitorFromWindow(g_window, MONITOR_DEFAULTTOPRIMARY);
  const std::optional<RECT> area = WorkAreaOf(monitor);
  const RECT work = area.value_or(RECT{0, 0, 1280, 720});
  const double scale = ScaleOf(monitor);
  const LONG w = std::min<LONG>(std::lround(width * scale),
                                work.right - work.left);
  const LONG h = std::min<LONG>(std::lround(height * scale),
                                work.bottom - work.top);
  const LONG left = work.left + (work.right - work.left - w) / 2;
  const LONG top = work.top + (work.bottom - work.top - h) / 2;
  return RECT{left, top, left + w, top + h};
}

void Move(const RECT& frame) {
  SetWindowPos(g_window, nullptr, frame.left, frame.top,
               frame.right - frame.left, frame.bottom - frame.top,
               SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOACTIVATE);
}

// A move onto a monitor of another scale ends in `WM_DPICHANGED`, which resizes
// the window. The second move restores the asked size.
void MoveTo(const RECT& frame) {
  const UINT before = GetDpiForWindow(g_window);
  Move(frame);
  if (GetDpiForWindow(g_window) != before) Move(frame);
}

void SetCloaked(HWND window, bool cloaked) {
  const BOOL value = cloaked ? TRUE : FALSE;
  DwmSetWindowAttribute(window, DWMWA_CLOAK, &value, sizeof(value));
}

void SetCloaked(bool cloaked) { SetCloaked(g_window, cloaked); }

bool Cloaked() {
  DWORD cloaked = 0;
  return SUCCEEDED(DwmGetWindowAttribute(g_window, DWMWA_CLOAKED, &cloaked,
                                         sizeof(cloaked))) &&
         cloaked != 0;
}

void FinishReveal(unsigned generation, bool drawn) {
  if (generation != g_reveal_generation || g_reveal == nullptr) return;
  KillTimer(g_window, kRevealTimer);
  SetCloaked(false);
  if (g_reveal_activates) SetForegroundWindow(g_window);
  const auto result = std::move(g_reveal);
  result->Success(EncodableValue(drawn));
}

void CALLBACK OnRevealTimeout(HWND, UINT, UINT_PTR, DWORD) {
  FinishReveal(g_reveal_generation, false);
}

// False when the wait ran out and the window was uncloaked without a frame.
void Reveal(const EncodableMap& arguments,
            std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string state = Text(arguments, "state");
  const bool activate = Flag(arguments, "activate");
  FinishReveal(g_reveal_generation, false);

  // A window another program showed is still cloaked.
  if (IsWindowVisible(g_window) && !IsIconic(g_window) && !Cloaked() &&
      state != "minimized") {
    if (activate) SetForegroundWindow(g_window);
    result->Success(EncodableValue(true));
    return;
  }

  const std::optional<RECT> remembered = Frame(arguments);
  const RECT frame =
      remembered ? OnScreen(*remembered)
                 : Centered(Number(arguments, "width"),
                            Number(arguments, "height"));

  SetCloaked(true);
  g_revealing = true;
  ShowWindow(g_window, SW_SHOWNOACTIVATE);
  MoveTo(frame);

  if (state == "minimized") {
    ShowWindow(g_window, SW_SHOWMINNOACTIVE);
    g_revealing = false;
    SetCloaked(false);
    result->Success(EncodableValue(true));
    return;
  }
  if (state == "maximized") {
    ShowWindow(g_window, SW_SHOWMAXIMIZED);
  } else if (activate) {
    ShowWindow(g_window, SW_SHOW);
  }
  g_revealing = false;

  g_reveal = std::move(result);
  g_reveal_activates = activate;
  const unsigned generation = ++g_reveal_generation;
  const bool bounded = SetTimer(g_window, kRevealTimer, kRevealTimeoutMs,
                                OnRevealTimeout) != 0;
  g_controller->engine()->SetNextFrameCallback(
      [generation]() { FinishReveal(generation, true); });
  g_controller->ForceRedraw();
  // With no timer, a frame that never comes would leave the window cloaked.
  if (!bounded) FinishReveal(generation, false);
}

HICON LoadIconAt(int metric, UINT dpi) {
  const int size = GetSystemMetricsForDpi(metric, dpi);
  return static_cast<HICON>(LoadImageW(nullptr, g_icon_path.c_str(),
                                       IMAGE_ICON, size, size,
                                       LR_LOADFROMFILE));
}

// Loaded at the monitor's size: a fixed 16 and 32 blur at any other scale.
bool ApplyIcon() {
  if (g_window == nullptr || g_icon_path.empty()) return false;
  const UINT dpi = GetDpiForWindow(g_window);
  HICON small_icon = LoadIconAt(SM_CXSMICON, dpi);
  HICON big_icon = LoadIconAt(SM_CXICON, dpi);
  if (small_icon == nullptr || big_icon == nullptr) {
    if (small_icon != nullptr) DestroyIcon(small_icon);
    if (big_icon != nullptr) DestroyIcon(big_icon);
    return false;
  }
  SendMessageW(g_window, WM_SETICON, ICON_SMALL,
               reinterpret_cast<LPARAM>(small_icon));
  SendMessageW(g_window, WM_SETICON, ICON_BIG,
               reinterpret_cast<LPARAM>(big_icon));
  if (g_icon_small != nullptr) DestroyIcon(g_icon_small);
  if (g_icon_big != nullptr) DestroyIcon(g_icon_big);
  g_icon_small = small_icon;
  g_icon_big = big_icon;
  return true;
}

void SetWindowProperty(IPropertyStore* store, const PROPERTYKEY& key,
                       const std::wstring& text) {
  PROPVARIANT value = {};
  if (!text.empty()) {
    value.vt = VT_LPWSTR;
    value.pwszVal = const_cast<wchar_t*>(text.c_str());
  }
  store->SetValue(key, value);
}

// No relaunch icon: one would stand on the button over `WM_SETICON`, and a pin
// takes the executable's without it. Empty strings remove the properties,
// which the window must not outlive.
void SetIdentity(bool present) {
  IPropertyStore* store = nullptr;
  if (FAILED(SHGetPropertyStoreForWindow(g_window, IID_PPV_ARGS(&store)))) {
    return;
  }
  std::wstring command;
  std::wstring name;
  if (present) {
    wchar_t executable[MAX_PATH];
    const DWORD length = GetModuleFileNameW(nullptr, executable, MAX_PATH);
    if (length > 0 && length < MAX_PATH) {
      command = L"\"" + std::wstring(executable, length) + L"\"";
      wchar_t title[256];
      const int title_length = GetWindowTextW(g_window, title, 256);
      name.assign(title, title_length);
    }
  }
  SetWindowProperty(store, PKEY_AppUserModel_RelaunchCommand, command);
  SetWindowProperty(store, PKEY_AppUserModel_RelaunchDisplayNameResource, name);
  SetWindowProperty(store, PKEY_AppUserModel_ID,
                    present ? kAppUserModelId : L"");
  store->Release();
}

ULONGLONG MillisecondsSinceStart() {
  FILETIME created, exited, kernel, user, now;
  if (!GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user)) {
    return 0;
  }
  GetSystemTimeAsFileTime(&now);
  const auto ticks = [](const FILETIME& time) {
    return (static_cast<ULONGLONG>(time.dwHighDateTime) << 32) |
           time.dwLowDateTime;
  };
  return (ticks(now) - ticks(created)) / 10000;
}

// The file name only: a full path may carry the user's name.
std::string ProgramOf(HWND window) {
  DWORD process = 0;
  if (window == nullptr || GetWindowThreadProcessId(window, &process) == 0) {
    return "";
  }
  const HANDLE handle =
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process);
  if (handle == nullptr) return "";
  wchar_t path[MAX_PATH];
  DWORD length = MAX_PATH;
  const bool read = QueryFullProcessImageNameW(handle, 0, path, &length) != 0;
  CloseHandle(handle);
  if (!read) return "";
  const std::wstring_view full(path, length);
  const size_t slash = full.find_last_of(L"\\/");
  return Utf8FromUtf16(slash == std::wstring_view::npos ? full
                                                        : full.substr(slash + 1));
}

std::string ClassOf(HWND window) {
  wchar_t name[256];
  const int length = window == nullptr ? 0 : GetClassNameW(window, name, 256);
  return Utf8FromUtf16(std::wstring_view(name, length > 0 ? length : 0));
}

// No titles: they name documents and sites.
EncodableValue ForeignShow() {
  const HWND front = GetForegroundWindow();
  const DWORD sent = InSendMessageEx(nullptr);
  return EncodableValue(EncodableMap{
      {EncodableValue("afterMs"),
       EncodableValue(static_cast<int64_t>(MillisecondsSinceStart()))},
      {EncodableValue("otherThread"),
       EncodableValue((sent & ISMEX_SEND) != 0)},
      {EncodableValue("program"), EncodableValue(ProgramOf(front))},
      {EncodableValue("windowClass"), EncodableValue(ClassOf(front))},
  });
}

void Emit(const char* event) {
  if (g_channel == nullptr) return;
  g_channel->InvokeMethod(
      "event", std::make_unique<EncodableValue>(EncodableValue(event)));
}

// `DwmSetWindowAttribute` takes 0x00BBGGRR, the channel carries 0xAARRGGBB.
COLORREF ColorRef(int64_t argb) {
  return RGB((argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF);
}

// The rounded corners and hairline border are the compositor's: corners drawn
// inside a frameless window leave its square ones dark behind them.
void Wear(const EncodableMap& arguments) {
  const bool panel = Text(arguments, "shape") == "panel";
  g_shape = panel ? Shape::kPanel : Shape::kWindow;
  g_minimum = panel ? SIZE{0, 0}
                    : SIZE{std::lround(Number(arguments, "minimumWidth")),
                           std::lround(Number(arguments, "minimumHeight"))};

  LONG style = GetWindowLongW(g_window, GWL_STYLE);
  style = panel ? (style & ~WS_THICKFRAME) : (style | WS_THICKFRAME);
  SetWindowLongW(g_window, GWL_STYLE, style);
  LONG extended = GetWindowLongW(g_window, GWL_EXSTYLE);
  extended = panel ? (extended | WS_EX_TOOLWINDOW)
                   : (extended & ~WS_EX_TOOLWINDOW);
  SetWindowLongW(g_window, GWL_EXSTYLE, extended);
  SetWindowPos(g_window, panel ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);

  const DWM_WINDOW_CORNER_PREFERENCE corner =
      panel ? DWMWCP_ROUND : DWMWCP_DEFAULT;
  DwmSetWindowAttribute(g_window, DWMWA_WINDOW_CORNER_PREFERENCE, &corner,
                        sizeof(corner));
  const std::optional<int64_t> border =
      channel_arguments::Integer(arguments, "border");
  const COLORREF colour =
      panel && border ? ColorRef(*border) : DWMWA_COLOR_DEFAULT;
  DwmSetWindowAttribute(g_window, DWMWA_BORDER_COLOR, &colour,
                        sizeof(colour));
}

int FrameThickness(UINT dpi) {
  return GetSystemMetricsForDpi(SM_CXFRAME, dpi) +
         GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
}

// The view covers the whole client area, so it gives this strip up to the
// window, which answers `HTTOP`.
bool InTopEdge(POINT point) {
  if (g_window == nullptr || g_shape == Shape::kPanel || IsZoomed(g_window)) {
    return false;
  }
  RECT frame = {};
  GetWindowRect(g_window, &frame);
  const int strip =
      GetSystemMetricsForDpi(SM_CYFRAME, GetDpiForWindow(g_window));
  return point.y >= frame.top && point.y < frame.top + strip &&
         point.x >= frame.left && point.x < frame.right;
}

void OnDropped(HDROP drop) {
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  EncodableList paths;
  for (UINT index = 0; index < count && index < kDroppedLimit; ++index) {
    const UINT length = DragQueryFileW(drop, index, nullptr, 0);
    std::wstring path(length, L'\0');
    if (DragQueryFileW(drop, index, path.data(), length + 1) == 0) continue;
    paths.emplace_back(Utf8FromUtf16(path));
  }
  DragFinish(drop);
  if (g_channel != nullptr && !paths.empty()) {
    g_channel->InvokeMethod(
        "dropped", std::make_unique<EncodableValue>(std::move(paths)));
  }
}

LRESULT CALLBACK ViewProc(HWND view, UINT message, WPARAM wparam,
                          LPARAM lparam, UINT_PTR, DWORD_PTR) {
  if (message == WM_NCHITTEST &&
      InTopEdge(POINT{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)})) {
    return HTTRANSPARENT;
  }
  // The view covers the client area, so a drop lands on it, not the window.
  if (message == WM_DROPFILES) {
    OnDropped(reinterpret_cast<HDROP>(wparam));
    return 0;
  }
  return DefSubclassProc(view, message, wparam, lparam);
}

void Conceal() {
  FinishReveal(g_reveal_generation, false);
  ShowWindow(g_window, SW_HIDE);
  SetCloaked(true);
}

// `rcNormalPosition` is in workspace coordinates, which start at the work area
// of the monitor the frame lies on rather than at the screen's corner.
std::optional<RECT> RestoreFrame() {
  WINDOWPLACEMENT placement = {};
  placement.length = sizeof(placement);
  if (!GetWindowPlacement(g_window, &placement)) return std::nullopt;
  RECT frame = placement.rcNormalPosition;
  if ((GetWindowLongPtrW(g_window, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) == 0) {
    MONITORINFO monitor = {};
    monitor.cbSize = sizeof(monitor);
    if (GetMonitorInfoW(MonitorFromRect(&frame, MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      OffsetRect(&frame, monitor.rcWork.left - monitor.rcMonitor.left,
                 monitor.rcWork.top - monitor.rcMonitor.top);
    }
  }
  return frame;
}

EncodableValue Placement() {
  RECT frame = {};
  GetWindowRect(g_window, &frame);
  const std::optional<RECT> restore = RestoreFrame();
  return EncodableValue(EncodableMap{
      {EncodableValue("frame"), Encode(frame)},
      {EncodableValue("restore"),
       restore ? Encode(*restore) : EncodableValue()},
      {EncodableValue("maximized"), EncodableValue(IsZoomed(g_window) != 0)},
      {EncodableValue("minimized"), EncodableValue(IsIconic(g_window) != 0)},
      {EncodableValue("visible"),
       EncodableValue(IsWindowVisible(g_window) != 0)},
  });
}

// When the process was started. The latest possible time where it cannot be
// read, so such a copy is chosen last.
ULONGLONG StartedAt(DWORD process) {
  ULONGLONG started = ~0ULL;
  const HANDLE handle =
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process);
  if (handle == nullptr) return started;
  FILETIME created, exited, kernel, user;
  if (GetProcessTimes(handle, &created, &exited, &kernel, &user)) {
    started = (static_cast<ULONGLONG>(created.dwHighDateTime) << 32) |
              created.dwLowDateTime;
  }
  CloseHandle(handle);
  return started;
}

// The other copies, oldest first: only the lock holder takes a launch, and
// the oldest is the likeliest to hold it.
std::vector<HWND> OtherCopies() {
  const DWORD own = GetCurrentProcessId();
  std::vector<std::pair<ULONGLONG, HWND>> copies;
  HWND found = nullptr;
  while ((found = FindWindowExW(nullptr, found, kRunnerWindowClass,
                                nullptr)) != nullptr) {
    DWORD process = 0;
    GetWindowThreadProcessId(found, &process);
    if (process == own) continue;
    copies.emplace_back(StartedAt(process), found);
  }
  std::sort(copies.begin(), copies.end());
  std::vector<HWND> windows;
  for (const auto& copy : copies) windows.push_back(copy.second);
  return windows;
}

// The foreground right goes along: the running copy needs it to come forward.
bool SendLaunch(HWND running, const std::string& link, UINT timeout_ms) {
  DWORD process = 0;
  GetWindowThreadProcessId(running, &process);
  AllowSetForegroundWindow(process);
  COPYDATASTRUCT data = {};
  data.dwData = kForwardedLaunch;
  data.cbData = static_cast<DWORD>(link.size());
  data.lpData = link.empty() ? nullptr : const_cast<char*>(link.data());
  DWORD_PTR answer = FALSE;
  return SendMessageTimeoutW(running, WM_COPYDATA,
                             reinterpret_cast<WPARAM>(g_window),
                             reinterpret_cast<LPARAM>(&data),
                             SMTO_ABORTIFHUNG | SMTO_BLOCK, timeout_ms,
                             &answer) != 0 &&
         answer == TRUE;
}

// Every wait is cut to what is left of the window: the second copy waits on
// its platform thread, and a few hung copies would each take the full timeout.
bool ForwardLaunch(const std::string& link) {
  if (link.size() > kForwardedLinkLimit) return false;
  const ULONGLONG deadline = GetTickCount64() + kHandOverWindowMs;
  const auto left = [deadline](ULONGLONG cap) -> DWORD {
    const ULONGLONG now = GetTickCount64();
    return now >= deadline
               ? 0
               : static_cast<DWORD>((std::min)(deadline - now, cap));
  };
  while (true) {
    for (HWND copy : OtherCopies()) {
      const DWORD timeout = left(kForwardTimeoutMs);
      if (timeout == 0) return false;
      if (SendLaunch(copy, link, timeout)) return true;
    }
    const DWORD pause = left(kHandOverRetryMs);
    if (pause == 0) return false;
    Sleep(pause);
  }
}

// The data lives only as long as the message. Taken means queued: Dart may not
// listen yet, and its channel buffer keeps one message.
LRESULT OnForwardedLaunch(const COPYDATASTRUCT* data) {
  if (!g_takes_launches || data == nullptr ||
      data->dwData != kForwardedLaunch ||
      data->cbData > kForwardedLinkLimit ||
      (data->cbData > 0 && data->lpData == nullptr) ||
      g_pending_launches.size() >= kPendingLaunchLimit) {
    return FALSE;
  }
  std::string link;
  if (data->cbData > 0) {
    link.assign(static_cast<const char*>(data->lpData), data->cbData);
  }
  g_pending_launches.push_back(std::move(link));
  if (g_channel != nullptr) {
    g_channel->InvokeMethod("launched", nullptr);
  }
  return TRUE;
}

EncodableValue Pointer() {
  POINT point = {};
  GetCursorPos(&point);
  const HMONITOR monitor = MonitorFromPoint(point, MONITOR_DEFAULTTONEAREST);
  const RECT work = WorkAreaOf(monitor).value_or(RECT{0, 0, 1280, 720});
  return EncodableValue(EncodableMap{
      {EncodableValue("point"),
       EncodableValue(EncodableList{
           EncodableValue(static_cast<int64_t>(point.x)),
           EncodableValue(static_cast<int64_t>(point.y)),
       })},
      {EncodableValue("workArea"), Encode(work)},
      {EncodableValue("scale"), EncodableValue(ScaleOf(monitor))},
  });
}

void OnMethod(const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  const EncodableMap& arguments = channel_arguments::Of(call.arguments());

  if (method == "placement") {
    result->Success(Placement());
  } else if (method == "pointer") {
    result->Success(Pointer());
  } else if (method == "reveal") {
    Reveal(arguments, std::move(result));
  } else if (method == "conceal") {
    Conceal();
    result->Success(EncodableValue(true));
  } else if (method == "icon") {
    g_icon_path = Utf16FromUtf8(Text(arguments, "path"));
    result->Success(EncodableValue(ApplyIcon()));
  } else if (method == "wear") {
    Wear(arguments);
    result->Success(EncodableValue(true));
  } else if (method == "minimize") {
    PostMessageW(g_window, WM_SYSCOMMAND, SC_MINIMIZE, 0);
    result->Success(EncodableValue(true));
  } else if (method == "maximize") {
    PostMessageW(g_window, WM_SYSCOMMAND, SC_MAXIMIZE, 0);
    result->Success(EncodableValue(true));
  } else if (method == "unmaximize") {
    PostMessageW(g_window, WM_SYSCOMMAND, SC_RESTORE, 0);
    result->Success(EncodableValue(true));
  } else if (method == "close") {
    PostMessageW(g_window, WM_CLOSE, 0, 0);
    result->Success(EncodableValue(true));
  } else if (method == "drag") {
    // Answered first: the move loop holds this thread until the button is up.
    result->Success(EncodableValue(true));
    ReleaseCapture();
    SendMessageW(g_window, WM_SYSCOMMAND, SC_MOVE | HTCAPTION, 0);
  } else if (method == "destroy") {
    result->Success(EncodableValue(true));
    PostQuitMessage(0);
  } else if (method == "forwardLaunch") {
    result->Success(EncodableValue(ForwardLaunch(Text(arguments, "link"))));
  } else if (method == "holdLock") {
    g_takes_launches = Flag(arguments, "held");
    result->Success(EncodableValue(true));
  } else if (method == "takeRendererLoss") {
    result->Success(EncodableValue(g_renderer_lost.exchange(false)));
  } else if (method == "takeLaunches") {
    EncodableList links;
    for (std::string& link : g_pending_launches) {
      links.emplace_back(std::move(link));
    }
    g_pending_launches.clear();
    result->Success(EncodableValue(std::move(links)));
  } else if (method == "alert") {
    // Answered once dismissed: the copy that asks leaves right after.
    MessageBoxW(nullptr, Utf16FromUtf8(Text(arguments, "message")).c_str(),
                Utf16FromUtf8(Text(arguments, "title")).c_str(),
                MB_OK | MB_ICONWARNING | MB_SETFOREGROUND);
    result->Success(EncodableValue(true));
  } else if (method == "watchForeignShows") {
    g_watching_shows = true;
    EncodableList shows(g_foreign_shows.begin(), g_foreign_shows.end());
    g_foreign_shows.clear();
    result->Success(EncodableValue(std::move(shows)));
  } else if (method == "move") {
    const std::optional<RECT> frame = Frame(arguments);
    if (frame) MoveTo(*frame);
    result->Success(EncodableValue(frame.has_value()));
  } else {
    result->NotImplemented();
  }
}

}  // namespace

void CloakUntilRevealed(HWND window) { SetCloaked(window, true); }

void NoteRendererLost() { g_renderer_lost.store(true); }

void Register(flutter::BinaryMessenger* messenger, HWND window,
              flutter::FlutterViewController* controller) {
  g_window = window;
  g_controller = controller;
  SetIdentity(true);
  // Lets an elevated copy receive a forwarded link, which OnForwardedLaunch validates.
  ChangeWindowMessageFilterEx(window, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "io.verqis.client/window",
      &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        OnMethod(call, std::move(result));
      });
  g_view = controller->view()->GetNativeWindow();
  SetWindowSubclass(g_view, ViewProc, kViewSubclass, 0);
  DragAcceptFiles(g_view, TRUE);
  SetWindowPos(window, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                   SWP_FRAMECHANGED);
}

std::optional<LRESULT> HandleMessage(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam) {
  if (g_window == nullptr || window != g_window) return std::nullopt;
  switch (message) {
    case kRendererLost:
      Emit("rendererLost");
      return 0;
    case WM_NCCALCSIZE: {
      if (!wparam) return std::nullopt;
      RECT& client = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0];
      if (IsZoomed(window)) {
        const HMONITOR monitor =
            MonitorFromRect(&client, MONITOR_DEFAULTTONEAREST);
        if (const std::optional<RECT> area = WorkAreaOf(monitor)) {
          client = *area;
        }
        LeaveHiddenTaskbarEdge(monitor, client);
        return 0;
      }
      if (g_shape == Shape::kPanel) return 0;
      const int frame = FrameThickness(GetDpiForWindow(window));
      client.left += frame;
      client.right -= frame;
      client.bottom -= frame;
      // A top non-client inset lets DWM restore the caption on Windows 10.
      return 0;
    }
    case WM_NCHITTEST: {
      const POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      if (!InTopEdge(point)) return std::nullopt;
      RECT frame = {};
      GetWindowRect(window, &frame);
      const int corner = FrameThickness(GetDpiForWindow(window));
      if (point.x < frame.left + corner) return HTTOPLEFT;
      if (point.x >= frame.right - corner) return HTTOPRIGHT;
      return HTTOP;
    }
    case WM_NCACTIVATE:
      if (!wparam) Emit("blurred");
      return TRUE;
    case WM_GETMINMAXINFO: {
      if (g_minimum.cx == 0 && g_minimum.cy == 0) return std::nullopt;
      auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
      const double scale = GetDpiForWindow(window) / 96.0;
      limits->ptMinTrackSize.x = std::lround(g_minimum.cx * scale);
      limits->ptMinTrackSize.y = std::lround(g_minimum.cy * scale);
      return 0;
    }
    case WM_COPYDATA:
      return OnForwardedLaunch(reinterpret_cast<const COPYDATASTRUCT*>(lparam));
    case WM_CLOSE:
      Emit("closing");
      return 0;
    case WM_ENDSESSION:
      // Only an installer about to replace the files: a sign-out ends the process itself.
      if (!wparam || (lparam & ENDSESSION_CLOSEAPP) == 0) return std::nullopt;
      Emit("installerWaits");
      return 0;
    case WM_ENTERSIZEMOVE:
      g_sizing = true;
      break;
    case WM_EXITSIZEMOVE:
      if (g_sizing) Emit("moved");
      g_sizing = false;
      break;
    case WM_SIZE:
      if (wparam == SIZE_MAXIMIZED && !g_maximized) {
        g_maximized = true;
        Emit("maximized");
      } else if (wparam == SIZE_RESTORED && g_maximized) {
        g_maximized = false;
        Emit("unmaximized");
      }
      break;
  }
  return std::nullopt;
}

void OnDpiChanged() { ApplyIcon(); }

void NoteShowWindow(WPARAM shown, LPARAM status) {
  // A nonzero status is an owner or a parent moving, not a show.
  if (!shown || status != 0 || g_revealing) return;
  EncodableValue show = ForeignShow();
  if (g_watching_shows && g_channel != nullptr) {
    g_channel->InvokeMethod("shownByOther",
                            std::make_unique<EncodableValue>(std::move(show)));
  } else if (g_foreign_shows.size() < kForeignShowLimit) {
    g_foreign_shows.push_back(std::move(show));
  }
}

void Unregister() {
  if (g_view != nullptr) {
    DragAcceptFiles(g_view, FALSE);
    RemoveWindowSubclass(g_view, ViewProc, kViewSubclass);
    g_view = nullptr;
  }
  if (g_window != nullptr) {
    KillTimer(g_window, kRevealTimer);
    SetIdentity(false);
  }
  g_reveal = nullptr;
  ++g_reveal_generation;
  g_watching_shows = false;
  g_foreign_shows.clear();
  g_channel = nullptr;
  g_controller = nullptr;
  g_window = nullptr;
}

}  // namespace window_plugin
