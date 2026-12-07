// SPDX-License-Identifier: GPL-3.0-or-later

// Stands in for Abseil's header of this name: what WebRTC's echo canceller (AEC3) uses of it, on the C++17 standard library. This project's own code.
#pragma once
#include <string>
namespace absl {
// only reached by the text of failed checks, which this build leaves out (RTC_DISABLE_CHECK_MSG)
template <typename... T>
std::string StrCat(const T &...) {
	return {};
}
}
