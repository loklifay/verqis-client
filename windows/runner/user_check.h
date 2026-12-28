#ifndef RUNNER_USER_CHECK_H_
#define RUNNER_USER_CHECK_H_

#include <windows.h>

#include <string>

// Windows Hello: a face, a finger or the PIN of the account.
namespace user_check {

// Both block until the system answers, so only a worker thread calls them.
bool Supported();

// "confirmed", "refused" or "unavailable".
std::string Ask(HWND owner, const std::wstring& reason);

}  // namespace user_check

#endif  // RUNNER_USER_CHECK_H_
