#pragma once

#include <string_view>

class LuteReporter;

// Enables every non-experimental Luau flag.
void setLuauFlags();

// Applies a comma-separated list of flag overrides, with the syntax of the Luau CLI's `--fflags` option:
// `Name` or `Name=true|false` sets a boolean flag, `Name=<integer>` sets an integer flag, and a bare
// `true` or `false` sets every boolean Luau flag. Reports unrecognized flags and values as warnings.
void applyLuauFlagOverrides(std::string_view list, LuteReporter& reporter);
