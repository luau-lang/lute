#pragma once

#include <optional>
#include <string>
#include <unordered_map>

struct lua_State;

struct ResolvedModule
{
    std::string path;
    std::string source;
};

using SourceOverrides = std::unordered_map<std::string, std::string>;

std::optional<std::string> resolveModule(std::string requirePath, std::string requirerChunkname, std::string* error);
std::optional<ResolvedModule> resolveForTypeCheck(
    std::string requirePath,
    std::string requirerChunkname,
    std::string* error,
    const SourceOverrides* sources = nullptr
);

int resolveModule_luau(lua_State* L);
