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

NavigationStatus navigateModulePath(ModulePath& modulePath, std::string_view path)
{
    ModulePathNavigationContext context{modulePath};
    Luau::Require::ErrorHandler errorHandler;
    Luau::Require::Navigator navigator{context, errorHandler};
    if (navigator.navigate("@self/" + std::string(path)) == Luau::Require::Navigator::Status::ErrorReported)
        return NavigationStatus::NotFound;

    modulePath = context.getCurrentModulePath();
    return NavigationStatus::Success;
}

std::optional<std::string> expandHomeDirectory(const std::string& path)
{
    if (path.empty() || path[0] != '~')
        return path;

    auto result = uvutils::getStringFromUv(uv_os_homedir);
    if (result.get_if<uvutils::UvError>() != nullptr)
        return std::nullopt;

    std::string* homeDir = result.get_if<std::string>();

    if (path.size() == 1)
        return *homeDir;
    if (path[1] == '/' || path[1] == '\\')
        return *homeDir + path.substr(1);

    return path;
}

NavigationStatus FileVfs::resetToStdIn()
{
    std::optional<std::string> cwd = getCurrentWorkingDirectory();
    if (!cwd)
        return NavigationStatus::NotFound;

    size_t firstSlash = cwd->find_first_of("\\/");
    LUTE_ASSERT(firstSlash != std::string::npos);

    modulePath = ModulePath::create(cwd->substr(0, firstSlash), cwd->substr(firstSlash + 1), Lute::isFile, Lute::isDirectory, "./");
    return modulePath ? NavigationStatus::Success : NavigationStatus::NotFound;
}

NavigationStatus FileVfs::doReset(const std::string& path, std::function<bool(const std::string&)> handleRelativePath)
{
    std::optional<std::string> pathToProcess = expandHomeDirectory(path);
    if (!pathToProcess)
        return NavigationStatus::NotFound;

    std::string normalizedPath = normalizePath(*pathToProcess);

    if (isAbsolutePath(normalizedPath))
    {
        size_t firstSlash = normalizedPath.find_first_of('/');
        LUTE_ASSERT(firstSlash != std::string::npos);

        modulePath = ModulePath::create(normalizedPath.substr(0, firstSlash), normalizedPath.substr(firstSlash + 1), Lute::isFile, Lute::isDirectory);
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

            modulePath = ModulePath::create(
                joinedPath.substr(0, firstSlash), joinedPath.substr(firstSlash + 1), Lute::isFile, Lute::isDirectory, normalizedPath
            );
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
            return navigateModulePath(*modulePath, normalizedPath) == NavigationStatus::Success;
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

NavigationStatus FileVfs::navigateThroughPath(std::string_view path)
{
    LUTE_ASSERT(modulePath);
    return navigateModulePath(*modulePath, path);
}

bool FileVfs::isModulePresent() const
{
    return Lute::isFile(getAbsoluteFilePath());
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

ConfigStatus getModuleConfigStatus(const ModulePath& modulePath)
{
    bool luaurcExists = Lute::isFile(modulePath.getPotentialConfigPath(Luau::kConfigName));
    bool luauConfigExists = Lute::isFile(modulePath.getPotentialConfigPath(Luau::kLuauConfigName));

    if (luaurcExists && luauConfigExists)
        return ConfigStatus::Ambiguous;
    else if (luauConfigExists)
        return ConfigStatus::PresentLuau;
    else if (luaurcExists)
        return ConfigStatus::PresentJson;

    return ConfigStatus::Absent;
}

std::optional<std::string> getModuleConfig(const ModulePath& modulePath)
{
    ConfigStatus status = getModuleConfigStatus(modulePath);
    LUTE_ASSERT(status == ConfigStatus::PresentJson || status == ConfigStatus::PresentLuau);

    if (status == ConfigStatus::PresentJson)
        return readFile(modulePath.getPotentialConfigPath(Luau::kConfigName));
    else if (status == ConfigStatus::PresentLuau)
        return readFile(modulePath.getPotentialConfigPath(Luau::kLuauConfigName));

    LUTE_UNREACHABLE();
}

ConfigStatus FileVfs::getConfigStatus() const
{
    LUTE_ASSERT(modulePath);
    return getModuleConfigStatus(*modulePath);
}

std::optional<std::string> FileVfs::getConfig() const
{
    LUTE_ASSERT(modulePath);
    return getModuleConfig(*modulePath);
}

const std::optional<ModulePath>& FileVfs::getModulePath() const
{
    return modulePath;
}
