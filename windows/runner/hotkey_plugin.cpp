#include "hotkey_plugin.h"

#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>

#include <memory>
#include <optional>
#include <string>

#include "channel_arguments.h"
#include "message_window.h"

namespace hotkey_plugin {
namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr wchar_t kWindowClass[] = L"VerqisHotkeyPlugin";

constexpr int kHotkeyId = 1;

// Lives on the platform thread: `RegisterHotKey` binds to the calling thread,
// and an event sink may only be used from the engine thread.
class Hotkeys {
 public:
  Hotkeys() { window_ = message_window::Create(kWindowClass, this); }

  ~Hotkeys() {
    Clear();
    if (window_ != nullptr) {
      DestroyWindow(window_);
      window_ = nullptr;
    }
  }

  // The old one goes even when the new one fails.
  bool Set(UINT modifiers, UINT virtual_key) {
    Clear();
    if (window_ == nullptr) return false;
    // MOD_NOREPEAT: a held combination must not toggle at the key repeat rate.
    if (RegisterHotKey(window_, kHotkeyId, modifiers | MOD_NOREPEAT,
                       virtual_key) == 0) {
      return false;
    }
    registered_ = true;
    return true;
  }

  void Clear() {
    if (!registered_ || window_ == nullptr) return;
    UnregisterHotKey(window_, kHotkeyId);
    registered_ = false;
  }

  void SetSink(std::unique_ptr<flutter::EventSink<EncodableValue>> sink) {
    sink_ = std::move(sink);
  }

  bool Ready() const { return window_ != nullptr; }

  std::optional<LRESULT> OnMessage(HWND, UINT message, WPARAM wparam, LPARAM) {
    if (message != WM_HOTKEY || static_cast<int>(wparam) != kHotkeyId) {
      return std::nullopt;
    }
    if (sink_ != nullptr) sink_->Success(EncodableValue(true));
    return 0;
  }

 private:
  std::unique_ptr<flutter::EventSink<EncodableValue>> sink_;
  HWND window_ = nullptr;
  bool registered_ = false;
};

std::unique_ptr<Hotkeys> g_hotkeys;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_methods;
std::unique_ptr<flutter::EventChannel<EncodableValue>> g_events;

using channel_arguments::Flag;

UINT ModifiersOf(const EncodableMap& arguments) {
  UINT modifiers = 0;
  if (Flag(arguments, "control")) modifiers |= MOD_CONTROL;
  if (Flag(arguments, "alt")) modifiers |= MOD_ALT;
  if (Flag(arguments, "shift")) modifiers |= MOD_SHIFT;
  if (Flag(arguments, "meta")) modifiers |= MOD_WIN;
  return modifiers;
}

void OnMethod(const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  if (g_hotkeys == nullptr || !g_hotkeys->Ready()) {
    result->Success(EncodableValue(false));
    return;
  }

  if (call.method_name() == "unregisterHotkey") {
    g_hotkeys->Clear();
    result->Success(EncodableValue(true));
    return;
  }

  if (call.method_name() == "registerHotkey") {
    const EncodableMap& arguments = channel_arguments::Of(call.arguments());
    const std::optional<int64_t> virtual_key =
        channel_arguments::Integer(arguments, "virtualKey");
    if (!virtual_key) {
      result->Success(EncodableValue(false));
      return;
    }
    result->Success(EncodableValue(g_hotkeys->Set(
        ModifiersOf(arguments), static_cast<UINT>(*virtual_key))));
    return;
  }

  result->NotImplemented();
}

}  // namespace

void Register(flutter::BinaryMessenger* messenger) {
  g_hotkeys = std::make_unique<Hotkeys>();

  g_methods = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "io.verqis.client/hotkey",
      &flutter::StandardMethodCodec::GetInstance());
  g_methods->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        OnMethod(call, std::move(result));
      });

  g_events = std::make_unique<flutter::EventChannel<EncodableValue>>(
      messenger, "io.verqis.client/hotkey/pressed",
      &flutter::StandardMethodCodec::GetInstance());
  g_events->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<EncodableValue>>(
          [](const EncodableValue*,
             std::unique_ptr<flutter::EventSink<EncodableValue>>&& sink)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            if (g_hotkeys != nullptr) g_hotkeys->SetSink(std::move(sink));
            return nullptr;
          },
          [](const EncodableValue*)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            if (g_hotkeys != nullptr) g_hotkeys->SetSink(nullptr);
            return nullptr;
          }));
}

void Unregister() {
  g_events = nullptr;
  g_methods = nullptr;
  g_hotkeys = nullptr;
}

}  // namespace hotkey_plugin
