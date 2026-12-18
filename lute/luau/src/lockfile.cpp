#include "lute/lockfile.h"

#include "Luau/Parser.h"
#include "Luau/StringUtils.h"

#include "lua.h"
#include "lualib.h"

#include <algorithm>

namespace Lute
{

static constexpr unsigned kMaxLockfileTableDepth = 64;

static std::string errorAt(Luau::Position position, const std::string& message)
{
    return Luau::format("line %u:%u: %s", position.line + 1, position.column + 1, message.c_str());
}

static std::optional<std::string> readTable(const Luau::AstExprTable& literal, Luau::ConfigTable& table, unsigned depth)
{
    if (depth > kMaxLockfileTableDepth)
        return errorAt(literal.location.begin, "lockfile tables are nested too deeply");

    double listIndex = 0;
    for (const auto& item : literal.items)
    {
        Luau::ConfigTableKey key;
        if (!item.key)
            key = ++listIndex;
        else if (auto* str = item.key->as<Luau::AstExprConstantString>())
            key = std::string(str->value.data, str->value.size);
        else if (auto* number = item.key->as<Luau::AstExprConstantNumber>())
            key = number->value;
        else
            return errorAt(item.key->location.begin, "expected a literal string or number as a lockfile key");

        if (auto* nested = item.value->as<Luau::AstExprTable>())
        {
            Luau::ConfigTable child;
            if (auto error = readTable(*nested, child, depth + 1))
                return error;
            table[key] = std::move(child);
        }
        else if (auto* str = item.value->as<Luau::AstExprConstantString>())
            table[key] = std::string(str->value.data, str->value.size);
        else if (auto* number = item.value->as<Luau::AstExprConstantNumber>())
            table[key] = number->value;
        else if (auto* boolean = item.value->as<Luau::AstExprConstantBool>())
            table[key] = boolean->value;
        else if (item.value->is<Luau::AstExprConstantNil>())
            table.erase(key);
        else
            return errorAt(item.value->location.begin, "expected a literal lockfile value");
    }
    return std::nullopt;
}

std::optional<std::string> parseLockfile(std::string_view source, Luau::ConfigTable& table)
{
    if (size_t nul = source.find('\0'); nul != std::string_view::npos)
    {
        std::string_view prefix = source.substr(0, nul);
        unsigned line = unsigned(std::count(prefix.begin(), prefix.end(), '\n'));
        unsigned column = unsigned(nul - (prefix.rfind('\n') + 1));
        return errorAt({line, column}, "unexpected NUL byte");
    }

    Luau::Allocator allocator;
    Luau::AstNameTable names(allocator);
    Luau::ParseResult parsed = Luau::Parser::parse(source.data(), source.size(), names, allocator);
    if (!parsed.errors.empty())
    {
        const auto& error = parsed.errors.front();
        return errorAt(error.getLocation().begin, error.getMessage());
    }

    const auto& body = parsed.root->body;
    auto* ret = body.size == 1 ? body.data[0]->as<Luau::AstStatReturn>() : nullptr;
    auto* literal = ret && ret->list.size == 1 ? ret->list.data[0]->as<Luau::AstExprTable>() : nullptr;
    if (!literal)
        return errorAt(body.size ? body.data[0]->location.begin : parsed.root->location.begin, "expected a single return of a table literal");

    return readTable(*literal, table, 1);
}

static void pushTable(lua_State* state, const Luau::ConfigTable& table)
{
    luaL_checkstack(state, 3, "lockfile table");
    lua_createtable(state, 0, int(table.size()));
    for (const auto& [key, value] : table)
    {
        if (const auto* str = key.get_if<std::string>())
            lua_pushlstring(state, str->data(), str->size());
        else
            lua_pushnumber(state, *key.get_if<double>());

        if (const auto* str = value.get_if<std::string>())
            lua_pushlstring(state, str->data(), str->size());
        else if (const auto* number = value.get_if<double>())
            lua_pushnumber(state, *number);
        else if (const auto* boolean = value.get_if<bool>())
            lua_pushboolean(state, *boolean);
        else
            pushTable(state, *value.get_if<Luau::ConfigTable>());
        lua_rawset(state, -3);
    }
}

int parseLockfile_luau(lua_State* state)
{
    size_t size;
    const char* source = luaL_checklstring(state, 1, &size);
    Luau::ConfigTable table;
    if (auto error = parseLockfile({source, size}, table))
        luaL_error(state, "%s", error->c_str());
    pushTable(state, table);
    return 1;
}

} // namespace Lute
