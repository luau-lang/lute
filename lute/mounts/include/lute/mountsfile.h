#pragma once

#include "Luau/DenseHash.h"

#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

using MountsAliasMap = Luau::DenseHashMap<std::string, std::optional<std::string>>;

// The paths that an `allowedTargets` list lets code outside a mount reach, lowercased. The mount root
// is always reachable, so it is never stored.
struct AllowedTargets
{
    // Every listed path, and every path on the way to one.
    Luau::DenseHashSet<std::string> passable;
    // Only the listed paths, which a require from outside may end on.
    Luau::DenseHashSet<std::string> targets;
};

struct Mount
{
    std::string key;
    std::optional<std::string> source = std::nullopt;
    MountsAliasMap aliases;
    std::optional<AllowedTargets> allowedTargets = std::nullopt;
};

struct MountsFileError
{
    MountsFileError(size_t line, size_t column, std::string message)
        : line(line)
        , column(column)
        , message(std::move(message))
    {
    }

    size_t line;
    size_t column;
    std::string message;
};

struct MountsFile
{
    Luau::DenseHashMap<std::string, Mount> mounts;
    MountsAliasMap aliases;
    std::vector<MountsFileError> errors;
};

MountsFile parseMountsFile(std::string_view contents);
std::string toLower(std::string_view str);
