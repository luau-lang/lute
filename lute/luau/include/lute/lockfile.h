#pragma once

#include "Luau/LuauConfig.h"

#include <string_view>

namespace Lute
{

std::optional<std::string> parseLockfile(std::string_view source, Luau::ConfigTable& table);
int parseLockfile_luau(lua_State* state);

} // namespace Lute
