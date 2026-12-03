#pragma once

#include "lute/reporter.h"

#include <optional>
#include <string>

namespace Luau
{
struct Frontend;
}

// Loads lute.check.definitions before freezing the frontend's global types.
int loadTypeDefinitions(
    Luau::Frontend& frontend,
    LuteReporter& reporter,
    std::optional<std::string> configPathOverride = std::nullopt,
    std::optional<std::string> searchDirectory = std::nullopt
);
