#pragma once

#include <windows.h>

#include <span>

namespace verqis::setup {

struct Language {
  /// The folder Burn lays the strings in. `.` is the English beside the
  /// window, so choosing it never falls through to the system's language.
  const wchar_t* folder;
  LANGID id;
  const wchar_t* name;
  const wchar_t* flag;
};

std::span<const Language> Languages();

/// The entry whose strings were loaded as [id], or the English one.
const Language& LanguageOf(LANGID id);

}  // namespace verqis::setup
