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

std::optional<MountIdentifier> parseMountIdentifier(std::string_view identifier)
{
    if (identifier.empty() || identifier[0] != '(')
        return std::nullopt;

    size_t close = identifier.find(") ");
    if (close == std::string_view::npos || close == 1)
        return std::nullopt;

    MountIdentifier result;
    for (char c : identifier.substr(1, close - 1))
    {
        if (c < '0' || c > '9')
            return std::nullopt;
        result.id = result.id * 10 + (c - '0');
    }

    std::string_view rest = identifier.substr(close + 2);
    size_t slash = rest.find('/');
    result.key = rest.substr(0, slash);
    if (result.key.empty())
        return std::nullopt;

    if (slash != std::string_view::npos)
        result.path = rest.substr(slash + 1);

    return result;
}

bool isInsideMountSource(const LoadedMountsFile& entry, std::string_view path)
{
    std::string normalizedPath = normalizePath(path);

    for (const auto& [_, mount] : entry.file.mounts)
    {
        std::optional<std::string> source = resolveMountSource(entry, mount);
        if (!source)
            continue;

        std::string root = getMountRoot(*source);
        if (normalizedPath.rfind(root + "/", 0) == 0 || getMountRoot(normalizedPath) == root)
            return true;
    }

    return false;
}
