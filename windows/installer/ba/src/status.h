#pragma once

#include <string_view>

namespace verqis::setup {

/// The string id of what a Windows Installer action is doing, or empty when
/// the action says nothing worth a line of its own and the last one stays.
std::wstring_view StatusForAction(std::wstring_view action, bool removing);

/// The action name an ACTIONSTART message carries: its first record field when
/// there is one, otherwise the word after the timestamp of the formatted text.
std::wstring_view ActionName(std::wstring_view message, const wchar_t* firstField);

/// Burn reports caching and executing separately, the window shows one bar.
int CombinedProgress(int cachePercent, int executePercent);

/// What the window shows while Burn says nothing new: [real] creeps on
/// towards a ceiling it never reaches, so a long silent step does not read
/// as a hung window.
float CreepingProgress(int real, double silentSeconds);

/// What the bundle exits with: a restart outranks the result, and a Win32
/// failure travels as its code rather than as an HRESULT.
unsigned long ExitCode(long result, bool restartInitiated, bool restartRequired);

}  // namespace verqis::setup
