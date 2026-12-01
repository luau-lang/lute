#pragma once

#include "Luau/DenseHash.h"

#include <optional>
#include <string>
#include <string_view>
#include <vector>

using MountsAliasMap = Luau::DenseHashMap<std::string, std::optional<std::string>>;

struct Mount
{
    std::string key;
    std::optional<std::string> source = std::nullopt;
    MountsAliasMap aliases;
};

struct MountsFileProblem
{
    size_t line = 0;
    size_t column = 0;
    std::string message;
};

struct MountsFile
{
    Luau::DenseHashMap<std::string, Mount> mounts;
    MountsAliasMap aliases;
    std::vector<MountsFileProblem> problems;
};

MountsFile parseMountsFile(std::string_view contents);
std::string toLower(std::string_view str);
