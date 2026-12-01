#include "lute/typechecker.h"

#include "Luau/Error.h"

#include "lua.h"
#include "lualib.h"

#include <cmath>
#include <limits>
#include <memory>
#include <stdexcept>

namespace
{

constexpr const char* kTypeChecker = "lute.typechecker";
using Checker = std::unique_ptr<Lute::TypeChecker>;

Lute::TypeChecker& checkSelf(lua_State* L)
{
    return **static_cast<Checker*>(luaL_checkudata(L, 1, kTypeChecker));
}

std::string checkPath(lua_State* L, int index)
{
    size_t length;
    const char* path = luaL_checklstring(L, index, &length);
    if (length == 0 || std::char_traits<char>::find(path, length, '\0'))
        luaL_argerror(L, index, "expected a nonempty path without NUL bytes");
    return std::string(path, length);
}

Luau::Position checkPosition(lua_State* L, int index)
{
    luaL_checktype(L, index, LUA_TTABLE);
    auto coordinate = [&](const char* name)
    {
        lua_getfield(L, index, name);
        double value = luaL_checknumber(L, -1);
        if (!std::isfinite(value) || value < 0 || value > std::numeric_limits<unsigned>::max() || std::floor(value) != value)
            luaL_argerror(L, index, "position coordinates must be nonnegative integers");
        lua_pop(L, 1);
        return unsigned(value);
    };
    unsigned line = coordinate("line");
    unsigned column = coordinate("column");
    return {line, column};
}

void stringField(lua_State* L, const char* key, const std::string& value)
{
    lua_pushlstring(L, value.data(), value.size());
    lua_setfield(L, -2, key);
}

void pushPosition(lua_State* L, Luau::Position position)
{
    lua_createtable(L, 0, 2);
    lua_pushnumber(L, position.line);
    lua_setfield(L, -2, "line");
    lua_pushnumber(L, position.column);
    lua_setfield(L, -2, "column");
}

void pushRange(lua_State* L, Luau::Location range)
{
    lua_createtable(L, 0, 2);
    pushPosition(L, range.begin);
    lua_setfield(L, -2, "begin");
    pushPosition(L, range.end);
    lua_setfield(L, -2, "end");
}

void pushLocation(lua_State* L, const Lute::AnalysisLocation& location)
{
    lua_createtable(L, 0, 2);
    stringField(L, "module", location.module);
    pushRange(L, location.range);
    lua_setfield(L, -2, "range");
}

void pushLocations(lua_State* L, const std::vector<Lute::AnalysisLocation>& locations)
{
    lua_createtable(L, int(locations.size()), 0);
    int index = 1;
    for (const auto& location : locations)
    {
        pushLocation(L, location);
        lua_rawseti(L, -2, index++);
    }
}

int setSource(lua_State* L)
{
    auto& checker = checkSelf(L);
    std::string path = checkPath(L, 2);
    std::optional<std::string> source;
    if (!lua_isnoneornil(L, 3))
    {
        size_t length;
        const char* value = luaL_checklstring(L, 3, &length);
        source = std::string(value, length);
    }
    checker.setSource(path, std::move(source));
    return 0;
}

int invalidate(lua_State* L)
{
    checkSelf(L).invalidate(checkPath(L, 2));
    return 0;
}

int source(lua_State* L)
{
    auto result = checkSelf(L).source(checkPath(L, 2));
    if (result)
        lua_pushlstring(L, result->data(), result->size());
    else
        lua_pushnil(L);
    return 1;
}

int check(lua_State* L)
{
    auto result = checkSelf(L).check(checkPath(L, 2));
    lua_createtable(L, int(result.size()), 0);
    int index = 1;
    for (const auto& diagnostic : result)
    {
        pushLocation(L, diagnostic);
        stringField(L, "message", diagnostic.message);
        stringField(L, "code", diagnostic.code);
        stringField(L, "severity", diagnostic.warning ? "warning" : "error");
        lua_rawseti(L, -2, index++);
    }
    return 1;
}

int hover(lua_State* L)
{
    auto& checker = checkSelf(L);
    auto path = checkPath(L, 2);
    auto result = checker.hover(path, checkPosition(L, 3));
    if (!result)
        lua_pushnil(L);
    else
    {
        lua_createtable(L, 0, 2);
        stringField(L, "type", result->type);
        pushRange(L, result->range);
        lua_setfield(L, -2, "range");
    }
    return 1;
}

int definition(lua_State* L)
{
    auto& checker = checkSelf(L);
    auto path = checkPath(L, 2);
    pushLocations(L, checker.definition(path, checkPosition(L, 3)));
    return 1;
}

int complete(lua_State* L)
{
    auto& checker = checkSelf(L);
    auto path = checkPath(L, 2);
    auto result = checker.complete(path, checkPosition(L, 3));
    lua_createtable(L, int(result.size()), 0);
    int index = 1;
    for (const auto& completion : result)
    {
        lua_createtable(L, 0, 4);
        stringField(L, "label", completion.label);
        stringField(L, "kind", completion.kind);
        stringField(L, "detail", completion.detail);
        lua_pushboolean(L, completion.deprecated);
        lua_setfield(L, -2, "deprecated");
        lua_rawseti(L, -2, index++);
    }
    return 1;
}

int references(lua_State* L)
{
    auto& checker = checkSelf(L);
    auto path = checkPath(L, 2);
    auto position = checkPosition(L, 3);
    bool includeDeclaration = lua_isnoneornil(L, 4) || luaL_checkboolean(L, 4);
    pushLocations(L, checker.references(path, position, includeDeclaration));
    return 1;
}

int localBinding(lua_State* L)
{
    auto& checker = checkSelf(L);
    auto path = checkPath(L, 2);
    auto result = checker.localBinding(path, checkPosition(L, 3));
    if (!result)
        lua_pushnil(L);
    else
    {
        lua_createtable(L, 0, 2);
        stringField(L, "name", result->name);
        pushRange(L, result->range);
        lua_setfield(L, -2, "range");
    }
    return 1;
}

int rename(lua_State* L)
{
    auto& checker = checkSelf(L);
    auto path = checkPath(L, 2);
    auto position = checkPosition(L, 3);
    size_t length;
    const char* newName = luaL_checklstring(L, 4, &length);
    pushLocations(L, checker.rename(path, position, std::string(newName, length)));
    return 1;
}

int symbols(lua_State* L)
{
    auto result = checkSelf(L).symbols(checkPath(L, 2));
    lua_createtable(L, int(result.size()), 0);
    int index = 1;
    for (const auto& symbol : result)
    {
        lua_createtable(L, 0, 4);
        stringField(L, "name", symbol.name);
        stringField(L, "kind", symbol.kind);
        pushRange(L, symbol.range);
        lua_setfield(L, -2, "range");
        pushRange(L, symbol.selection);
        lua_setfield(L, -2, "selection");
        lua_rawseti(L, -2, index++);
    }
    return 1;
}

int signatures(lua_State* L)
{
    auto& checker = checkSelf(L);
    auto path = checkPath(L, 2);
    auto result = checker.signatures(path, checkPosition(L, 3));
    lua_createtable(L, int(result.size()), 0);
    int index = 1;
    for (const auto& signature : result)
    {
        lua_createtable(L, 0, 3);
        stringField(L, "label", signature.label);
        lua_pushnumber(L, signature.activeParameter);
        lua_setfield(L, -2, "activeparameter");
        lua_createtable(L, int(signature.parameters.size()), 0);
        int parameterIndex = 1;
        for (const auto& parameter : signature.parameters)
        {
            lua_pushlstring(L, parameter.data(), parameter.size());
            lua_rawseti(L, -2, parameterIndex++);
        }
        lua_setfield(L, -2, "parameters");
        lua_rawseti(L, -2, index++);
    }
    return 1;
}

int create(lua_State* L)
{
    Lute::TypeCheckerOptions options;
    if (!lua_isnoneornil(L, 1))
    {
        luaL_checktype(L, 1, LUA_TTABLE);
        lua_getfield(L, 1, "rootpath");
        if (!lua_isnil(L, -1))
            options.rootPath = checkPath(L, -1);
        lua_pop(L, 1);
        lua_getfield(L, 1, "configpath");
        if (!lua_isnil(L, -1))
            options.configPath = checkPath(L, -1);
        lua_pop(L, 1);
    }

    auto holder = static_cast<Checker*>(lua_newuserdatadtor(
        L,
        sizeof(Checker),
        [](lua_State*, void* data)
        {
            std::destroy_at(static_cast<Checker*>(data));
        }
    ));
    new (holder) Checker;
    luaL_getmetatable(L, kTypeChecker);
    lua_setmetatable(L, -2);
    *holder = std::make_unique<Lute::TypeChecker>(options);
    return 1;
}

template<int (*Function)(lua_State*)>
int guarded(lua_State* L)
{
    try
    {
        return Function(L);
    }
    catch (const Luau::InternalCompilerError& error)
    {
        luaL_error(L, "typechecker: %s", error.message.c_str());
    }
    catch (const std::exception& error)
    {
        luaL_error(L, "typechecker: %s", error.what());
    }
}

} // namespace

int newTypeChecker(lua_State* L)
{
    return guarded<create>(L);
}

void registerTypeChecker(lua_State* L)
{
    luaL_newmetatable(L, kTypeChecker);
    stringField(L, "__type", kTypeChecker);
    stringField(L, "__metatable", kTypeChecker);
    lua_newtable(L);
    static const luaL_Reg methods[] = {
        {"setsource", guarded<setSource>},
        {"invalidate", guarded<invalidate>},
        {"source", guarded<source>},
        {"check", guarded<check>},
        {"hover", guarded<hover>},
        {"definition", guarded<definition>},
        {"complete", guarded<complete>},
        {"references", guarded<references>},
        {"localbinding", guarded<localBinding>},
        {"rename", guarded<rename>},
        {"symbols", guarded<symbols>},
        {"signatures", guarded<signatures>},
    };
    for (auto [name, function] : methods)
    {
        lua_pushcfunction(L, function, name);
        lua_setfield(L, -2, name);
    }
    lua_setreadonly(L, -1, true);
    lua_setfield(L, -2, "__index");
    lua_setreadonly(L, -1, true);
    lua_pop(L, 1);
}
