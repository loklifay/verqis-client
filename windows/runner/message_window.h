#ifndef RUNNER_MESSAGE_WINDOW_H_
#define RUNNER_MESSAGE_WINDOW_H_

#include <windows.h>

#include <optional>

// Messages go to the owner's `OnMessage`, unanswered ones go to
// `DefWindowProcW`. The owner outlives the window and destroys it.
namespace message_window {

template <typename Owner>
LRESULT CALLBACK Proc(HWND window, UINT message, WPARAM wparam,
                      LPARAM lparam) {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  } else if (auto* owner = reinterpret_cast<Owner*>(
                 GetWindowLongPtrW(window, GWLP_USERDATA))) {
    if (const std::optional<LRESULT> handled =
            owner->OnMessage(window, message, wparam, lparam)) {
      return *handled;
    }
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

// `nullptr` as [parent] makes a top-level window, which is what hears
// broadcasts such as `TaskbarCreated`.
template <typename Owner>
HWND Create(const wchar_t* class_name, Owner* owner, HWND parent = HWND_MESSAGE,
            DWORD style = 0, DWORD extended_style = 0) {
  WNDCLASSW description = {};
  description.lpfnWndProc = Proc<Owner>;
  description.hInstance = GetModuleHandleW(nullptr);
  description.lpszClassName = class_name;
  RegisterClassW(&description);
  return CreateWindowExW(extended_style, class_name, L"", style, 0, 0, 0, 0,
                         parent, nullptr, description.hInstance, owner);
}

}  // namespace message_window

#endif  // RUNNER_MESSAGE_WINDOW_H_
