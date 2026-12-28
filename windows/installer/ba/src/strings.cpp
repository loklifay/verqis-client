#include "strings.h"

namespace verqis::setup {

namespace {

constexpr wchar_t kFileName[] = L"strings.wxl";

std::wstring Take(LPWSTR value) {
  std::wstring result = value ? value : L"";
  ReleaseStr(value);
  return result;
}

}  // namespace

Strings::~Strings() {
  LocFree(localization_);
}

HRESULT Strings::Load(const std::wstring& directory, const std::wstring& language) {
  LPWSTR path = nullptr;
  WIX_LOCALIZATION* loaded = nullptr;
  HRESULT hr = LocProbeForFile(directory.c_str(), kFileName, language.empty() ? nullptr : language.c_str(), &path);
  if (SUCCEEDED(hr)) {
    hr = LocLoadFromFile(path, &loaded);
  }
  ReleaseStr(path);
  if (FAILED(hr)) {
    BalLogError(hr, "Failed to load %ls from %ls.", kFileName, directory.c_str());
    return hr;
  }
  LocFree(localization_);
  localization_ = loaded;
  if (localization_->dwLangId != WIX_LOCALIZATION_LANGUAGE_NOT_SET) {
    language_ = static_cast<LANGID>(localization_->dwLangId);
    ::SetThreadUILanguage(language_);
  }
  return S_OK;
}

std::wstring Strings::Text(std::wstring_view id) const {
  const std::wstring key = L"#(loc." + std::wstring(id) + L")";
  LOC_STRING* string = nullptr;
  if (!localization_ || FAILED(LocGetString(localization_, key.c_str(), &string)) || !string) {
    BalLog(BOOTSTRAPPER_LOG_LEVEL_STANDARD, "Missing string %ls.", key.c_str());
    return std::wstring(id);
  }
  return EngineFormat(string->wzText);
}

bool Strings::RightToLeft() const {
  switch (PRIMARYLANGID(language_)) {
    case LANG_ARABIC:
    case LANG_FARSI:
    case LANG_URDU:
    case LANG_HEBREW:
      return true;
    default:
      return false;
  }
}

std::wstring EngineString(LPCWSTR variable) {
  LPWSTR value = nullptr;
  if (!BalVariableExists(variable) || FAILED(BalGetStringVariable(variable, &value))) {
    ReleaseStr(value);
    return {};
  }
  return Take(value);
}

bool EngineFlag(LPCWSTR variable) {
  std::wstring value = EngineString(variable);
  value.erase(0, value.find_first_not_of(L" \t"));
  value.erase(value.find_last_not_of(L" \t") + 1);
  if (value.empty()) {
    return false;
  }
  wchar_t* end = nullptr;
  const long number = std::wcstol(value.c_str(), &end, 10);
  return end && *end == L'\0' ? number != 0 : true;
}

std::wstring EngineFormat(const std::wstring& text) {
  if (text.find(L'[') == std::wstring::npos) {
    return text;
  }
  LPWSTR formatted = nullptr;
  if (FAILED(BalFormatString(text.c_str(), &formatted))) {
    ReleaseStr(formatted);
    return text;
  }
  return Take(formatted);
}

}  // namespace verqis::setup
