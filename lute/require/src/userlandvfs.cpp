#include "lute/userlandvfs.h"

#include "lute/common.h"
#include "lute/fileutils.h"
#include "lute/filevfs.h"
#include "lute/modulepath.h"
#include "lute/mountsfile.h"
#include "lute/mountsource.h"
#include "lute/mounttable.h"

#include "Luau/Config.h"
#include "Luau/FileUtils.h"

#include <optional>
#include <string>
#include <string_view>

static bool isStrictlyAbove(std::string_view directory, std::string_view descendant)
{
    if (descendant.size() <= directory.size() || descendant.compare(0, directory.size(), directory) != 0)
        return false;

    return directory.back() == '/' || descendant[directory.size()] == '/';
}

// Turns the path of a module's file into the path of the folder or file name it was found by, such as
// "lib/init.luau" into "lib", so a blocked require reports the same path as a folder with no init file.
static std::string stripModuleSuffix(std::string path)
{
    for (std::string_view suffix : {"/init.luau", "/init.lua", ".luau", ".lua"})
    {
        if (path.size() >= suffix.size() && path.compare(path.size() - suffix.size(), suffix.size(), suffix) == 0)
            return path.substr(0, path.size() - suffix.size());
    }

    return path;
}

static const LoadedMountsFile* findGoverningMountsFile(MountTable& mounts, std::optional<ModulePath> modulePath)
{
    if (!modulePath || modulePath->toParent() == NavigationStatus::NotFound)
        return nullptr;

    std::optional<std::string> directory = getParentPath(modulePath->getPotentialConfigPath(kMountsFileName));
    while (directory)
    {
        for (const char* name : {kMountsFileName, kMountsLuauFileName})
        {
            std::string candidate = joinPaths(*directory, name);
            if (Lute::isFile(candidate))
                return &mounts.load(candidate);
        }

        directory = getParentPath(*directory);
    }

    return nullptr;
}

UserlandVfs::UserlandVfs(MountTable& mountTable)
    : mountTable(mountTable)
{
}

NavigationStatus UserlandVfs::resetToStdIn()
{
    return resetToDisk(fileVfs.resetToStdIn());
}

NavigationStatus UserlandVfs::resetToPath(const std::string& path)
{
    if (std::optional<MountIdentifier> identifier = parseMountIdentifier(path))
    {
        if (const LoadedMountsFile* entry = mountTable.findById(identifier->id))
        {
            requirer.reset();
            governingMountsFile.reset();
            NavigationStatus status = resetToMount(*entry, identifier->key, identifier->path);
            requirerMount = RequirerMount{entry, toLower(identifier->key)};
            return status;
        }
    }

    return resetToDisk(fileVfs.resetToPath(path));
}

NavigationStatus UserlandVfs::resetToDisk(NavigationStatus status)
{
    mount.reset();
    requirer = fileVfs.getModulePath();
    requirerMount.reset();
    governingMountsFile.reset();
    return status;
}

NavigationStatus UserlandVfs::resetToMount(const LoadedMountsFile& entry, std::string_view key, std::optional<std::string_view> path)
{
    const Mount* definition = entry.file.mounts.find(toLower(key));
    if (!definition)
        return NavigationStatus::NotFound;

    std::optional<std::string> source = resolveMountSource(entry, *definition);
    if (!source)
        return NavigationStatus::NotFound;

    MountPosition position;
    position.mountsFile = &entry;
    position.key = definition->key;
    position.root = getMountRoot(*source);

    std::optional<std::string> parent = getParentPath(position.root);
    size_t nameStart = position.root.find_last_of("/\\");
    if (!parent || nameStart == std::string::npos)
        return NavigationStatus::NotFound;

    std::optional<ModulePath> fromParent = ModulePath::create(*parent, position.root.substr(nameStart + 1), Lute::isFile, Lute::isDirectory);
    if (!fromParent)
        return NavigationStatus::NotFound;

    ResolvedRealPath resolved = fromParent->getRealPath();
    if (resolved.status != NavigationStatus::Success)
        return resolved.status;

    bool isFileMount = resolved.type == ResolvedRealPath::PathType::File && resolved.realPath[position.root.size()] != '/';
    if (isFileMount)
    {
        if (path)
            return NavigationStatus::NotFound;
        position.file = resolved.realPath;
    }
    else if (!path || *path == "init.luau" || *path == "init.lua")
    {
        position.modulePath = ModulePath::create(position.root, "", Lute::isFile, Lute::isDirectory);
        if (!position.modulePath)
            return NavigationStatus::NotFound;
    }
    else
    {
        position.modulePath = ModulePath::create(position.root, std::string(*path), Lute::isFile, Lute::isDirectory);
        if (!position.modulePath)
            return NavigationStatus::NotFound;
    }

    mount = std::move(position);
    return NavigationStatus::Success;
}

NavigationStatus UserlandVfs::jumpToAlias(const std::string& path)
{
    if (!mount)
        return fileVfs.jumpToAlias(path);

    if (!mount->modulePath || path.empty() || path[0] == '~' || isAbsolutePath(path))
        return NavigationStatus::NotFound;

    return navigateModulePath(*mount->modulePath, normalizePath(path));
}

AliasFallbackResult UserlandVfs::toAliasFallback(std::string_view aliasUnprefixed)
{
    const LoadedMountsFile* entry = getMountsFile();
    if (!entry)
        return {};

    const MountsAliasMap* scope = &entry->file.aliases;
    if (mount)
    {
        const Mount* definition = entry->file.mounts.find(toLower(mount->key));
        if (!definition)
            return {};
        scope = &definition->aliases;
    }

    const std::optional<std::string>* value = scope->find(toLower(aliasUnprefixed));
    if (!value || !*value)
        return {};

    return navigateToAliasValue(*entry, *scope, **value, 0);
}

AliasFallbackResult UserlandVfs::navigateToAliasValue(const LoadedMountsFile& entry, const MountsAliasMap& scope, std::string_view value, size_t depth)
{
    if (depth > scope.size())
        return {};

    if (value.empty() || value[0] != '@')
    {
        mount.reset();
        bool isRooted = !value.empty() && (value[0] == '~' || isAbsolutePath(value));
        return {fileVfs.resetToPath(isRooted ? std::string(value) : joinPaths(entry.directory, value))};
    }

    std::string_view path = value.substr(1);
    size_t slash = path.find('/');
    std::string alias = toLower(path.substr(0, slash));
    std::string_view rest = slash == std::string_view::npos ? std::string_view{} : path.substr(slash + 1);

    if (alias == "std" || alias == "lute")
        return {NavigationStatus::Success, BuiltinTarget{alias, std::string(value)}};

    if (alias == "mounts")
    {
        size_t keyEnd = rest.find('/');
        std::string key = toLower(rest.substr(0, keyEnd));
        NavigationStatus status = resetToMount(entry, key, std::nullopt);
        if (status != NavigationStatus::Success)
            return {status};

        // A require that starts outside this mount instance's hierarchy may only reach its allowed targets.
        const Mount* definition = entry.file.mounts.find(key);
        bool startsInside = requirerMount && requirerMount->mountsFile == &entry && requirerMount->key == key;
        if (definition->allowedTargets && !startsInside)
            mount->allowedTargets = &*definition->allowedTargets;

        return {navigateThroughPath(keyEnd == std::string_view::npos ? std::string_view{} : rest.substr(keyEnd + 1))};
    }

    const std::optional<std::string>* next = scope.find(alias);
    if (!next || !*next)
        return {};

    AliasFallbackResult result = navigateToAliasValue(entry, scope, **next, depth + 1);
    if (result.status != NavigationStatus::Success)
        return result;

    if (result.builtin)
    {
        if (!rest.empty())
            result.builtin->path += "/" + std::string(rest);
        return result;
    }

    return {navigateThroughPath(rest)};
}

NavigationStatus UserlandVfs::navigateThroughPath(std::string_view path)
{
    if (path.empty())
        return NavigationStatus::Success;

    if (!mount)
        return fileVfs.navigateThroughPath(path);

    if (!mount->modulePath)
        return NavigationStatus::NotFound;

    if (!mount->allowedTargets)
        return navigateModulePath(*mount->modulePath, path);

    std::string targetPath = mount->targetPath;
    if (checkAllowedPath(path, targetPath) != NavigationStatus::Success)
        return NavigationStatus::NotFound;

    NavigationStatus status = navigateModulePath(*mount->modulePath, path);
    if (status == NavigationStatus::Success)
        mount->targetPath = std::move(targetPath);

    return status;
}

// Applies each segment of path to targetPath, and fails on the first segment that leaves the allowed targets.
NavigationStatus UserlandVfs::checkAllowedPath(std::string_view path, std::string& targetPath) const
{
    size_t start = 0;
    while (true)
    {
        size_t slash = path.find('/', start);
        std::string_view segment = path.substr(start, slash == std::string_view::npos ? std::string_view::npos : slash - start);
        if (segment == "..")
        {
            if (targetPath.empty())
                return NavigationStatus::NotFound;

            size_t last = targetPath.find_last_of('/');
            targetPath.erase(last == std::string::npos ? 0 : last);
        }
        else if (!segment.empty() && segment != ".")
        {
            if (!targetPath.empty())
                targetPath += '/';
            targetPath += toLower(segment);

            if (!mount->allowedTargets->passable.contains(targetPath))
                return NavigationStatus::NotFound;
        }

        if (slash == std::string_view::npos)
            return NavigationStatus::Success;

        start = slash + 1;
    }
}

// A require from outside a mount that stops on a passable path it doesn't list looks like a folder with no init file.
bool UserlandVfs::isBlockedEnd() const
{
    return mount && mount->allowedTargets && !mount->targetPath.empty() && !mount->allowedTargets->targets.contains(mount->targetPath);
}

NavigationStatus UserlandVfs::toParent()
{
    if (!mount)
        return fileVfs.toParent();

    if (!mount->modulePath)
        return NavigationStatus::NotFound;

    NavigationStatus status = mount->modulePath->toParent();
    if (status == NavigationStatus::Success && mount->allowedTargets)
        checkAllowedPath("..", mount->targetPath);

    return status;
}

NavigationStatus UserlandVfs::toChild(const std::string& name)
{
    if (!mount)
        return fileVfs.toChild(name);

    if (!mount->modulePath)
        return NavigationStatus::NotFound;

    if (!mount->allowedTargets)
        return mount->modulePath->toChild(name);

    std::string targetPath = mount->targetPath;
    if (checkAllowedPath(name, targetPath) != NavigationStatus::Success)
        return NavigationStatus::NotFound;

    NavigationStatus status = mount->modulePath->toChild(name);
    if (status == NavigationStatus::Success)
        mount->targetPath = std::move(targetPath);

    return status;
}

bool UserlandVfs::isModulePresent() const
{
    if (!mount)
        return fileVfs.isModulePresent();

    if (isBlockedEnd())
        return false;

    if (mount->file)
        return Lute::isFile(*mount->file);

    ResolvedRealPath resolved = mount->modulePath->getRealPath();
    return resolved.status == NavigationStatus::Success && Lute::isFile(resolved.realPath);
}

bool UserlandVfs::isMounted() const
{
    return mount.has_value();
}

std::optional<std::string> UserlandVfs::getContents(const std::string& path) const
{
    return fileVfs.getContents(path);
}

std::string UserlandVfs::getIdentifier() const
{
    if (!mount)
        return fileVfs.getFilePath();

    std::string identifier = "(" + std::to_string(mount->mountsFile->id) + ") " + mount->key;
    if (!mount->file)
        identifier += "/" + getAbsoluteFilePath().substr(mount->root.size() + 1);

    return identifier;
}

std::string UserlandVfs::getCacheKey() const
{
    return mount ? getIdentifier() : fileVfs.getAbsoluteFilePath();
}

std::string UserlandVfs::getAbsoluteFilePath() const
{
    if (!mount)
        return fileVfs.getAbsoluteFilePath();

    if (mount->file)
        return *mount->file;

    std::string realPath = mount->modulePath->getRealPath().realPath;
    if (isBlockedEnd())
        return stripModuleSuffix(realPath);

    return realPath;
}

std::optional<std::string> UserlandVfs::getMountDirectory() const
{
    if (!mount || mount->file)
        return std::nullopt;

    return mount->root;
}

const LoadedMountsFile* UserlandVfs::getMountsFile() const
{
    if (mount)
        return mount->mountsFile;

    if (!governingMountsFile)
        governingMountsFile = findGoverningMountsFile(mountTable, requirer);

    return *governingMountsFile;
}

ConfigStatus UserlandVfs::getConfigStatus() const
{
    if (mount)
        return mount->modulePath ? getModuleConfigStatus(*mount->modulePath) : ConfigStatus::Absent;

    const LoadedMountsFile* entry = getMountsFile();
    const std::optional<ModulePath>& modulePath = fileVfs.getModulePath();
    if (entry && modulePath)
    {
        std::optional<std::string> directory = getParentPath(modulePath->getPotentialConfigPath(Luau::kConfigName));
        if (directory && isStrictlyAbove(normalizePath(*directory), entry->directory))
            return ConfigStatus::Absent;
    }

    return fileVfs.getConfigStatus();
}

std::optional<std::string> UserlandVfs::getConfig() const
{
    if (mount)
        return getModuleConfig(*mount->modulePath);

    return fileVfs.getConfig();
}
