#include "lute/filevfs.h"

#include "lute/common.h"
#include "lute/fileutils.h"
#include "lute/modulepath.h"
#include "lute/uvutils.h"

#include "Luau/Config.h"
#include "Luau/FileUtils.h"
#include "Luau/LuauConfig.h"

#include "uv.h"

#include <string>

FileVfs::FileVfs()
    : FileVfs(isFile, isDirectory)
{
}

FileVfs::FileVfs(std::function<bool(const std::string&)> isAFile, std::function<bool(const std::string&)> isADirectory)
    : isAFile(std::move(isAFile))
    , isADirectory(std::move(isADirectory))
{
}

NavigationStatus FileVfs::resetToStdIn()
{
    std::optional<std::string> cwd = getCurrentWorkingDirectory();
    if (!cwd)
        return NavigationStatus::NotFound;

    size_t firstSlash = cwd->find_first_of("\\/");
    LUTE_ASSERT(firstSlash != std::string::npos);

    modulePath = ModulePath::create(cwd->substr(0, firstSlash), cwd->substr(firstSlash + 1), isAFile, isADirectory, "./");
    return modulePath ? NavigationStatus::Success : NavigationStatus::NotFound;
}

NavigationStatus FileVfs::doReset(const std::string& path, std::function<bool(const std::string&)> handleRelativePath)
{
    std::string pathToProcess = path;

    // Handle tilde expansion for home directory
    if (!path.empty() && path[0] == '~')
    {
        auto result = uvutils::getStringFromUv(uv_os_homedir);
        if (result.get_if<uvutils::UvError>() != nullptr)
            return NavigationStatus::NotFound;

        std::string* homeDir = result.get_if<std::string>();

        // Replace ~ with home directory
        if (path.size() == 1)
            pathToProcess = *homeDir;
        else if (path[1] == '/' || path[1] == '\\')
            pathToProcess = *homeDir + path.substr(1);
    }

    std::string normalizedPath = normalizePath(pathToProcess);

    if (isAbsolutePath(normalizedPath))
    {
        size_t firstSlash = normalizedPath.find_first_of('/');
        LUTE_ASSERT(firstSlash != std::string::npos);

        modulePath = ModulePath::create(normalizedPath.substr(0, firstSlash), normalizedPath.substr(firstSlash + 1), isAFile, isADirectory);
    }
    else
    {
        if (!handleRelativePath(normalizedPath))
            return NavigationStatus::NotFound;
    }

    return modulePath ? NavigationStatus::Success : NavigationStatus::NotFound;
}

NavigationStatus FileVfs::resetToPath(const std::string& path)
{
    return doReset(
        path,
        [this](const std::string& normalizedPath)
        {
            std::optional<std::string> cwd = getCurrentWorkingDirectory();
            if (!cwd)
                return false;

            std::string joinedPath = normalizePath(*cwd + "/" + normalizedPath);

            size_t firstSlash = joinedPath.find_first_of("\\/");
            LUTE_ASSERT(firstSlash != std::string::npos);

            modulePath =
                ModulePath::create(joinedPath.substr(0, firstSlash), joinedPath.substr(firstSlash + 1), isAFile, isADirectory, normalizedPath);
            return true;
        }
    );
}

NavigationStatus FileVfs::jumpToAlias(const std::string& path)
{
    return doReset(
        path,
        [this](const std::string& normalizedPath)
        {
            ModulePathNavigationContext nc = ModulePathNavigationContext(*modulePath);
            Luau::Require::ErrorHandler er;
            Luau::Require::Navigator navigator(nc, er);
            Luau::Require::Navigator::Status status = navigator.navigate("@self/" + normalizedPath);

            if (status == Luau::Require::Navigator::Status::ErrorReported)
                return false;

            modulePath = nc.getCurrentModulePath();
            return true;
        }
    );
}

NavigationStatus FileVfs::toParent()
{
    LUTE_ASSERT(modulePath);
    return modulePath->toParent();
}

NavigationStatus FileVfs::toChild(const std::string& name)
{
    LUTE_ASSERT(modulePath);
    return modulePath->toChild(name);
}

bool FileVfs::isModulePresent() const
{
    return isAFile(getAbsoluteFilePath());
}

std::string FileVfs::getFilePath() const
{
    LUTE_ASSERT(modulePath);
    ResolvedRealPath result = modulePath->getRealPath();
    LUTE_ASSERT(result.status == NavigationStatus::Success);
    return result.relativePath ? *result.relativePath : result.realPath;
}

std::string FileVfs::getAbsoluteFilePath() const
{
    LUTE_ASSERT(modulePath);
    ResolvedRealPath result = modulePath->getRealPath();
    LUTE_ASSERT(result.status == NavigationStatus::Success);
    return result.realPath;
}

std::optional<std::string> FileVfs::getContents(const std::string& path) const
{
    return readFile(path);
}

ConfigStatus FileVfs::getConfigStatus() const
{
    LUTE_ASSERT(modulePath);

    bool luaurcExists = Lute::isFile(modulePath->getPotentialConfigPath(Luau::kConfigName));
    bool luauConfigExists = Lute::isFile(modulePath->getPotentialConfigPath(Luau::kLuauConfigName));

    if (luaurcExists && luauConfigExists)
        return ConfigStatus::Ambiguous;
    else if (luauConfigExists)
        return ConfigStatus::PresentLuau;
    else if (luaurcExists)
        return ConfigStatus::PresentJson;

    return ConfigStatus::Absent;
}

std::optional<std::string> FileVfs::getConfig() const
{
    LUTE_ASSERT(modulePath);

    ConfigStatus status = getConfigStatus();
    LUTE_ASSERT(status == ConfigStatus::PresentJson || status == ConfigStatus::PresentLuau);

    if (status == ConfigStatus::PresentJson)
        return readFile(modulePath->getPotentialConfigPath(Luau::kConfigName));
    else if (status == ConfigStatus::PresentLuau)
        return readFile(modulePath->getPotentialConfigPath(Luau::kLuauConfigName));

    LUTE_UNREACHABLE();
}
