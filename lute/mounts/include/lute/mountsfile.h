#pragma once

#include "Luau/DenseHash.h"

#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

using MountsAliasMap = Luau::DenseHashMap<std::string, std::optional<std::string>>;

struct Mount
{
    std::string key;
    std::optional<std::string> source = std::nullopt;
    MountsAliasMap aliases;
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
