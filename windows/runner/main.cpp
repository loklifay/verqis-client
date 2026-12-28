#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>

#include "com_apartment.h"
#include "flutter_window.h"
#include "utils.h"

namespace {

// Read here because the engine picks its renderer once, at creation. Both
// spellings match `renderer_choice.dart`.
bool WantsLegacyRenderer(const std::vector<std::string>& arguments) {
  if (std::find(arguments.begin(), arguments.end(), "--legacy-renderer") !=
      arguments.end()) {
    return true;
  }
  DWORD value = 0;
  DWORD size = sizeof(value);
  return RegGetValueW(HKEY_CURRENT_USER, L"Software\\Verqis\\Client",
                      L"LegacyRenderer", RRF_RT_REG_DWORD, nullptr, &value,
                      &size) == ERROR_SUCCESS &&
         value != 0;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // A `vpn://` link starts the app in the browser's directory: no DLL search there.
  ::SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Declared before the window, so COM is left after the engine is gone.
  Apartment apartment(COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  if (WantsLegacyRenderer(command_line_arguments)) {
    project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
  }
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Verqis", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  BOOL got;
  while ((got = ::GetMessage(&msg, nullptr, 0, 0)) != 0) {
    // -1 is a failure to get a message, not one to dispatch.
    if (got == -1) {
      const DWORD error = ::GetLastError();
      return error != 0 ? static_cast<int>(error) : EXIT_FAILURE;
    }
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  return EXIT_SUCCESS;
}
