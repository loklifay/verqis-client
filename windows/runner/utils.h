#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <string>
#include <string_view>
#include <vector>

void CreateAndAttachConsole();

// With U+FFFD for invalid UTF-16: a file name can carry an unpaired surrogate.
std::string Utf8FromUtf16(std::wstring_view utf16_string);

std::wstring Utf16FromUtf8(const std::string& utf8_string);

// `RtlGetVersion`, not `GetVersionEx`, which answers what the caller's manifest
// allows. 0 when unknown.
unsigned long WindowsBuild();

// UTF-8. Empty on failure.
std::vector<std::string> GetCommandLineArguments();

#endif  // RUNNER_UTILS_H_
