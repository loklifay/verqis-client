#pragma once

#include "precomp.h"
#include "strings.h"

namespace verqis::setup {

class Window;

enum class Stage { Initializing, Help, Detecting, Detected, Planning, Applying, Applied, Failed };

enum class Flow { Install, Upgrade, Uninstall, Installed };

struct Snapshot {
  Stage stage = Stage::Initializing;
  Flow flow = Flow::Install;
  bool removing = false;
  int progress = 0;
  std::wstring status;
  bool rollingBack = false;
  bool cancellable = false;
  bool canceled = false;
  HRESULT result = S_OK;
  std::wstring failure;
  bool restartRequired = false;
  bool restartOffered = false;
  bool launchOffered = false;
};

/// A question the engine thread waits on until the window answers it.
struct Prompt {
  std::wstring text;
  UINT buttons = MB_OK;
  int answer = IDCANCEL;
  HANDLE answered = nullptr;
};

enum class CloseRequest { Close, Confirm, Ignore };

class Application : public CBootstrapperApplicationBase {
 public:
  Application();
  ~Application() override;

  STDMETHODIMP OnCreate(IBootstrapperEngine* engine, BOOTSTRAPPER_COMMAND* command) override;
  STDMETHODIMP OnStartup() override;
  STDMETHODIMP OnShutdown(BOOTSTRAPPER_SHUTDOWN_ACTION* action) override;
  STDMETHODIMP OnDetectBegin(BOOL cached, BOOTSTRAPPER_REGISTRATION_TYPE registration,
                             DWORD packages, BOOL* cancel) override;
  STDMETHODIMP OnDetectComplete(HRESULT status, BOOL eligibleForCleanup) override;
  STDMETHODIMP OnPlanComplete(HRESULT status) override;
  STDMETHODIMP OnApplyBegin(DWORD phases, BOOL* cancel) override;
  STDMETHODIMP OnCacheAcquireProgress(LPCWSTR container, LPCWSTR payload, DWORD64 progress,
                                      DWORD64 total, DWORD overall, BOOL* cancel) override;
  STDMETHODIMP OnCacheContainerOrPayloadVerifyProgress(LPCWSTR container, LPCWSTR payload,
                                                       DWORD64 progress, DWORD64 total,
                                                       DWORD overall, BOOL* cancel) override;
  STDMETHODIMP OnCachePayloadExtractProgress(LPCWSTR container, LPCWSTR payload,
                                             DWORD64 progress, DWORD64 total, DWORD overall,
                                             BOOL* cancel) override;
  STDMETHODIMP OnCacheVerifyProgress(LPCWSTR container, LPCWSTR payload, DWORD64 progress,
                                     DWORD64 total, DWORD overall,
                                     BOOTSTRAPPER_CACHE_VERIFY_STEP step, BOOL* cancel) override;
  STDMETHODIMP OnCacheComplete(HRESULT status) override;
  STDMETHODIMP OnExecuteBegin(DWORD packages, BOOL* cancel) override;
  STDMETHODIMP OnExecutePackageBegin(LPCWSTR package, BOOL execute, BOOTSTRAPPER_ACTION_STATE action,
                                     INSTALLUILEVEL uiLevel, BOOL disableExternalUi,
                                     BOOL* cancel) override;
  STDMETHODIMP OnExecuteProgress(LPCWSTR package, DWORD progress, DWORD overall,
                                 BOOL* cancel) override;
  STDMETHODIMP OnExecuteMsiMessage(LPCWSTR package, INSTALLMESSAGE type, DWORD uiHint,
                                   LPCWSTR message, DWORD dataCount, LPCWSTR* data,
                                   int recommendation, int* result) override;
  STDMETHODIMP OnError(BOOTSTRAPPER_ERROR_TYPE type, LPCWSTR package, DWORD code, LPCWSTR error,
                       DWORD uiHint, DWORD dataCount, LPCWSTR* data, int recommendation,
                       int* result) override;
  STDMETHODIMP OnExecuteComplete(HRESULT status) override;
  STDMETHODIMP OnApplyComplete(HRESULT status, BOOTSTRAPPER_APPLY_RESTART restart,
                               BOOTSTRAPPER_APPLYCOMPLETE_ACTION recommendation,
                               BOOTSTRAPPER_APPLYCOMPLETE_ACTION* action) override;
  STDMETHODIMP OnElevateComplete(HRESULT status) override;

  Snapshot Read();
  const Strings& strings() const { return strings_; }
  BOOTSTRAPPER_DISPLAY display() const { return display_; }
  bool showsWindow() const { return display_ == BOOTSTRAPPER_DISPLAY_FULL || display_ == BOOTSTRAPPER_DISPLAY_PASSIVE; }
  const std::wstring& directory() const { return directory_; }

  void Detect();
  void Plan(BOOTSTRAPPER_ACTION action);
  void Apply();
  void Launch();
  void Restart();
  void OpenLicense() const;
  HRESULT SwitchLanguage(const std::wstring& folder);
  void OpenLog() const;

  CloseRequest RequestClose();
  void HoldCancel();
  void ReleaseCancel(bool cancel);

  void Begin(Window* window);
  void End();

 private:
  void SetStage(Stage stage, HRESULT status);
  void UpdateProgress();
  int Ask(const std::wstring& text, UINT buttons, int fallback);
  HRESULT EvaluateConditions();
  HRESULT LoadManifest();
  void Run();
  void BringBack();
  static DWORD WINAPI RunThread(void* context);

  mutable std::mutex lock_;
  Strings strings_;
  std::wstring directory_;
  std::wstring language_;
  BAL_INFO_BUNDLE bundle_{};
  BAL_CONDITIONS conditions_{};

  BOOTSTRAPPER_ACTION commandAction_ = BOOTSTRAPPER_ACTION_UNKNOWN;
  BOOTSTRAPPER_DISPLAY display_ = BOOTSTRAPPER_DISPLAY_UNKNOWN;
  BOOTSTRAPPER_RESUME_TYPE resume_ = BOOTSTRAPPER_RESUME_TYPE_NONE;
  BOOTSTRAPPER_ACTION plannedAction_ = BOOTSTRAPPER_ACTION_UNKNOWN;

  Stage stage_ = Stage::Initializing;
  HRESULT result_ = S_OK;
  std::wstring failure_;
  std::wstring status_;
  std::atomic<int> cacheProgress_{0};
  std::atomic<int> executeProgress_{0};
  std::atomic<bool> progressPosted_{false};
  bool executing_ = false;
  bool cancellable_ = false;
  bool previousPackage_ = false;

  BOOTSTRAPPER_APPLY_RESTART restartResult_ = BOOTSTRAPPER_APPLY_RESTART_NONE;
  bool restartRequired_ = false;
  bool shouldRestart_ = false;
  bool allowRestart_ = false;
  bool elevatingForRestart_ = false;
  bool launchOffered_ = false;
  /// The application was running and has not been started again yet.
  std::atomic<bool> owesApplication_{false};

  HANDLE uiThread_ = nullptr;
  std::atomic<HWND> hwnd_{nullptr};
  Window* window_ = nullptr;
};

HRESULT CreateApplication(IBootstrapperApplication** application);

}  // namespace verqis::setup
