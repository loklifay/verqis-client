#include "application.h"

int WINAPI wWinMain(HINSTANCE, HINSTANCE, LPWSTR, int) {
  DutilInitialize(nullptr);
  IBootstrapperApplication* application = nullptr;
  HRESULT hr = verqis::setup::CreateApplication(&application);
  if (SUCCEEDED(hr)) {
    hr = BootstrapperApplicationRun(application);
  }
  ReleaseObject(application);
  DutilUninitialize();
  return SUCCEEDED(hr) ? 0 : hr;
}
