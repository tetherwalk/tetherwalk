// SPDX-License-Identifier: GPL-3.0-or-later

// Stands in for Abseil's header of this name: what WebRTC's echo canceller (AEC3) uses of it, on the C++17 standard library. This project's own code.
#pragma once
#include <type_traits>
namespace absl {
template <typename T, typename = void>
struct HasAbslStringify : std::false_type {};
}
