#pragma once

#include "Luau/RequireNavigator.h"

#include <functional>
#include <optional>
#include <string>
#include <string_view>

enum class NavigationStatus
{
    Success,
    Ambiguous,
    NotFound
};

enum class ConfigStatus
{
    Absent,
    Ambiguous,
    PresentJson,
    PresentLuau
};

// Strips a trailing "/init.luau", "/init.lua", ".luau" or ".lua", so a module file path becomes the path that names the module.
std::string_view removeModuleSuffix(std::string_view path);

struct ResolvedRealPath
{
    enum class PathType
    {
        File,
        Directory
    };

    NavigationStatus status;
    std::string realPath;
    std::optional<std::string> relativePath;
    PathType type;
};

class ModulePath
{
public:
    // (rootDirectory + '/' + filePath) is the full path to the initial file.
    // rootDirectory serves as the boundary for parenting, preventing toParent()
    // from navigating above it. In the simplest cases, rootDirectory might be
    // "C:" (Windows) or "" (Unix-like systems), but it could be a more specific
    // directory in cases where the ModulePath is intended to power navigation
    // strictly within a subtree of a virtual filesystem.
    static std::optional<ModulePath> create(
        std::string rootDirectory,
        std::string filePath,
        std::function<bool(const std::string&)> isAFile,
        std::function<bool(const std::string&)> isADirectory,
        std::optional<std::string> relativePathToTrack = std::nullopt
    );

    ResolvedRealPath getRealPath() const;
    std::string getPotentialConfigPath(const std::string& name) const;

    NavigationStatus toParent();
    NavigationStatus toChild(const std::string& name);

private:
    ModulePath(
        std::string realPathPrefix,
        std::string modulePath,
        std::function<bool(const std::string&)> isAFile,
        std::function<bool(const std::string&)> isADirectory,
        std::optional<std::string> relativePathToTrack = std::nullopt
    );

    std::function<bool(const std::string&)> isAFile;
    std::function<bool(const std::string&)> isADirectory;

    std::string realPathPrefix;
    std::string modulePath;
    std::optional<std::string> relativePathToTrack;
};

class ModulePathNavigationContext : public Luau::Require::NavigationContext
{
public:
    ModulePathNavigationContext(ModulePath modulePath)
        : current(std::move(modulePath))
        , start(current)
    {
    }

    ModulePath getCurrentModulePath() const
    {
        return current;
    }

    NavigateResult resetToRequirer() override
    {
        current = start;
        return NavigateResult::Success;
    }

    NavigateResult jumpToAlias(const std::string& path) override
    {
        return NavigateResult::NotFound;
    }

    NavigateResult toParent() override
    {
        return convert(current.toParent());
    }

    NavigateResult toChild(const std::string& component) override
    {
        return convert(current.toChild(component));
    }

private:
    ModulePath current;
    ModulePath start;

    NavigateResult convert(NavigationStatus status) const
    {
        NavigateResult result = NavigateResult::NotFound;
        switch (status)
        {
        case NavigationStatus::Success:
            result = NavigateResult::Success;
            break;
        case NavigationStatus::Ambiguous:
            result = NavigateResult::Ambiguous;
            break;
        case NavigationStatus::NotFound:
            result = NavigateResult::NotFound;
            break;
        }
        return result;
    }
};
