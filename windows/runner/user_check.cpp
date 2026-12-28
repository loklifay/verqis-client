#include "user_check.h"

#include <roapi.h>
#include <userconsentverifierinterop.h>
#include <windows.foundation.h>
#include <windows.security.credentials.ui.h>
#include <winstring.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/wrappers/corewrappers.h>

namespace user_check {
namespace {

namespace ui = ABI::Windows::Security::Credentials::UI;
using ABI::Windows::Foundation::IAsyncInfo;
using ABI::Windows::Foundation::IAsyncOperation;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;

constexpr DWORD kPollMillis = 50;

// The worker is in an apartment of its own already, and a failed balance is not ours to undo.
class Apartment {
 public:
  Apartment() : joined_(SUCCEEDED(RoInitialize(RO_INIT_MULTITHREADED))) {}
  ~Apartment() {
    if (joined_) RoUninitialize();
  }

 private:
  bool joined_;
};

// Polled rather than awaited: a completion handler would need an apartment that pumps messages.
template <typename Result>
bool Wait(const ComPtr<IAsyncOperation<Result>>& operation, Result* result) {
  ComPtr<IAsyncInfo> info;
  if (FAILED(operation.As(&info))) return false;
  for (;;) {
    AsyncStatus status = AsyncStatus::Started;
    if (FAILED(info->get_Status(&status))) return false;
    if (status == AsyncStatus::Completed) break;
    if (status != AsyncStatus::Started) return false;
    Sleep(kPollMillis);
  }
  return SUCCEEDED(operation->GetResults(result));
}

HStringReference ClassName() {
  return HStringReference(
      RuntimeClass_Windows_Security_Credentials_UI_UserConsentVerifier);
}

}  // namespace

bool Supported() {
  Apartment apartment;
  ComPtr<ui::IUserConsentVerifierStatics> verifier;
  if (FAILED(RoGetActivationFactory(ClassName().Get(),
                                    IID_PPV_ARGS(&verifier)))) {
    return false;
  }
  ComPtr<IAsyncOperation<ui::UserConsentVerifierAvailability>> operation;
  if (FAILED(verifier->CheckAvailabilityAsync(&operation))) return false;
  auto availability = ui::UserConsentVerifierAvailability_DeviceNotPresent;
  return Wait(operation, &availability) &&
         availability == ui::UserConsentVerifierAvailability_Available;
}

std::string Ask(HWND owner, const std::wstring& reason) {
  Apartment apartment;
  ComPtr<IUserConsentVerifierInterop> verifier;
  if (FAILED(RoGetActivationFactory(ClassName().Get(),
                                    IID_PPV_ARGS(&verifier)))) {
    return "unavailable";
  }
  ComPtr<IAsyncOperation<ui::UserConsentVerificationResult>> operation;
  if (FAILED(verifier->RequestVerificationForWindowAsync(
          owner, HStringReference(reason.c_str()).Get(),
          IID_PPV_ARGS(&operation)))) {
    return "refused";
  }
  auto result = ui::UserConsentVerificationResult_Canceled;
  if (!Wait(operation, &result)) return "refused";
  switch (result) {
    case ui::UserConsentVerificationResult_Verified:
      return "confirmed";
    case ui::UserConsentVerificationResult_DeviceNotPresent:
    case ui::UserConsentVerificationResult_NotConfiguredForUser:
    case ui::UserConsentVerificationResult_DisabledByPolicy:
      return "unavailable";
    default:
      return "refused";
  }
}

}  // namespace user_check
