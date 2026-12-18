#pragma once

#include "Luau/DenseHash.h"

#include <optional>
#include <string>
#include <string_view>
#include <vector>

static constexpr int kDefaultMountsConfigTimeoutMs = 2000;

using MountsAliasMap = Luau::DenseHashMap<std::string, std::optional<std::string>>;

struct Mount
{
    std::string key;
    std::optional<std::string> source = std::nullopt;
    MountsAliasMap aliases;
};

struct MountsFile
{
    Luau::DenseHashMap<std::string, Mount> mounts;
    MountsAliasMap aliases;
    std::vector<std::string> errors;
};

MountsFile parseMountsFile(std::string_view contents, int timeoutMs = kDefaultMountsConfigTimeoutMs);
std::string toLower(std::string_view str);
