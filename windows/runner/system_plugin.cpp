#include "system_plugin.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>

#include <knownfolders.h>
#include <objbase.h>
#include <process.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <shobjidl.h>
#include <wincodec.h>

#include <algorithm>
#include <condition_variable>
#include <cwctype>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <unordered_set>
#include <vector>

#include "channel_arguments.h"
#include "com_apartment.h"
#include "local_path.h"
#include "message_window.h"
#include "user_check.h"
#include "utils.h"

namespace system_plugin {
namespace {

using flutter::EncodableValue;

constexpr char kChannel[] = "io.verqis.client/system";
constexpr wchar_t kWindowClass[] = L"VerqisSystemPluginTasks";
constexpr UINT kRunTasks = WM_APP + 1;

// `path` is the identity: the split tunnel driver matches on the image.
struct Program {
  std::wstring path;
  std::wstring name;
  bool is_system = false;
};

// S_FALSE means someone else initialized COM and the balance is still ours.
template <typename T>
class Com {
 public:
  Com() = default;
  ~Com() { reset(); }
  Com(const Com&) = delete;
  Com& operator=(const Com&) = delete;

  T** put() {
    reset();
    return &pointer_;
  }
  T* get() const { return pointer_; }
  T* operator->() const { return pointer_; }
  explicit operator bool() const { return pointer_ != nullptr; }
  void reset() {
    if (pointer_ != nullptr) {
      pointer_->Release();
      pointer_ = nullptr;
    }
  }

 private:
  T* pointer_ = nullptr;
};

// The worker's WIC factory, made on its first icon and released before its
// apartment ends.
thread_local Com<IWICImagingFactory>* worker_imaging = nullptr;

constexpr size_t kWorkers = 4;

// A `MethodResult` may be completed only on the platform thread, so answers
// come back through a message-only window made there. Workers hold a
// `shared_ptr` too: the plugin may let go while one is still walking the disk.
class Tasks : public std::enable_shared_from_this<Tasks> {
 public:
  Tasks() { window_ = message_window::Create(kWindowClass, this); }

  ~Tasks() { Close(); }

  // Without the window every call hangs: the Dart future never completes.
  bool Ready() {
    std::lock_guard<std::mutex> guard(mutex_);
    return window_ != nullptr;
  }

  // On the thread that made the window, the only one that may destroy it.
  void Close() {
    std::lock_guard<std::mutex> guard(mutex_);
    if (window_ != nullptr) {
      DestroyWindow(window_);
      window_ = nullptr;
    }
    answers_.clear();
    closed_ = true;
    queue_.clear();
    wake_.notify_all();
  }

  // False when no worker will ever take [work]. The next call tries again.
  bool Run(std::function<void()> work) {
    std::lock_guard<std::mutex> guard(mutex_);
    if (closed_) return false;
    queue_.push_back(std::move(work));
    if (idle_ > 0) {
      wake_.notify_one();
      return true;
    }
    if (workers_ >= kWorkers) return true;
    // Not std::thread: it reports a failed start by throwing, and exceptions are off.
    auto* self = new std::shared_ptr<Tasks>(shared_from_this());
    const uintptr_t thread =
        _beginthreadex(nullptr, 0, &Tasks::Start, self, 0, nullptr);
    if (thread != 0) {
      ++workers_;
      CloseHandle(reinterpret_cast<HANDLE>(thread));
      return true;
    }
    delete self;
    if (workers_ > 0) return true;
    queue_.pop_back();
    return false;
  }

  // One message per batch, reposted until the queue takes it or the window goes.
  void Reply(std::function<void()> answer) {
    HWND window = nullptr;
    {
      std::lock_guard<std::mutex> guard(mutex_);
      if (window_ == nullptr) return;
      answers_.push_back(std::move(answer));
      if (signalled_) return;
      signalled_ = true;
      window = window_;
    }
    for (int attempt = 0;; ++attempt) {
      if (PostMessageW(window, kRunTasks, 0, 0)) return;
      if (!IsWindow(window)) return;
      Sleep(attempt < kQuickPostAttempts ? kQuickPostRetryMillis
                                         : kSlowPostRetryMillis);
      std::lock_guard<std::mutex> guard(mutex_);
      if (window_ != window) return;
    }
  }

  std::optional<LRESULT> OnMessage(HWND, UINT message, WPARAM, LPARAM) {
    if (message != kRunTasks) return std::nullopt;
    Drain();
    return 0;
  }

  // Platform thread only.
  void Drain() {
    {
      std::lock_guard<std::mutex> guard(mutex_);
      signalled_ = false;
    }
    for (;;) {
      std::function<void()> answer;
      {
        std::lock_guard<std::mutex> guard(mutex_);
        if (answers_.empty()) return;
        answer = std::move(answers_.front());
        answers_.pop_front();
      }
      answer();
    }
  }

 private:
  static constexpr int kQuickPostAttempts = 20;
  static constexpr DWORD kQuickPostRetryMillis = 50;
  static constexpr DWORD kSlowPostRetryMillis = 500;

  static unsigned __stdcall Start(void* parameter) {
    const std::unique_ptr<std::shared_ptr<Tasks>> self(
        static_cast<std::shared_ptr<Tasks>*>(parameter));
    (*self)->Work();
    return 0;
  }

  // One apartment per worker: entering and leaving is most of an icon's cost.
  void Work() {
    Apartment apartment(COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    Com<IWICImagingFactory> imaging;
    worker_imaging = &imaging;
    for (;;) {
      std::function<void()> work;
      {
        std::unique_lock<std::mutex> guard(mutex_);
        ++idle_;
        wake_.wait(guard, [this] { return closed_ || !queue_.empty(); });
        --idle_;
        if (closed_) {
          --workers_;
          return;
        }
        work = std::move(queue_.front());
        queue_.pop_front();
      }
      work();
    }
  }

  std::mutex mutex_;
  std::condition_variable wake_;
  std::deque<std::function<void()>> answers_;
  std::deque<std::function<void()>> queue_;
  size_t workers_ = 0;
  size_t idle_ = 0;
  bool closed_ = false;
  bool signalled_ = false;
  HWND window_ = nullptr;
};

std::wstring Lowered(std::wstring value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](wchar_t letter) { return static_cast<wchar_t>(towlower(letter)); });
  return value;
}

// Whether [path] lies inside [folder], both lowered: `C:\WindowsTools` is not
// inside `C:\Windows`.
bool InFolder(std::wstring path, std::wstring folder) {
  std::replace(path.begin(), path.end(), L'/', L'\\');
  std::replace(folder.begin(), folder.end(), L'/', L'\\');
  while (!folder.empty() && folder.back() == L'\\') folder.pop_back();
  return !folder.empty() && path.size() > folder.size() &&
         path.compare(0, folder.size(), folder) == 0 &&
         path[folder.size()] == L'\\';
}

bool EndsWith(const std::wstring& value, const std::wstring& tail) {
  return value.size() >= tail.size() &&
         Lowered(value.substr(value.size() - tail.size())) == tail;
}

bool IsFile(const std::wstring& path) {
  const DWORD attributes = GetFileAttributesW(path.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES &&
         (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

std::wstring Stem(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  std::wstring name = slash == std::wstring::npos ? path : path.substr(slash + 1);
  const size_t dot = name.find_last_of(L'.');
  return dot == std::wstring::npos ? name : name.substr(0, dot);
}

std::wstring KnownFolder(REFKNOWNFOLDERID id) {
  wchar_t* found = nullptr;
  if (FAILED(SHGetKnownFolderPath(id, 0, nullptr, &found))) return {};
  std::wstring path = found;
  CoTaskMemFree(found);
  return path;
}

// FileDescription of the version resource: what Task Manager shows, localised.
std::wstring Description(const std::wstring& path) {
  DWORD ignored = 0;
  const DWORD size = GetFileVersionInfoSizeW(path.c_str(), &ignored);
  if (size == 0) return {};

  std::vector<BYTE> block(size);
  if (!GetFileVersionInfoW(path.c_str(), 0, size, block.data())) return {};

  struct Language {
    WORD language;
    WORD page;
  };
  Language* languages = nullptr;
  UINT languages_size = 0;
  if (!VerQueryValueW(block.data(), L"\\VarFileInfo\\Translation",
                      reinterpret_cast<void**>(&languages), &languages_size) ||
      languages_size < sizeof(Language)) {
    return {};
  }

  for (UINT index = 0; index < languages_size / sizeof(Language); ++index) {
    wchar_t query[64];
    swprintf_s(query, L"\\StringFileInfo\\%04x%04x\\FileDescription",
               languages[index].language, languages[index].page);
    wchar_t* text = nullptr;
    UINT length = 0;
    if (VerQueryValueW(block.data(), query, reinterpret_cast<void**>(&text),
                       &length) &&
        length > 1 && text != nullptr) {
      std::wstring description(text, length - 1);
      while (!description.empty() && iswspace(description.back())) {
        description.pop_back();
      }
      if (!description.empty()) return description;
    }
  }
  return {};
}

// The file `--processStart` names, bare or quoted. Empty when it is absent or
// is a path rather than a file name.
std::wstring ProcessStartName(const std::wstring& arguments) {
  static const std::wstring kFlag = L"--processStart";
  const size_t flag = arguments.find(kFlag);
  if (flag == std::wstring::npos) return {};
  size_t start = flag + kFlag.size();
  while (start < arguments.size() &&
         (arguments[start] == L' ' || arguments[start] == L'=')) {
    ++start;
  }
  std::wstring name;
  if (start < arguments.size() && arguments[start] == L'"') {
    const size_t end = arguments.find(L'"', start + 1);
    if (end == std::wstring::npos) return {};
    name = arguments.substr(start + 1, end - start - 1);
  } else {
    name = arguments.substr(start, arguments.find(L' ', start) - start);
  }
  if (name.find_first_of(L"\\/:") != std::wstring::npos ||
      !EndsWith(name, L".exe")) {
    return {};
  }
  return name;
}

std::vector<int> AppVersion(const std::wstring& directory) {
  std::vector<int> parts;
  size_t start = 4;  // past `app-`
  while (start <= directory.size()) {
    size_t end = directory.find(L'.', start);
    if (end == std::wstring::npos) end = directory.size();
    const std::wstring part = directory.substr(start, end - start);
    if (part.empty() || part.find_first_not_of(L"0123456789") !=
                            std::wstring::npos) {
      return {};
    }
    parts.push_back(_wtoi(part.c_str()));
    start = end + 1;
  }
  return parts;
}

// Squirrel shortcuts (Discord, Slack) run `Update.exe --processStart X.exe`.
// The program is X.exe in the newest `app-<version>` beside the updater.
std::wstring SquirrelProgram(const std::wstring& updater,
                             const std::wstring& arguments) {
  const std::wstring name = ProcessStartName(arguments);
  const size_t slash = updater.find_last_of(L'\\');
  if (name.empty() || slash == std::wstring::npos) return {};
  const std::wstring root = updater.substr(0, slash);

  WIN32_FIND_DATAW entry = {};
  const HANDLE search = FindFirstFileW((root + L"\\app-*").c_str(), &entry);
  if (search == INVALID_HANDLE_VALUE) return {};
  std::wstring best;
  std::vector<int> best_version;
  do {
    if ((entry.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) continue;
    const std::vector<int> version = AppVersion(entry.cFileName);
    if (version.empty() || version <= best_version) continue;
    const std::wstring candidate = root + L"\\" + entry.cFileName + L"\\" + name;
    if (!IsFile(candidate)) continue;
    best = candidate;
    best_version = version;
  } while (FindNextFileW(search, &entry) != 0);
  FindClose(search);
  return best;
}

// Without `IShellLink::Resolve`, which searches the network and may show a
// dialog.
std::wstring ShortcutTarget(const std::wstring& link) {
  Com<IShellLinkW> shortcut;
  if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(shortcut.put())))) {
    return {};
  }
  Com<IPersistFile> file;
  if (FAILED(shortcut->QueryInterface(IID_PPV_ARGS(file.put())))) return {};
  if (FAILED(file->Load(link.c_str(), STGM_READ))) return {};

  wchar_t target[MAX_PATH] = {};
  if (FAILED(shortcut->GetPath(target, MAX_PATH, nullptr, SLGP_UNCPRIORITY))) {
    return {};
  }
  const std::wstring path = target;
  // The `app-*` folders beside a remote updater are not looked into.
  if (!EndsWith(path, L"\\update.exe") || !local_path::OnLocalDrive(path)) {
    return path;
  }
  wchar_t arguments[INFOTIPSIZE] = {};
  if (FAILED(shortcut->GetArguments(arguments, INFOTIPSIZE))) return path;
  const std::wstring program = SquirrelProgram(path, arguments);
  return program.empty() ? path : program;
}

void CollectShortcuts(const std::wstring& directory,
                      std::vector<Program>& found) {
  WIN32_FIND_DATAW entry = {};
  const HANDLE search = FindFirstFileW((directory + L"\\*").c_str(), &entry);
  if (search == INVALID_HANDLE_VALUE) return;

  do {
    const std::wstring name = entry.cFileName;
    if (name == L"." || name == L"..") continue;
    const std::wstring full = directory + L"\\" + name;
    if ((entry.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
      // A junction pointing above itself would make the walk endless.
      if ((entry.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) == 0) {
        CollectShortcuts(full, found);
      }
      continue;
    }
    if (!EndsWith(name, L".lnk")) continue;

    const std::wstring target = ShortcutTarget(full);
    if (!EndsWith(target, L".exe")) continue;
    // The shortcut's name beats the version resource.
    found.push_back({target, Stem(name), false});
  } while (FindNextFileW(search, &entry) != 0);

  FindClose(search);
}

// `App Paths` carries what has no shortcut. Each default value is the
// executable, sometimes quoted.
void CollectRegistered(HKEY root, std::vector<Program>& found) {
  HKEY paths = nullptr;
  if (RegOpenKeyExW(root,
                    L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\App Paths",
                    0, KEY_READ, &paths) != ERROR_SUCCESS) {
    return;
  }

  for (DWORD index = 0;; ++index) {
    wchar_t name[MAX_PATH];
    DWORD length = MAX_PATH;
    if (RegEnumKeyExW(paths, index, name, &length, nullptr, nullptr, nullptr,
                      nullptr) != ERROR_SUCCESS) {
      break;
    }
    wchar_t value[MAX_PATH * 2] = {};
    DWORD size = sizeof(value);
    DWORD type = 0;
    if (RegGetValueW(paths, name, nullptr, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ,
                     &type, value, &size) != ERROR_SUCCESS) {
      continue;
    }
    std::wstring path = value;
    if (path.size() > 1 && path.front() == L'"' && path.back() == L'"') {
      path = path.substr(1, path.size() - 2);
    }
    if (!EndsWith(path, L".exe")) continue;
    found.push_back({path, L"", false});
  }
  RegCloseKey(paths);
}

std::vector<Program> Installed() {
  std::vector<Program> found;
  for (REFKNOWNFOLDERID folder : {FOLDERID_CommonPrograms, FOLDERID_Programs}) {
    const std::wstring root = KnownFolder(folder);
    if (!root.empty()) CollectShortcuts(root, found);
  }
  CollectRegistered(HKEY_LOCAL_MACHINE, found);
  CollectRegistered(HKEY_CURRENT_USER, found);

  const std::wstring windows = Lowered(KnownFolder(FOLDERID_Windows));

  std::vector<Program> unique;
  std::unordered_set<std::wstring> seen;
  for (Program& program : found) {
    const std::wstring key = Lowered(program.path);
    if (!seen.insert(key).second) continue;
    // A remote target is listed unchecked: touching it hands the share the account's hash.
    const bool local = local_path::OnLocalDrive(program.path);
    if (local && !IsFile(program.path)) continue;
    if (program.name.empty() && local) program.name = Description(program.path);
    if (program.name.empty()) program.name = Stem(program.path);
    program.is_system = InFolder(key, windows);
    unique.push_back(std::move(program));
  }
  return unique;
}

// `IShellItemImageFactory` is what Explorer draws with.
std::vector<uint8_t> IconPng(const std::wstring& path, int size) {
  Com<IShellItemImageFactory> factory;
  if (FAILED(SHCreateItemFromParsingName(path.c_str(), nullptr,
                                         IID_PPV_ARGS(factory.put())))) {
    return {};
  }
  HBITMAP bitmap = nullptr;
  const SIZE wanted = {size, size};
  // A cold shell answers E_PENDING to concurrent workers, and Dart caches an empty answer.
  const SIIGBF flags = SIIGBF_ICONONLY | SIIGBF_BIGGERSIZEOK;
  HRESULT image = factory->GetImage(wanted, flags, &bitmap);
  for (DWORD pause = 25; image == E_PENDING && pause <= 400; pause *= 2) {
    Sleep(pause);
    image = factory->GetImage(wanted, flags, &bitmap);
  }
  if (FAILED(image)) return {};

  Com<IWICBitmap> source;
  Com<IWICBitmapSource> straight;
  Com<IWICStream> stream;
  Com<IWICBitmapEncoder> encoder;
  Com<IWICBitmapFrameEncode> frame;
  Com<IStream> memory;
  std::vector<uint8_t> png;

  do {
    Com<IWICImagingFactory>& imaging = *worker_imaging;
    if (!imaging &&
        FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(imaging.put())))) {
      break;
    }
    // The shell returns premultiplied alpha and PNG wants straight alpha.
    if (FAILED(imaging->CreateBitmapFromHBITMAP(bitmap, nullptr,
                                                WICBitmapUsePremultipliedAlpha,
                                                source.put()))) {
      break;
    }
    if (FAILED(WICConvertBitmapSource(GUID_WICPixelFormat32bppBGRA,
                                      source.get(), straight.put()))) {
      break;
    }

    *memory.put() = SHCreateMemStream(nullptr, 0);
    if (!memory) break;
    if (FAILED(imaging->CreateStream(stream.put()))) break;
    if (FAILED(stream->InitializeFromIStream(memory.get()))) break;
    if (FAILED(imaging->CreateEncoder(GUID_ContainerFormatPng, nullptr,
                                      encoder.put()))) {
      break;
    }
    if (FAILED(encoder->Initialize(stream.get(), WICBitmapEncoderNoCache))) break;
    if (FAILED(encoder->CreateNewFrame(frame.put(), nullptr))) break;
    if (FAILED(frame->Initialize(nullptr))) break;

    UINT width = 0;
    UINT height = 0;
    if (FAILED(straight->GetSize(&width, &height))) break;
    if (FAILED(frame->SetSize(width, height))) break;
    WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
    if (FAILED(frame->SetPixelFormat(&format))) break;
    if (FAILED(frame->WriteSource(straight.get(), nullptr))) break;
    if (FAILED(frame->Commit())) break;
    if (FAILED(encoder->Commit())) break;

    STATSTG statistics = {};
    if (FAILED(memory->Stat(&statistics, STATFLAG_NONAME))) break;
    const ULONG length = static_cast<ULONG>(statistics.cbSize.QuadPart);
    LARGE_INTEGER start = {};
    if (FAILED(memory->Seek(start, STREAM_SEEK_SET, nullptr))) break;
    png.resize(length);
    ULONG read = 0;
    if (FAILED(memory->Read(png.data(), length, &read)) || read != length) {
      png.clear();
    }
  } while (false);

  DeleteObject(bitmap);
  return png;
}

std::string Escaped(const std::string& value) {
  std::string result;
  result.reserve(value.size() + 8);
  for (const char letter : value) {
    switch (letter) {
      case '"': result += "\\\""; break;
      case '\\': result += "\\\\"; break;
      case '\n': result += "\\n"; break;
      case '\r': result += "\\r"; break;
      case '\t': result += "\\t"; break;
      default:
        if (static_cast<unsigned char>(letter) < 0x20) {
          char escape[7];
          sprintf_s(escape, "\\u%04x", letter);
          result += escape;
        } else {
          result += letter;
        }
    }
  }
  return result;
}

std::string AsJson(const std::vector<Program>& programs) {
  std::string json = "[";
  for (size_t index = 0; index < programs.size(); ++index) {
    const Program& program = programs[index];
    if (index != 0) json += ',';
    json += "{\"package\":\"";
    json += Escaped(Utf8FromUtf16(program.path));
    json += "\",\"name\":\"";
    json += Escaped(Utf8FromUtf16(program.name));
    json += "\",\"icon\":true,\"launchable\":true,\"system\":";
    json += program.is_system ? "true" : "false";
    json += '}';
  }
  json += ']';
  return json;
}

// Windows 10 2004 and later. Older systems are told no: WDA_MONITOR, the only
// alternative, blacks the window out for its owner too.
constexpr DWORD kExcludeFromCapture = 0x00000011;
constexpr DWORD kCaptureAllowed = 0x00000000;
constexpr DWORD kFirstBuildWithExclusion = 19041;

unsigned __stdcall StartApart(void* work) {
  std::unique_ptr<std::function<void()>> held(
      static_cast<std::function<void()>*>(work));
  (*held)();
  return 0;
}

// Not std::thread, for the reason in Tasks::Run.
bool RunApart(std::function<void()> work) {
  auto* held = new std::function<void()>(std::move(work));
  const uintptr_t thread =
      _beginthreadex(nullptr, 0, &StartApart, held, 0, nullptr);
  if (thread == 0) {
    delete held;
    return false;
  }
  CloseHandle(reinterpret_cast<HANDLE>(thread));
  return true;
}

std::shared_ptr<Tasks> tasks;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
HWND host = nullptr;

// Platform thread only. Every call made while a walk is running waits for it
// rather than queueing a walk of its own.
std::vector<std::shared_ptr<flutter::MethodResult<EncodableValue>>> listing;

}  // namespace

void Register(flutter::BinaryMessenger* messenger, HWND window) {
  tasks = std::make_shared<Tasks>();
  host = window;
  channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannel,
      &flutter::StandardMethodCodec::GetInstance());

  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (tasks != nullptr) tasks->Drain();
        if (call.method_name() == "installedApps") {
          if (tasks == nullptr || !tasks->Ready()) {
            result->Error("no_window", "the plugin has nowhere to answer into");
            return;
          }
          listing.emplace_back(result.release());
          if (listing.size() > 1) return;
          // The global may have been let go of by the time the worker finishes.
          auto owner = tasks;
          const bool started = owner->Run([owner] {
            std::string json = AsJson(Installed());
            owner->Reply([json = std::move(json)] {
              const auto waiting = std::move(listing);
              listing.clear();
              for (const auto& answer : waiting) {
                answer->Success(EncodableValue(json));
              }
            });
          });
          if (!started) {
            const auto waiting = std::move(listing);
            listing.clear();
            for (const auto& answer : waiting) {
              answer->Error("no_worker", "no thread could be started");
            }
          }
          return;
        }
        if (call.method_name() == "appIcon") {
          const auto& arguments = channel_arguments::Of(call.arguments());
          const std::wstring path =
              Utf16FromUtf8(channel_arguments::Text(arguments, "package"));
          const int size = static_cast<int>(
              channel_arguments::Integer(arguments, "size").value_or(96));
          if (tasks == nullptr || !tasks->Ready()) {
            result->Error("no_window", "the plugin has nowhere to answer into");
            return;
          }
          std::shared_ptr<flutter::MethodResult<EncodableValue>> answer(
              result.release());
          auto owner = tasks;
          const bool started = owner->Run([answer, owner, path, size] {
            std::vector<uint8_t> png;
            if (local_path::OnLocalDrive(path)) png = IconPng(path, size);
            owner->Reply([answer, png = std::move(png)] {
              if (png.empty()) {
                answer->Success(EncodableValue());
              } else {
                answer->Success(EncodableValue(png));
              }
            });
          });
          if (!started) {
            answer->Error("no_worker", "no thread could be started");
          }
          return;
        }
        if (call.method_name() == "userCheckSupported" ||
            call.method_name() == "checkUser") {
          if (tasks == nullptr || !tasks->Ready()) {
            result->Error("no_window", "the plugin has nowhere to answer into");
            return;
          }
          const bool asks = call.method_name() == "checkUser";
          const std::wstring reason = Utf16FromUtf8(channel_arguments::Text(
              channel_arguments::Of(call.arguments()), "reason"));
          std::shared_ptr<flutter::MethodResult<EncodableValue>> answer(
              result.release());
          const HWND owner_window = host;
          // A thread of its own: a person may think longer than the icons can wait.
          const bool started =
              RunApart([answer, asks, reason, owner_window, owner = tasks] {
                const EncodableValue said =
                    asks ? EncodableValue(user_check::Ask(owner_window, reason))
                         : EncodableValue(user_check::Supported());
                owner->Reply([answer, said] { answer->Success(said); });
              });
          if (!started) {
            answer->Error("no_worker", "no thread could be started");
          }
          return;
        }
        if (call.method_name() == "secureScreenSupported") {
          result->Success(
              EncodableValue(WindowsBuild() >= kFirstBuildWithExclusion));
          return;
        }
        if (call.method_name() == "setSecureScreen") {
          const bool enabled = channel_arguments::Flag(
              channel_arguments::Of(call.arguments()), "enabled");
          if (host == nullptr) {
            result->Success(EncodableValue(false));
            return;
          }
          const BOOL set = SetWindowDisplayAffinity(
              host, enabled ? kExcludeFromCapture : kCaptureAllowed);
          result->Success(EncodableValue(set != 0));
          return;
        }
        result->NotImplemented();
      });
}

void Unregister() {
  if (channel) channel->SetMethodCallHandler(nullptr);
  channel.reset();
  if (tasks) tasks->Close();
  tasks.reset();
  listing.clear();
  host = nullptr;
}

}  // namespace system_plugin
