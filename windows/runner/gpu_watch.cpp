#include "gpu_watch.h"

#include <d3d11_4.h>
#include <windows.h>
#include <wrl/client.h>

#include <memory>
#include <utility>

namespace gpu_watch {
namespace {

using Microsoft::WRL::ComPtr;

// A restarted or updated driver comes back under a new LUID. A reset in place
// keeps it and is over within these.
constexpr ULONGLONG kResetMs = 3000;
constexpr ULONGLONG kReturnTimeoutMs = 30000;
constexpr DWORD kReturnPollMs = 250;

// Long enough for a poll and a post. A callback stuck in the driver longer
// keeps the state it shares, and exit goes on without it.
constexpr DWORD kStopTimeoutMs = 2000;

struct Watch {
  ComPtr<ID3D11Device4> device;
  DWORD cookie = 0;
  bool registered = false;
  HANDLE removed = nullptr;
  HANDLE stopping = nullptr;
  DXGI_ADAPTER_DESC adapter = {};
  std::function<bool()> on_removed;

  ~Watch() {
    if (registered) device->UnregisterDeviceRemoved(cookie);
    if (removed != nullptr) CloseHandle(removed);
    if (stopping != nullptr) CloseHandle(stopping);
  }

  bool Stopping() const {
    return WaitForSingleObject(stopping, 0) == WAIT_OBJECT_0;
  }
};

std::shared_ptr<Watch> g_watch;
// The callback's share of |g_watch|, freed only once the callback is known to
// be over.
std::shared_ptr<Watch>* g_callback_watch = nullptr;
HANDLE g_wait = nullptr;

bool AdapterBack(const DXGI_ADAPTER_DESC& lost, ULONGLONG waited) {
  ComPtr<IDXGIFactory1> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return false;
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT index = 0; SUCCEEDED(factory->EnumAdapters1(index, &adapter));
       ++index) {
    DXGI_ADAPTER_DESC1 found = {};
    if (FAILED(adapter->GetDesc1(&found)) || found.VendorId != lost.VendorId ||
        found.DeviceId != lost.DeviceId) {
      continue;
    }
    const bool renewed =
        found.AdapterLuid.LowPart != lost.AdapterLuid.LowPart ||
        found.AdapterLuid.HighPart != lost.AdapterLuid.HighPart;
    if ((renewed || waited >= kResetMs) &&
        SUCCEEDED(D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN,
                                    nullptr, 0, nullptr, 0, D3D11_SDK_VERSION,
                                    nullptr, nullptr, nullptr))) {
      return true;
    }
  }
  return false;
}

// A process started while the device is away draws on another adapter for
// good, or on none, so the restart waits for it to come back.
void CALLBACK OnRemoved(void* context, BOOLEAN) {
  Watch& watch = **static_cast<std::shared_ptr<Watch>*>(context);
  if (watch.Stopping()) return;
  const ULONGLONG removed = GetTickCount64();
  for (ULONGLONG waited = 0;
       waited < kReturnTimeoutMs && !AdapterBack(watch.adapter, waited);
       waited = GetTickCount64() - removed) {
    if (WaitForSingleObject(watch.stopping, kReturnPollMs) == WAIT_OBJECT_0) {
      return;
    }
  }
  // A driver call may have outlasted Stop, and the window with it.
  while (!watch.Stopping() && !watch.on_removed()) {
    if (WaitForSingleObject(watch.stopping, kReturnPollMs) == WAIT_OBJECT_0) {
      return;
    }
  }
}

}  // namespace

bool Start(IDXGIAdapter* adapter, std::function<bool()> on_removed) {
  Stop();
  auto watch = std::make_shared<Watch>();
  if (FAILED(adapter->GetDesc(&watch->adapter))) return false;
  ComPtr<ID3D11Device> device;
  // An explicit adapter requires the unknown driver type.
  if (FAILED(D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr, 0,
                               nullptr, 0, D3D11_SDK_VERSION, &device, nullptr,
                               nullptr)) ||
      FAILED(device.As(&watch->device))) {
    return false;
  }
  watch->removed = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  watch->stopping = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (watch->removed == nullptr || watch->stopping == nullptr ||
      FAILED(watch->device->RegisterDeviceRemovedEvent(watch->removed,
                                                       &watch->cookie))) {
    return false;
  }
  watch->registered = true;
  watch->on_removed = std::move(on_removed);
  auto callback_watch = std::make_unique<std::shared_ptr<Watch>>(watch);
  if (!RegisterWaitForSingleObject(
          &g_wait, watch->removed, OnRemoved, callback_watch.get(), INFINITE,
          WT_EXECUTEONLYONCE | WT_EXECUTELONGFUNCTION)) {
    g_wait = nullptr;
    return false;
  }
  g_callback_watch = callback_watch.release();
  g_watch = std::move(watch);
  return true;
}

void Stop() {
  if (!g_watch) return;
  SetEvent(g_watch->stopping);
  // A driver call that never returns would hang exit on an unbounded wait.
  HANDLE done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  const bool over =
      done != nullptr && (UnregisterWaitEx(g_wait, done) ||
                          GetLastError() == ERROR_IO_PENDING) &&
      WaitForSingleObject(done, kStopTimeoutMs) == WAIT_OBJECT_0;
  if (over) {
    delete g_callback_watch;
    CloseHandle(done);
  } else if (done == nullptr) {
    UnregisterWaitEx(g_wait, nullptr);
  }
  g_callback_watch = nullptr;
  g_wait = nullptr;
  g_watch.reset();
}

}  // namespace gpu_watch
