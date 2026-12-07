// SPDX-License-Identifier: GPL-3.0-or-later

// Stands in for Abseil's header of this name: what WebRTC's echo canceller (AEC3) uses of it, on the C++17 standard library. This project's own code.
#pragma once
#define ABSL_NULLABILITY_COMPATIBLE
namespace absl {
template <typename T>
using Nullable = T;
template <typename T>
using Nonnull = T;
}
