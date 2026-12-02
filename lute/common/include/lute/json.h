#pragma once

#include "lute/result.h"

#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace Lute
{

struct JsonMember;

struct JsonValue
{
    enum class Kind
    {
        Null,
        Boolean,
        Number,
        String,
        Array,
        Object,
    };

    Kind kind = Kind::Null;
    size_t offset = 0;
    bool boolean = false;
    double number = 0.0;
    std::string string;
    std::vector<JsonValue> array;
    std::vector<JsonMember> object;

    const JsonValue* find(std::string_view key) const;
};

struct JsonMember
{
    std::string key;
    size_t offset = 0;
    JsonValue value;
};

struct JsonError
{
    size_t offset = 0;
    std::string message;
};

Result<JsonValue, JsonError> parseJson(std::string_view source);

} // namespace Lute
