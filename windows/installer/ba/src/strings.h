#pragma once

#include "precomp.h"

namespace verqis::setup {

/// The window's strings, from the `strings.wxl` Burn lays beside the
/// executable or the one under the language id Windows prefers.
class Strings {
 public:
  Strings() = default;
  Strings(const Strings&) = delete;
  Strings& operator=(const Strings&) = delete;
  ~Strings();

  HRESULT Load(const std::wstring& directory, const std::wstring& language);

  /// The text with `[Variable]` formatted by the engine, or the id when missing.
  std::wstring Text(std::wstring_view id) const;

  LANGID Language() const { return language_; }
  bool RightToLeft() const;

 private:
  WIX_LOCALIZATION* localization_ = nullptr;
  LANGID language_ = 0;
};

std::wstring EngineString(LPCWSTR variable);
bool EngineFlag(LPCWSTR variable);
std::wstring EngineFormat(const std::wstring& text);

}  // namespace verqis::setup
