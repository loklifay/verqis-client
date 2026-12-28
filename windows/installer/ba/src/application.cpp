#include "application.h"

#include "running.h"
#include "status.h"
#include "window.h"

namespace verqis::setup {

namespace {

constexpr wchar_t kLicenseFile[] = L"License.txt";
constexpr wchar_t kLaunchTarget[] = L"LaunchTarget";
constexpr wchar_t kLaunchArguments[] = L"LaunchArguments";
constexpr wchar_t kIntoTray[] = L"--tray";
constexpr wchar_t kPreviousPackage[] = L"PreviousPackage";
constexpr DWORD kFinalPause = 250;

std::wstring ModuleDirectory() {
  LPWSTR path = nullptr;
  std::wstring directory;
  if (SUCCEEDED(PathRelativeToModule(&path, nullptr, nullptr)) && path) {
    directory = path;
  }
  ReleaseStr(path);
  return directory;
}

}  // namespace

Application::Application() : CBootstrapperApplicationBase(3, 3000) {}

Application::~Application() {
  BalConditionsUninitialize(&conditions_);
  BalInfoUninitialize(&bundle_);
}

STDMETHODIMP Application::OnCreate(IBootstrapperEngine* engine, BOOTSTRAPPER_COMMAND* command) {
  HRESULT hr = CBootstrapperApplicationBase::OnCreate(engine, command);
  if (FAILED(hr)) {
    return hr;
  }
  commandAction_ = command->action;
  display_ = command->display;
  resume_ = command->resumeType;
  directory_ = ModuleDirectory();

  hr = LoadManifest();
  if (SUCCEEDED(hr)) {
    hr = strings_.Load(directory_, language_);
  }
  if (FAILED(hr)) {
    result_ = hr;
  }
  return S_OK;
}

HRESULT Application::LoadManifest() {
  IXMLDOMDocument* manifest = nullptr;
  HRESULT hr = XmlInitialize();
  if (SUCCEEDED(hr)) {
    hr = BalManifestLoad(nullptr, &manifest);
  }
  if (SUCCEEDED(hr)) {
    hr = BalInfoParseFromXml(&bundle_, manifest);
  }
  if (SUCCEEDED(hr)) {
    for (DWORD i = 0; i < m_BalInfoCommand.cUnknownArgs; ++i) {
      const wchar_t* argument = m_BalInfoCommand.rgUnknownArgs[i];
      const bool lang = (argument[0] == L'/' || argument[0] == L'-') &&
                        ::CompareStringOrdinal(argument + 1, -1, L"lang", -1, TRUE) == CSTR_EQUAL;
      if (lang && i + 1 < m_BalInfoCommand.cUnknownArgs) {
        language_ = m_BalInfoCommand.rgUnknownArgs[++i];
        continue;
      }
      BalLog(BOOTSTRAPPER_LOG_LEVEL_STANDARD, "Ignoring unknown argument: %ls", argument);
    }
    hr = BalSetOverridableVariablesFromEngine(&bundle_.overridableVariables, &m_BalInfoCommand,
                                              m_pEngine);
  }
  if (SUCCEEDED(hr)) {
    hr = BalConditionsParseFromXml(&conditions_, manifest, nullptr);
  }
  ReleaseObject(manifest);
  if (FAILED(hr)) {
    BalLogError(hr, "Failed to read the bootstrapper application manifest.");
  }
  return hr;
}

STDMETHODIMP Application::OnStartup() {
  uiThread_ = ::CreateThread(nullptr, 0, RunThread, this, 0, nullptr);
  if (!uiThread_) {
    const HRESULT hr = HRESULT_FROM_WIN32(::GetLastError());
    BalLogError(hr, "Failed to start the window thread.");
    return hr;
  }
  return S_OK;
}

STDMETHODIMP Application::OnShutdown(BOOTSTRAPPER_SHUTDOWN_ACTION* action) {
  if (uiThread_) {
    ::WaitForSingleObject(uiThread_, INFINITE);
    ::CloseHandle(uiThread_);
    uiThread_ = nullptr;
  }
  std::lock_guard guard(lock_);
  if (restartRequired_ && shouldRestart_ && allowRestart_) {
    *action = BOOTSTRAPPER_SHUTDOWN_ACTION_RESTART;
  }
  return S_OK;
}

DWORD WINAPI Application::RunThread(void* context) {
  static_cast<Application*>(context)->Run();
  return 0;
}

void Application::Run() {
  const HRESULT com = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  HRESULT hr = S_OK;
  {
    Window window(*this);
    hr = window.Create();
    if (SUCCEEDED(hr)) {
      if (FAILED(result_)) {
        SetStage(Stage::Failed, result_);
      } else if (commandAction_ == BOOTSTRAPPER_ACTION_HELP && display_ == BOOTSTRAPPER_DISPLAY_FULL) {
        SetStage(Stage::Help, S_OK);
        window.Show();
      } else {
        ::PostMessageW(window.hwnd(), kDetectRequested, 0, 0);
      }
      window.Loop();
    } else {
      BalLogError(hr, "Failed to create the window.");
    }
  }
  BringBack();

  if (FAILED(result_)) {
    hr = result_;
  } else if (SUCCEEDED(hr) && IsCanceled()) {
    hr = HRESULT_FROM_WIN32(ERROR_INSTALL_USEREXIT);
  }
  m_pEngine->Quit(ExitCode(hr, restartResult_ == BOOTSTRAPPER_APPLY_RESTART_INITIATED,
                           restartResult_ == BOOTSTRAPPER_APPLY_RESTART_REQUIRED));
  if (SUCCEEDED(com)) {
    ::CoUninitialize();
  }
}

/// After a failed install too: the rollback left the files as they were.
void Application::BringBack() {
  if (!owesApplication_.exchange(false)) {
    return;
  }
  {
    std::lock_guard guard(lock_);
    if (restartRequired_ && allowRestart_) {
      return;
    }
  }
  const std::wstring target = EngineFormat(EngineString(kLaunchTarget));
  const HRESULT hr = ShelExecUnelevated(target.c_str(), kIntoTray, L"open", nullptr, SW_SHOWDEFAULT);
  if (FAILED(hr)) {
    BalLogError(hr, "Failed to bring %ls back.", target.c_str());
  }
}

void Application::Begin(Window* window) {
  window_ = window;
  hwnd_ = window->hwnd();
}

void Application::End() {
  hwnd_ = nullptr;
  window_ = nullptr;
}

STDMETHODIMP Application::OnDetectBegin(BOOL cached, BOOTSTRAPPER_REGISTRATION_TYPE registration,
                                        DWORD packages, BOOL* cancel) {
  const bool installed = registration == BOOTSTRAPPER_REGISTRATION_TYPE_FULL;
  if (display_ == BOOTSTRAPPER_DISPLAY_FULL) {
    if (installed && resume_ != BOOTSTRAPPER_RESUME_TYPE_REBOOT &&
        commandAction_ == BOOTSTRAPPER_ACTION_INSTALL) {
      commandAction_ = BOOTSTRAPPER_ACTION_MODIFY;
    } else if (!installed && (commandAction_ == BOOTSTRAPPER_ACTION_MODIFY ||
                              commandAction_ == BOOTSTRAPPER_ACTION_REPAIR)) {
      commandAction_ = BOOTSTRAPPER_ACTION_INSTALL;
    }
  }
  if (showsWindow()) {
    if (const HWND hwnd = hwnd_.load()) {
      ::PostMessageW(hwnd, kShowRequested, 0, 0);
    }
  }
  m_pEngine->CloseSplashScreen();
  return CBootstrapperApplicationBase::OnDetectBegin(cached, registration, packages, cancel);
}

STDMETHODIMP Application::OnDetectComplete(HRESULT status, BOOL eligibleForCleanup) {
  const bool skipToPlan = SUCCEEDED(status) &&
                          (display_ != BOOTSTRAPPER_DISPLAY_FULL ||
                           commandAction_ == BOOTSTRAPPER_ACTION_LAYOUT ||
                           resume_ == BOOTSTRAPPER_RESUME_TYPE_REBOOT);
  const bool evaluate = SUCCEEDED(status) &&
                        (!skipToPlan || (commandAction_ > BOOTSTRAPPER_ACTION_LAYOUT &&
                                         commandAction_ < BOOTSTRAPPER_ACTION_UPDATE_REPLACE));
  previousPackage_ = EngineFlag(kPreviousPackage);
  if (evaluate) {
    status = EvaluateConditions();
  }
  SetStage(Stage::Detected, status);
  if (SUCCEEDED(status) && skipToPlan) {
    if (const HWND hwnd = hwnd_.load()) {
      ::PostMessageW(hwnd, kPlanRequested, commandAction_, 0);
    }
  }
  return CBootstrapperApplicationBase::OnDetectComplete(status, eligibleForCleanup);
}

HRESULT Application::EvaluateConditions() {
  for (DWORD i = 0; i < conditions_.cConditions; ++i) {
    BOOL satisfied = FALSE;
    LPWSTR message = nullptr;
    const HRESULT hr = BalConditionEvaluate(conditions_.rgConditions + i, m_pEngine, &satisfied, &message);
    if (FAILED(hr)) {
      ReleaseStr(message);
      BalLogError(hr, "Failed to evaluate a condition.");
      return hr;
    }
    if (!satisfied) {
      {
        std::lock_guard guard(lock_);
        failure_ = message ? message : L"";
      }
      BalLog(BOOTSTRAPPER_LOG_LEVEL_ERROR, "%ls", message ? message : L"");
      ReleaseStr(message);
      return E_WIXSTDBA_CONDITION_FAILED;
    }
    ReleaseStr(message);
  }
  return S_OK;
}

STDMETHODIMP Application::OnPlanComplete(HRESULT status) {
  SetStage(Stage::Planning, status);
  if (SUCCEEDED(status)) {
    if (const HWND hwnd = hwnd_.load()) {
      ::PostMessageW(hwnd, kApplyRequested, 0, 0);
    }
  }
  return CBootstrapperApplicationBase::OnPlanComplete(status);
}

STDMETHODIMP Application::OnApplyBegin(DWORD phases, BOOL* cancel) {
  cacheProgress_ = 0;
  executeProgress_ = 0;
  {
    std::lock_guard guard(lock_);
    executing_ = false;
    cancellable_ = true;
    status_ = L"StatusPreparing";
  }
  UpdateProgress();
  return CBootstrapperApplicationBase::OnApplyBegin(phases, cancel);
}

STDMETHODIMP Application::OnCacheAcquireProgress(LPCWSTR container, LPCWSTR payload,
                                                 DWORD64 progress, DWORD64 total, DWORD overall,
                                                 BOOL* cancel) {
  cacheProgress_ = static_cast<int>(overall);
  UpdateProgress();
  return CBootstrapperApplicationBase::OnCacheAcquireProgress(container, payload, progress, total,
                                                              overall, cancel);
}

STDMETHODIMP Application::OnCacheContainerOrPayloadVerifyProgress(LPCWSTR container,
                                                                  LPCWSTR payload,
                                                                  DWORD64 progress, DWORD64 total,
                                                                  DWORD overall, BOOL* cancel) {
  cacheProgress_ = static_cast<int>(overall);
  UpdateProgress();
  return CBootstrapperApplicationBase::OnCacheContainerOrPayloadVerifyProgress(
      container, payload, progress, total, overall, cancel);
}

STDMETHODIMP Application::OnCachePayloadExtractProgress(LPCWSTR container, LPCWSTR payload,
                                                        DWORD64 progress, DWORD64 total,
                                                        DWORD overall, BOOL* cancel) {
  cacheProgress_ = static_cast<int>(overall);
  UpdateProgress();
  return CBootstrapperApplicationBase::OnCachePayloadExtractProgress(container, payload, progress,
                                                                     total, overall, cancel);
}

STDMETHODIMP Application::OnCacheVerifyProgress(LPCWSTR container, LPCWSTR payload,
                                                DWORD64 progress, DWORD64 total, DWORD overall,
                                                BOOTSTRAPPER_CACHE_VERIFY_STEP step, BOOL* cancel) {
  cacheProgress_ = static_cast<int>(overall);
  UpdateProgress();
  return CBootstrapperApplicationBase::OnCacheVerifyProgress(container, payload, progress, total,
                                                             overall, step, cancel);
}

STDMETHODIMP Application::OnCacheComplete(HRESULT status) {
  cacheProgress_ = SUCCEEDED(status) ? 100 : 0;
  UpdateProgress();
  return CBootstrapperApplicationBase::OnCacheComplete(status);
}

STDMETHODIMP Application::OnExecuteBegin(DWORD packages, BOOL* cancel) {
  // A window left over the new files would go on running the old code.
  if (plannedAction_ > BOOTSTRAPPER_ACTION_UNINSTALL && BalVariableExists(kLaunchTarget)) {
    owesApplication_ = CloseRunning(EngineFormat(EngineString(kLaunchTarget)));
  }
  return CBootstrapperApplicationBase::OnExecuteBegin(packages, cancel);
}

STDMETHODIMP Application::OnExecutePackageBegin(LPCWSTR package, BOOL execute,
                                                BOOTSTRAPPER_ACTION_STATE action,
                                                INSTALLUILEVEL uiLevel, BOOL disableExternalUi,
                                                BOOL* cancel) {
  {
    std::lock_guard guard(lock_);
    executing_ = true;
  }
  UpdateProgress();
  return CBootstrapperApplicationBase::OnExecutePackageBegin(package, execute, action, uiLevel,
                                                             disableExternalUi, cancel);
}

STDMETHODIMP Application::OnExecuteProgress(LPCWSTR package, DWORD progress, DWORD overall,
                                            BOOL* cancel) {
  executeProgress_ = static_cast<int>(overall);
  UpdateProgress();
  return CBootstrapperApplicationBase::OnExecuteProgress(package, progress, overall, cancel);
}

STDMETHODIMP Application::OnExecuteMsiMessage(LPCWSTR package, INSTALLMESSAGE type, DWORD uiHint,
                                              LPCWSTR message, DWORD dataCount, LPCWSTR* data,
                                              int recommendation, int* result) {
  if (display_ == BOOTSTRAPPER_DISPLAY_FULL &&
      (type == INSTALLMESSAGE_WARNING || type == INSTALLMESSAGE_USER)) {
    *result = Ask(message ? message : L"", uiHint, recommendation);
  } else if (type == INSTALLMESSAGE_ACTIONSTART) {
    const std::wstring_view action =
        ActionName(message ? message : L"", dataCount > 0 && data ? data[0] : nullptr);
    const std::wstring_view status =
        StatusForAction(action, plannedAction_ == BOOTSTRAPPER_ACTION_UNINSTALL);
    BalLog(BOOTSTRAPPER_LOG_LEVEL_VERBOSE, "Action %.*ls.", static_cast<int>(action.size()),
           action.data());
    if (!status.empty()) {
      {
        std::lock_guard guard(lock_);
        status_ = status;
      }
      UpdateProgress();
    }
  }
  return CBootstrapperApplicationBase::OnExecuteMsiMessage(package, type, uiHint, message, dataCount,
                                                           data, recommendation, result);
}

STDMETHODIMP Application::OnError(BOOTSTRAPPER_ERROR_TYPE type, LPCWSTR package, DWORD code,
                                  LPCWSTR error, DWORD uiHint, DWORD dataCount, LPCWSTR* data,
                                  int recommendation, int* result) {
  if (display_ != BOOTSTRAPPER_DISPLAY_FULL || type == BOOTSTRAPPER_ERROR_TYPE_HTTP_AUTH_SERVER ||
      type == BOOTSTRAPPER_ERROR_TYPE_HTTP_AUTH_PROXY) {
    return CBootstrapperApplicationBase::OnError(type, package, code, error, uiHint, dataCount,
                                                 data, recommendation, result);
  }
  BalRetryErrorOccurred(package, code);
  std::wstring text = error && *error && type == BOOTSTRAPPER_ERROR_TYPE_WINDOWS_INSTALLER ? error : L"";
  if (text.empty()) {
    LPWSTR system = nullptr;
    if (SUCCEEDED(StrAllocFromError(&system, code, nullptr)) && system) {
      text = system;
    }
    ReleaseStr(system);
    if (text.empty()) {
      wchar_t hex[16] = {};
      ::StringCchPrintfW(hex, ARRAYSIZE(hex), L"0x%x", code);
      text = hex;
    }
  }
  *result = Ask(text, uiHint, recommendation);
  return S_OK;
}

STDMETHODIMP Application::OnExecuteComplete(HRESULT status) {
  {
    std::lock_guard guard(lock_);
    cancellable_ = false;
    status_ = L"StatusFinishing";
  }
  UpdateProgress();
  return CBootstrapperApplicationBase::OnExecuteComplete(status);
}

STDMETHODIMP Application::OnApplyComplete(HRESULT status, BOOTSTRAPPER_APPLY_RESTART restart,
                                          BOOTSTRAPPER_APPLYCOMPLETE_ACTION recommendation,
                                          BOOTSTRAPPER_APPLYCOMPLETE_ACTION* action) {
  CBootstrapperApplicationBase::OnApplyComplete(status, restart, recommendation, action);
  {
    std::lock_guard guard(lock_);
    restartResult_ = restart;
    restartRequired_ = restart != BOOTSTRAPPER_APPLY_RESTART_NONE;
    shouldRestart_ = restartRequired_ && m_BalInfoCommand.restart > BAL_INFO_RESTART_NEVER;
    allowRestart_ = shouldRestart_ && (display_ != BOOTSTRAPPER_DISPLAY_FULL ||
                                       m_BalInfoCommand.restart > BAL_INFO_RESTART_PROMPT);
    cancellable_ = false;
    launchOffered_ = SUCCEEDED(status) && !shouldRestart_ &&
                     plannedAction_ > BOOTSTRAPPER_ACTION_UNINSTALL && BalVariableExists(kLaunchTarget);
  }
  if (showsWindow()) {
    ::Sleep(kFinalPause);
  }
  SetStage(Stage::Applied, status);
  *action = BOOTSTRAPPER_APPLYCOMPLETE_ACTION_NONE;
  return S_OK;
}

STDMETHODIMP Application::OnElevateComplete(HRESULT status) {
  if (elevatingForRestart_) {
    elevatingForRestart_ = false;
    if (SUCCEEDED(status)) {
      {
        std::lock_guard guard(lock_);
        allowRestart_ = true;
      }
      if (const HWND hwnd = hwnd_.load()) {
        ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
      }
    }
  }
  return CBootstrapperApplicationBase::OnElevateComplete(status);
}

void Application::SetStage(Stage stage, HRESULT status) {
  {
    std::lock_guard guard(lock_);
    if (FAILED(status)) {
      result_ = status;
    }
    if (FAILED(result_)) {
      stage = Stage::Failed;
    }
    if (stage <= stage_) {
      return;
    }
    stage_ = stage;
  }
  if (const HWND hwnd = hwnd_.load()) {
    ::PostMessageW(hwnd, kStageChanged, 0, 0);
  }
}

void Application::UpdateProgress() {
  if (progressPosted_.exchange(true)) {
    return;
  }
  if (const HWND hwnd = hwnd_.load()) {
    ::PostMessageW(hwnd, kProgressChanged, 0, 0);
  } else {
    progressPosted_ = false;
  }
}

Snapshot Application::Read() {
  progressPosted_ = false;
  std::lock_guard guard(lock_);
  Snapshot snapshot;
  snapshot.stage = stage_;
  const BOOTSTRAPPER_ACTION action =
      plannedAction_ != BOOTSTRAPPER_ACTION_UNKNOWN ? plannedAction_ : commandAction_;
  if (action == BOOTSTRAPPER_ACTION_UNINSTALL) {
    snapshot.flow = Flow::Uninstall;
  } else if (commandAction_ == BOOTSTRAPPER_ACTION_MODIFY ||
             commandAction_ == BOOTSTRAPPER_ACTION_REPAIR) {
    snapshot.flow = Flow::Installed;
  } else if (previousPackage_) {
    snapshot.flow = Flow::Upgrade;
  }
  snapshot.removing = action == BOOTSTRAPPER_ACTION_UNINSTALL;
  snapshot.progress = executing_ || cacheProgress_ >= 100
                          ? CombinedProgress(cacheProgress_, executeProgress_)
                          : CombinedProgress(cacheProgress_, 0);
  snapshot.status = status_;
  snapshot.rollingBack = IsRollingBack();
  snapshot.cancellable = cancellable_ && !snapshot.rollingBack;
  snapshot.canceled = IsCanceled();
  snapshot.result = result_;
  snapshot.failure = failure_;
  snapshot.restartRequired = restartRequired_;
  snapshot.restartOffered = shouldRestart_ && m_BalInfoCommand.restart == BAL_INFO_RESTART_PROMPT;
  snapshot.launchOffered = launchOffered_;
  return snapshot;
}

void Application::Detect() {
  SetStage(Stage::Detecting, S_OK);
  const HRESULT hr = m_pEngine->Detect();
  if (FAILED(hr)) {
    BalLogError(hr, "Failed to start detecting.");
    SetStage(Stage::Detecting, hr);
  }
}

void Application::Plan(BOOTSTRAPPER_ACTION action) {
  {
    std::lock_guard guard(lock_);
    if (stage_ != Stage::Detected) {
      return;
    }
    plannedAction_ = action;
  }
  SetStage(Stage::Planning, S_OK);
  const HRESULT hr = m_pEngine->Plan(action, BOOTSTRAPPER_SCOPE_DEFAULT);
  if (FAILED(hr)) {
    BalLogError(hr, "Failed to start planning.");
    SetStage(Stage::Planning, hr);
  }
}

void Application::Apply() {
  SetStage(Stage::Applying, S_OK);
  const HWND hwnd = hwnd_.load();
  const HRESULT hr = m_pEngine->Apply(hwnd);
  if (FAILED(hr)) {
    BalLogError(hr, "Failed to start applying.");
    SetStage(Stage::Applying, hr);
  }
}

void Application::Launch() {
  const std::wstring target = EngineFormat(EngineString(kLaunchTarget));
  const std::wstring arguments = EngineFormat(EngineString(kLaunchArguments));
  const HRESULT hr = ShelExec(target.c_str(), arguments.empty() ? nullptr : arguments.c_str(),
                              L"open", nullptr, SW_SHOWNORMAL, hwnd_.load(), nullptr);
  if (FAILED(hr)) {
    BalLogError(hr, "Failed to start %ls.", target.c_str());
    return;
  }
  owesApplication_ = false;
}

void Application::Restart() {
  LONGLONG canRestart = 0;
  LONGLONG elevated = 0;
  BalGetNumericVariable(L"WixBundleCanRestart", &canRestart);
  BalGetNumericVariable(L"WixBundleElevated", &elevated);
  if (!canRestart && !elevated) {
    elevatingForRestart_ = true;
    m_pEngine->Elevate(hwnd_.load());
    return;
  }
  {
    std::lock_guard guard(lock_);
    allowRestart_ = true;
  }
  if (const HWND hwnd = hwnd_.load()) {
    ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
  }
}

HRESULT Application::SwitchLanguage(const std::wstring& folder) {
  const HRESULT hr = strings_.Load(directory_, folder);
  if (SUCCEEDED(hr)) {
    language_ = folder;
  }
  return hr;
}

void Application::OpenLicense() const {
  const std::wstring path = directory_ + kLicenseFile;
  const HRESULT hr = ShelExecUnelevated(path.c_str(), nullptr, L"open", nullptr, SW_SHOWDEFAULT);
  if (FAILED(hr)) {
    BalLogError(hr, "Failed to open %ls.", path.c_str());
  }
}

void Application::OpenLog() const {
  if (!bundle_.sczLogVariable || !*bundle_.sczLogVariable) {
    return;
  }
  const std::wstring log = EngineString(bundle_.sczLogVariable);
  const HRESULT hr = ShelExecUnelevated(L"notepad.exe", log.c_str(), L"open", nullptr, SW_SHOWDEFAULT);
  if (FAILED(hr)) {
    BalLogError(hr, "Failed to open the log %ls.", log.c_str());
  }
}

CloseRequest Application::RequestClose() {
  std::lock_guard guard(lock_);
  if (stage_ >= Stage::Applied || stage_ == Stage::Help) {
    return CloseRequest::Close;
  }
  if (stage_ < Stage::Applying) {
    m_fCanceled = TRUE;
    return CloseRequest::Close;
  }
  if (IsCanceled() || !cancellable_) {
    return CloseRequest::Ignore;
  }
  return display_ == BOOTSTRAPPER_DISPLAY_FULL ? CloseRequest::Confirm : CloseRequest::Close;
}

void Application::HoldCancel() {
  ::EnterCriticalSection(&m_csCanceled);
}

void Application::ReleaseCancel(bool cancel) {
  if (cancel) {
    m_fCanceled = TRUE;
  }
  ::LeaveCriticalSection(&m_csCanceled);
  if (cancel) {
    {
      std::lock_guard guard(lock_);
      cancellable_ = false;
      status_ = L"StatusCanceling";
    }
    UpdateProgress();
  }
}

int Application::Ask(const std::wstring& text, UINT buttons, int fallback) {
  const HWND hwnd = hwnd_.load();
  if (!hwnd || !showsWindow()) {
    return fallback;
  }
  Prompt prompt;
  prompt.text = text;
  prompt.buttons = buttons & MB_TYPEMASK;
  prompt.answer = fallback;
  prompt.answered = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!prompt.answered) {
    return fallback;
  }
  if (::PostMessageW(hwnd, kPromptPosted, 0, reinterpret_cast<LPARAM>(&prompt))) {
    ::WaitForSingleObject(prompt.answered, INFINITE);
  }
  ::CloseHandle(prompt.answered);
  return prompt.answer;
}

HRESULT CreateApplication(IBootstrapperApplication** application) {
  auto* created = new (std::nothrow) Application();
  if (!created) {
    return E_OUTOFMEMORY;
  }
  *application = created;
  return S_OK;
}

}  // namespace verqis::setup
