#ifndef RUNNER_COM_APARTMENT_H_
#define RUNNER_COM_APARTMENT_H_

#include <windows.h>

#include <objbase.h>

// Holds this thread in COM for the object's life. Only an entry that succeeded,
// S_FALSE included, is left again. One refused for another apartment kind is not.
class Apartment {
 public:
  explicit Apartment(DWORD flags) {
    const HRESULT result = CoInitializeEx(nullptr, flags);
    entered_ = result == S_OK || result == S_FALSE;
  }
  ~Apartment() {
    if (entered_) CoUninitialize();
  }
  Apartment(const Apartment&) = delete;
  Apartment& operator=(const Apartment&) = delete;

 private:
  bool entered_ = false;
};

#endif  // RUNNER_COM_APARTMENT_H_
