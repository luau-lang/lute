#include "lute/mountsource.h"

#include "lute/filevfs.h"
#include "lute/modulepath.h"

#include "Luau/FileUtils.h"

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

std::string getMountRoot(std::string_view source)
{
    return std::string(removeModuleSuffix(source));
}
