#include "lute/luauflags.h"

#include "lute/reporter.h"

#include "Luau/Common.h"
#include "Luau/ExperimentalFlags.h"

#include <charconv>
#include <optional>
#include <stdexcept>
#include <string>
#include <string_view>
#include <system_error>

namespace
{

constexpr std::string_view luauFlagPrefix = "Luau";

bool isLuauFlag(std::string_view name)
{
    return name.substr(0, luauFlagPrefix.size()) == luauFlagPrefix;
}

template<typename T>
bool matchesFlagName(const Luau::FValue<T>& flag, std::string_view name)
{
    const std::string_view flagName = flag.name;
    if (name == flagName)
        return true;

    return flag.version != 0 && name.substr(0, flagName.size()) == flagName && name.substr(flagName.size()) == std::to_string(flag.version);
}

template<typename T>
Luau::FValue<T>* findFlag(std::string_view name)
{
    for (Luau::FValue<T>* flag = Luau::FValue<T>::list; flag; flag = flag->next)
    {
        if (matchesFlagName(*flag, name))
            return flag;
    }

    return nullptr;
}

std::optional<bool> parseBool(std::string_view text)
{
    if (text == "true" || text == "True")
        return true;
    if (text == "false" || text == "False")
        return false;
    return std::nullopt;
}

std::optional<int> parseInt(std::string_view text)
{
    const char* const first = text.data();
    const char* const last = first + text.size();

    int value = 0;
    const auto [end, error] = std::from_chars(first, last, value);
    if (error != std::errc{} || end != last)
        return std::nullopt;

    return value;
}

void enableAllLuauFlags()
{
    for (Luau::FValue<bool>* flag = Luau::FValue<bool>::list; flag; flag = flag->next)
    {
        if (isLuauFlag(flag->name) && !Luau::isAnalysisFlagExperimental(flag->name))
            flag->value = true;
    }
}

void setAllLuauFlags(bool state)
{
    for (Luau::FValue<bool>* flag = Luau::FValue<bool>::list; flag; flag = flag->next)
    {
        if (isLuauFlag(flag->name))
            flag->value = state;
    }
}

[[maybe_unused]] void setLuauFlag(std::string_view name, bool state)
{
    Luau::FValue<bool>* flag = findFlag<bool>(name);
    if (!flag)
        throw std::runtime_error("Unrecognized Luau flag");

    flag->value = state;
}

void applyOverride(std::string_view name, std::string_view value, LuteReporter& reporter)
{
    if (Luau::FValue<bool>* boolFlag = findFlag<bool>(name))
    {
        if (const std::optional<bool> state = parseBool(value))
            boolFlag->value = *state;
        else
            reporter.reportError("Warning: flag '" + std::string(name) + "' expects true or false, got '" + std::string(value) + "'.");
    }
    else if (Luau::FValue<int>* intFlag = findFlag<int>(name))
    {
        if (const std::optional<int> number = parseInt(value))
            intFlag->value = *number;
        else
            reporter.reportError("Warning: flag '" + std::string(name) + "' expects an integer, got '" + std::string(value) + "'.");
    }
    else
    {
        reporter.reportError("Warning: unrecognized flag '" + std::string(name) + "'.");
    }
}

void applyOverrideElement(std::string_view element, LuteReporter& reporter)
{
    if (const size_t separator = element.find('='); separator != std::string_view::npos)
        applyOverride(element.substr(0, separator), element.substr(separator + 1), reporter);
    else if (const std::optional<bool> state = parseBool(element))
        setAllLuauFlags(*state);
    else if (!element.empty())
        applyOverride(element, "true", reporter);
}

} // namespace

void setLuauFlags()
{
    enableAllLuauFlags();

    // Individual flags can be overridden here as needed, e.g.:
    // setLuauFlag("LuauSomeFlagThatCausedARegression", false);
    // Remove when we bump to 750
    setLuauFlag("LuauErrorSuppressionIncludedInGenerics", false);
}

void applyLuauFlagOverrides(std::string_view list, LuteReporter& reporter)
{
    while (!list.empty())
    {
        const size_t comma = list.find(',');
        applyOverrideElement(list.substr(0, comma), reporter);
        list = comma == std::string_view::npos ? std::string_view{} : list.substr(comma + 1);
    }
}
