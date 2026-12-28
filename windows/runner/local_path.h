#ifndef RUNNER_LOCAL_PATH_H_
#define RUNNER_LOCAL_PATH_H_

#include <windows.h>

#include <cwctype>
#include <string>

// Whether the shell can read [path] without reaching another machine. Asking a
// share for an icon hands it the account's NTLM hash, and the paths come from
// imported lists. Touches the disk, so not on the platform thread.
namespace local_path {

namespace detail {

// The attributes of a link are its own, so judging a component does not follow it.
inline bool IsSymlink(const std::wstring& prefix) {
  const DWORD attributes = GetFileAttributesW(prefix.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      (attributes & FILE_ATTRIBUTE_REPARSE_POINT) == 0) {
    return false;
  }
  WIN32_FIND_DATAW found;
  const HANDLE search = FindFirstFileW(prefix.c_str(), &found);
  if (search == INVALID_HANDLE_VALUE) return true;
  FindClose(search);
  // A junction and a mount point name only a volume of this machine.
  return found.dwReserved0 == IO_REPARSE_TAG_SYMLINK;
}

}  // namespace detail

inline bool OnLocalDrive(const std::wstring& path) {
  if (path.size() < 3 || !std::iswalpha(path[0]) || path[1] != L':' ||
      (path[2] != L'\\' && path[2] != L'/') ||
      path.find_first_of(L"*?") != std::wstring::npos) {
    return false;
  }
  const std::wstring drive = {path[0], L':'};
  switch (GetDriveTypeW((drive + L"\\").c_str())) {
    case DRIVE_FIXED:
    case DRIVE_REMOVABLE:
    case DRIVE_CDROM:
    case DRIVE_RAMDISK:
      break;
    default:
      return false;
  }
  // A `subst` drive answers with the type of the drive it points into, which
  // may itself be mapped to a share.
  wchar_t target[MAX_PATH] = {};
  if (QueryDosDeviceW(drive.c_str(), target, MAX_PATH) == 0 ||
      std::wstring(target).rfind(L"\\??\\", 0) == 0) {
    return false;
  }
  for (size_t end = 3; end <= path.size(); ++end) {
    const bool boundary =
        end == path.size() || path[end] == L'\\' || path[end] == L'/';
    if (boundary && end > 3 && detail::IsSymlink(path.substr(0, end))) {
      return false;
    }
  }
  return true;
}

}  // namespace local_path

#endif  // RUNNER_LOCAL_PATH_H_
