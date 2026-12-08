#pragma once

#include "lute/mounttable.h"

#include <optional>
#include <string>

std::optional<std::string> resolveMountSource(const LoadedMountsFile& entry, const Mount& mount);
std::string getMountRoot(std::string_view source);
