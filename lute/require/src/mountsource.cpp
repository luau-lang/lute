#include "lute/mountsource.h"

#include "lute/filevfs.h"

#include "Luau/FileUtils.h"

#include <array>
#include <string_view>

std::optional<std::string> resolveMountSource(const LoadedMountsFile& entry, const Mount& mount)
{
    if (!mount.source)
        return std::nullopt;

    std::optional<std::string> source = expandHomeDirectory(*mount.source);
    if (!source)
        return std::nullopt;

    if (!isAbsolutePath(*source))
        source = joinPaths(entry.directory, *source);

    return normalizePath(*source);
}

std::string getMountRoot(std::string source)
{
    static constexpr std::array<std::string_view, 4> kSuffixes = {"/init.luau", "/init.lua", ".luau", ".lua"};

    for (std::string_view suffix : kSuffixes)
    {
        if (source.size() > suffix.size() && source.compare(source.size() - suffix.size(), suffix.size(), suffix) == 0)
        {
            source.resize(source.size() - suffix.size());
            break;
        }
    }

    return source;
}
