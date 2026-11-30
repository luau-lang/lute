#include "lute/configresolver.h"

#include "lute/userlandvfs.h"

#include "Luau/FileUtils.h"
#include "Luau/LuauConfig.h"
#include "Luau/StringUtils.h"

namespace Luau
{

LuteConfigResolver::LuteConfigResolver(Luau::Mode mode, MountTable& mountTable)
    : mountTable(mountTable)
{
    defaultConfig.mode = mode;
}

const Luau::Config& LuteConfigResolver::getConfig(const Luau::ModuleName& name, const TypeCheckLimits& limits) const
{
    UserlandVfs vfs{mountTable};
    if (name != "-" && vfs.resetToPath(name) == NavigationStatus::Success)
    {
        reportMountsErrors(vfs.getMountsFile());

        if (vfs.isMounted())
        {
            std::optional<std::string> root = vfs.getMountDirectory();
            std::optional<std::string> directory = getParentPath(vfs.getAbsoluteFilePath());
            if (!root || !directory)
                return defaultConfig;

            return readConfigRec(*directory, *root);
        }
    }

    std::optional<std::string> path = getParentPath(name);
    if (!path)
        return defaultConfig;

    return readConfigRec(*path);
}

void LuteConfigResolver::reportMountsErrors(const LoadedMountsFile* entry) const
{
    if (!entry || reportedMountsFiles.contains(entry->id))
        return;

    reportedMountsFiles.insert(entry->id);
    for (const MountsFileError& error : entry->file.errors)
        configErrors.emplace_back(format("%s:%zu:%zu", entry->path.c_str(), error.line, error.column), error.message);
}

const Luau::Config& LuteConfigResolver::readConfigRec(const std::string& path, const std::string& boundary) const
{
    std::unordered_map<std::string, Luau::Config>& cache = boundary.empty() ? configCache : mountConfigCaches[boundary];

    auto it = cache.find(path);
    if (it != cache.end())
        return it->second;

    std::optional<std::string> parent = path == boundary ? std::nullopt : getParentPath(path);
    Luau::Config result = parent ? readConfigRec(*parent, boundary) : defaultConfig;

    std::optional<std::string> configPath = joinPaths(path, Luau::kConfigName);
    if (!isFile(*configPath))
        configPath = std::nullopt;

    std::optional<std::string> luauConfigPath = joinPaths(path, Luau::kLuauConfigName);
    if (!isFile(*luauConfigPath))
        luauConfigPath = std::nullopt;

    if (configPath && luauConfigPath)
    {
        std::string ambiguousError = format("Both %s and %s files exist", Luau::kConfigName, Luau::kLuauConfigName);
        configErrors.emplace_back(*configPath, std::move(ambiguousError));
    }
    else if (configPath)
    {
        if (std::optional<std::string> contents = readFile(*configPath))
        {
            Luau::ConfigOptions::AliasOptions aliasOpts;
            aliasOpts.configLocation = *configPath;
            aliasOpts.overwriteAliases = true;

            Luau::ConfigOptions opts;
            opts.aliasOptions = std::move(aliasOpts);

            std::optional<std::string> error = Luau::parseConfig(*contents, result, opts);
            if (error)
                configErrors.emplace_back(*configPath, *error);
        }
    }
    else if (luauConfigPath)
    {
        if (std::optional<std::string> contents = readFile(*luauConfigPath))
        {
            Luau::ConfigOptions::AliasOptions aliasOpts;
            aliasOpts.configLocation = *luauConfigPath;
            aliasOpts.overwriteAliases = true;

            std::optional<std::string> error = Luau::extractLuauConfig(*contents, result, aliasOpts, Luau::InterruptCallbacks{});
            if (error)
                configErrors.emplace_back(*luauConfigPath, *error);
        }
    }

    return cache[path] = result;
}

} // namespace Luau
