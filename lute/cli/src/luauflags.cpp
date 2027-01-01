#include "lute/luauflags.h"

#include "Luau/Common.h"
#include "Luau/ExperimentalFlags.h"

#include <stdexcept>
#include <string_view>

LUAU_FASTINT(LuauTarjanChildLimit)

static void enableAllLuauFlags()
{
    for (Luau::FValue<bool>* flag = Luau::FValue<bool>::list; flag; flag = flag->next)
    {
        if (strncmp(flag->name, "Luau", 4) == 0 && !Luau::isAnalysisFlagExperimental(flag->name))
            flag->value = true;
    }
}

[[maybe_unused]] static void setLuauFlag(std::string_view name, bool state)
{
    for (Luau::FValue<bool>* flag = Luau::FValue<bool>::list; flag; flag = flag->next)
    {
        if (name == flag->name)
        {
            flag->value = state;
            return;
        }
    }

    throw std::runtime_error("Unrecognized Luau flag");
}

void setLuauFlags()
{
    enableAllLuauFlags();

    // Match luau-lsp's bounded limit for large API definition files.
    if (FInt::LuauTarjanChildLimit > 0 && FInt::LuauTarjanChildLimit < 15000)
        FInt::LuauTarjanChildLimit.value = 15000;

    // Individual flags can be overridden here as needed, e.g.:
    // setLuauFlag("LuauSomeFlagThatCausedARegression", false);
}
