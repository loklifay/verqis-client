#pragma once

#include "precomp.h"

namespace verqis::setup {

/// Ends every copy of [executable] in this session, asking it to leave first.
/// Answers whether one was running and is gone.
bool CloseRunning(const std::wstring& executable);

}  // namespace verqis::setup
