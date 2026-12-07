// SPDX-License-Identifier: GPL-3.0-or-later

// Stands in for WebRTC's header of this name: no field trial is ever on. This project's own code.
#pragma once
#include <string>
#include <string_view>
namespace webrtc {
namespace field_trial {
inline std::string FindFullName(std::string_view) {
	return {};
}
inline bool IsEnabled(std::string_view) {
	return false;
}
inline bool IsDisabled(std::string_view) {
	return false;
}
}
}
