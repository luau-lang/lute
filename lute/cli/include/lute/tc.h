#pragma once

#include "lute/reporter.h"

#include <optional>
#include <string>
#include <vector>

// Normalizes the given paths, and replaces each directory with the Luau files inside it.
std::vector<std::string> processSourceFiles(const std::vector<std::string>& sourceFilesInput);

int typecheck(
    const std::vector<std::string>& sourceFiles,
    LuteReporter& reporter,
    std::optional<std::string> configPath = std::nullopt,
    std::optional<unsigned int> threadCount = std::nullopt
);
