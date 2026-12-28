#ifndef RUNNER_GPU_WATCH_H_
#define RUNNER_GPU_WATCH_H_

#include <dxgi.h>

#include <functional>

// The engine never recreates its rendering context, so a driver update or a
// TDR leaves the window blank for good. A device of our own on the engine's
// adapter is removed together with the engine's, and says so.
namespace gpu_watch {

// |on_removed| runs on a thread pool thread once the adapter is back, and again
// every poll while it answers false, until it answers true or Stop is called.
bool Start(IDXGIAdapter* adapter, std::function<bool()> on_removed);

// Waits up to 2 s for a running callback. One still running after that keeps
// its state and no longer calls |on_removed|.
void Stop();

}  // namespace gpu_watch

#endif  // RUNNER_GPU_WATCH_H_
