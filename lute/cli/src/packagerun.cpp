#include "lute/packagerun.h"

#include "lute/common.h"
#include "lute/packagevfs.h"
#include "lute/result.h"
#include "lute/uvutils.h"

#include "Luau/FileUtils.h"
#include "Luau/LuauConfig.h"

#include "uv.h"

#include <algorithm>
#include <cctype>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>

static constexpr std::string_view kStorePathPrefix = "@pkg/";

// Expands "@pkg/<key>" to "<homedir>/.loom/store/<key>".
// Returns nullopt if the home directory cannot be determined.
static std::optional<std::string> expandStorePath(std::string_view path)
{
    if (path.substr(0, kStorePathPrefix.size()) != kStorePathPrefix)
        return std::string(path);

    auto result = uvutils::getStringFromUv(uv_os_homedir);
    std::string* homeDir = result.get_if<std::string>();
    if (!homeDir)
        return std::nullopt;

    return *homeDir + "/.loom/store/" + std::string(path.substr(kStorePathPrefix.size()));
}

std::optional<std::string> getAbsolutePathToNearestLockfile(std::string entryFile)
{
    if (!isAbsolutePath(entryFile))
    {
        std::optional<std::string> cwd = getCurrentWorkingDirectory();
        if (!cwd)
            return std::nullopt;

        entryFile = joinPaths(*cwd, entryFile);
    }
    entryFile = normalizePath(entryFile);

    std::optional<std::string> currentPath = getParentPath(entryFile);
    while (currentPath)
    {
        std::string lockfilePath = joinPaths(*currentPath, "pkg.lock.luau");
        if (isFile(lockfilePath))
            return lockfilePath;

        currentPath = getParentPath(*currentPath);
    }

    return std::nullopt;
}

static std::string toLower(std::string_view str)
{
    std::string result(str);
    std::transform(
        result.begin(),
        result.end(),
        result.begin(),
        [](unsigned char c)
        {
            return std::tolower(c);
        }
    );
    return result;
}

// Reads an alias -> lockfile key map, ignoring a missing field.
static void readAliasMap(const Luau::ConfigTable& table, const char* field, std::unordered_map<std::string, std::string>& aliases)
{
    if (!table.contains(field))
        return;

    const Luau::ConfigTable* map = table.find(field)->get_if<Luau::ConfigTable>();
    if (!map)
        return;

    for (const auto& [k, v] : *map)
    {
        const std::string* alias = k.get_if<std::string>();
        const std::string* depKey = v.get_if<std::string>();
        if (alias && depKey)
            aliases[*alias] = *depKey;
    }
}

static bool isValidExportModulePath(std::string_view path)
{
    if (path.empty() || path.front() == '/' || path.front() == '\\' || path.back() == '/' || path.find('\\') != std::string_view::npos)
        return false;
    auto hasSuffix = [](std::string_view value, std::string_view suffix)
    {
        return value.size() >= suffix.size() && value.substr(value.size() - suffix.size()) == suffix;
    };
    if (hasSuffix(path, ".luau") || hasSuffix(path, ".lua"))
        return false;

    size_t start = 0;
    while (start < path.size())
    {
        size_t end = path.find('/', start);
        std::string_view component = path.substr(start, end == std::string_view::npos ? path.size() - start : end - start);
        if (component.empty() || component == "." || component == ".." || component == "init")
            return false;
        if (end == std::string_view::npos)
            break;
        start = end + 1;
    }
    return true;
}

static std::optional<std::string> readExports(const Luau::ConfigTable& entry, const std::string& packageKey, Package::Info& info)
{
    std::unordered_map<std::string, std::string> parsed;
    if (!entry.contains("exports"))
    {
        info.exports = std::move(parsed);
        return std::nullopt;
    }

    const Luau::ConfigTable* exports = entry.find("exports")->get_if<Luau::ConfigTable>();
    if (!exports)
        return "field 'exports' of package '" + packageKey + "' must be a table";

    for (const auto& [k, v] : *exports)
    {
        const std::string* publicName = k.get_if<std::string>();
        const std::string* target = v.get_if<std::string>();
        if (!publicName || !target)
            return "field 'exports' of package '" + packageKey + "' must be a map of strings";
        if (!isValidExportModulePath(*publicName) || !isValidExportModulePath(*target))
            return "field 'exports' of package '" + packageKey + "' contains an invalid module path";
        parsed[*publicName] = *target;
    }

    info.exports = std::move(parsed);
    return std::nullopt;
}

Lute::Result<LockfileDependencies> getDependenciesFromLockfile(const std::string& lockfilePath)
{
    using Result = Lute::Result<LockfileDependencies>;

    LUTE_ASSERT(isFile(lockfilePath));

    std::optional<std::string> contents = readFile(lockfilePath);
    if (!contents)
        return Result::failure("failed to read lockfile");

    std::string parseError;
    std::optional<Luau::ConfigTable> configOpt = Luau::extractConfig(*contents, {}, &parseError);
    if (!configOpt)
        return Result::failure(std::move(parseError));

    Luau::ConfigTable config = std::move(*configOpt);

    if (!config.contains("packages"))
        return Result::failure("missing required field 'packages'");
    if (!config.contains("dependencies"))
        return Result::failure("missing required field 'dependencies'");

    Luau::ConfigTable* packagesTable = config["packages"].get_if<Luau::ConfigTable>();
    if (!packagesTable)
        return Result::failure("field 'packages' must be a table");
    if (!config["dependencies"].get_if<Luau::ConfigTable>())
        return Result::failure("field 'dependencies' must be a table");

    std::unordered_map<std::string, std::string> rootAliases;
    readAliasMap(config, "dependencies", rootAliases);
    readAliasMap(config, "devDependencies", rootAliases);

    std::optional<std::string> lockfileParentDir = getParentPath(lockfilePath);
    if (!lockfileParentDir)
        return Result::failure("failed to determine lockfile directory");

    // First pass: parse all package entries
    std::unordered_map<std::string, Package::Identifier> keyToIdentifier;
    std::unordered_map<std::string, Package::Info> keyToInfo;
    std::unordered_map<std::string, std::unordered_map<std::string, std::string>> keyToDepAliases;

    for (const auto& [k, v] : *packagesTable)
    {
        const std::string* packageKey = k.get_if<std::string>();
        if (!packageKey)
            return Result::failure("keys in 'packages' must be strings");

        const Luau::ConfigTable* entry = v.get_if<Luau::ConfigTable>();
        if (!entry)
            return Result::failure("package '" + *packageKey + "' must be a table");
        if (!entry->contains("name"))
            return Result::failure("package '" + *packageKey + "' is missing required field 'name'");

        const std::string* name = (*entry).find("name")->get_if<std::string>();
        if (!name)
            return Result::failure("field 'name' of package '" + *packageKey + "' must be a string");

        const std::string* rev = entry->contains("rev") ? (*entry).find("rev")->get_if<std::string>() : nullptr;

        Package::Identifier id;
        id.name = toLower(*name);
        id.version = rev ? *rev : "";
        id.lockfileKey = *packageKey;
        keyToIdentifier[*packageKey] = id;

        Package::Info info;
        if (entry->contains("installPath"))
        {
            const std::string* installPath = (*entry).find("installPath")->get_if<std::string>();
            if (installPath)
            {
                std::optional<std::string> expanded = expandStorePath(*installPath);
                if (!expanded)
                    return Result::failure("failed to determine home directory to expand installPath of package '" + *packageKey + "'");
                if (isAbsolutePath(*expanded))
                    info.rootDirectory = normalizePath(*expanded);
                else
                    info.rootDirectory = joinPaths(*lockfileParentDir, *expanded);
            }
            else
                info.rootDirectory = joinPaths(*lockfileParentDir, "Packages/" + *packageKey);
        }
        else
        {
            info.rootDirectory = joinPaths(*lockfileParentDir, "Packages/" + *packageKey);
        }

        if (std::optional<std::string> exportsError = readExports(*entry, *packageKey, info))
            return Result::failure(std::move(*exportsError));

        keyToInfo[*packageKey] = std::move(info);

        std::unordered_map<std::string, std::string> aliases;
        readAliasMap(*entry, "dependencies", aliases);
        readAliasMap(*entry, "devDependencies", aliases);
        if (!aliases.empty() || entry->contains("dependencies"))
            keyToDepAliases[*packageKey] = std::move(aliases);
    }

    // Second pass: resolve dependency aliases to Identifiers.
    // The alias name becomes the identifier name so that require("@alias")
    // matches correctly in UserlandVfs::toAliasFallback.
    for (auto& [key, info] : keyToInfo)
    {
        auto aliasIt = keyToDepAliases.find(key);
        if (aliasIt != keyToDepAliases.end())
        {
            for (const auto& [alias, depKey] : aliasIt->second)
            {
                auto idIt = keyToIdentifier.find(depKey);
                if (idIt != keyToIdentifier.end())
                {
                    Package::Identifier aliasedId;
                    aliasedId.name = toLower(alias);
                    aliasedId.version = idIt->second.version;
                    aliasedId.lockfileKey = idIt->second.lockfileKey;
                    info.dependencies.push_back(std::move(aliasedId));
                }
            }
        }
    }

    // Build direct dependencies from both root alias maps.
    std::vector<Package::Identifier> directDependencies;
    for (const auto& [alias, depKey] : rootAliases)
    {
        auto it = keyToIdentifier.find(depKey);
        if (it != keyToIdentifier.end())
        {
            Package::Identifier aliasedId;
            aliasedId.name = toLower(alias);
            aliasedId.version = it->second.version;
            aliasedId.lockfileKey = it->second.lockfileKey;
            directDependencies.push_back(std::move(aliasedId));
        }
    }

    // Build all dependencies. Each package is registered under its canonical
    // name. Additionally, register alias entries so that require("@alias")
    // can find the package by the alias name used in the lockfile.
    std::vector<std::pair<Package::Identifier, Package::Info>> allDependencies;
    for (auto& [key, id] : keyToIdentifier)
    {
        auto infoIt = keyToInfo.find(key);
        if (infoIt != keyToInfo.end())
            allDependencies.emplace_back(id, infoIt->second);
    }

    // directDependencies controls root-level permissions, while allDependencies
    // maps root aliases to their package source.
    for (const auto& [alias, depKey] : rootAliases)
    {
        std::string lowerAlias = toLower(alias);
        auto idIt = keyToIdentifier.find(depKey);
        auto infoIt = keyToInfo.find(depKey);
        if (idIt != keyToIdentifier.end() && infoIt != keyToInfo.end() && lowerAlias != idIt->second.name)
        {
            Package::Identifier aliasId;
            aliasId.name = std::move(lowerAlias);
            aliasId.version = idIt->second.version;
            aliasId.lockfileKey = idIt->second.lockfileKey;
            allDependencies.emplace_back(std::move(aliasId), infoIt->second);
        }
    }

    // Register alias entries: for each alias in every package's dependency
    // map, add an allDependencies entry keyed by the alias name. This allows
    // UserlandVfs::jumpToDependencySubtree to find the package by alias.
    for (const auto& [key, aliases] : keyToDepAliases)
    {
        for (const auto& [alias, depKey] : aliases)
        {
            std::string lowerAlias = toLower(alias);
            auto idIt = keyToIdentifier.find(depKey);
            auto infoIt = keyToInfo.find(depKey);
            if (idIt != keyToIdentifier.end() && infoIt != keyToInfo.end() && lowerAlias != idIt->second.name)
            {
                Package::Identifier aliasId;
                aliasId.name = lowerAlias;
                aliasId.version = idIt->second.version;
                aliasId.lockfileKey = idIt->second.lockfileKey;
                allDependencies.emplace_back(std::move(aliasId), infoIt->second);
            }
        }
    }

    return Result::success({std::move(directDependencies), std::move(allDependencies)});
}
