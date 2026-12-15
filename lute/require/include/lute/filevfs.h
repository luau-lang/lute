#pragma once

#include "lute/modulepath.h"

#include <optional>
#include <string>
#include <string_view>

std::optional<std::string> expandHomeDirectory(const std::string& path);
ConfigStatus getModuleConfigStatus(const ModulePath& modulePath);
std::optional<std::string> getModuleConfig(const ModulePath& modulePath);

// Walks a relative path from modulePath with Luau's require navigator, so "..", "." and empty components follow
// the same rules as a require. Leaves modulePath unchanged if the walk fails.
NavigationStatus navigateModulePath(ModulePath& modulePath, std::string_view path);

class FileVfs
{
public:
    NavigationStatus resetToStdIn();
    NavigationStatus resetToPath(const std::string& path);
    NavigationStatus jumpToAlias(const std::string& path);

    NavigationStatus toParent();
    NavigationStatus toChild(const std::string& name);
    NavigationStatus navigateThroughPath(std::string_view path);

    bool isModulePresent() const;
    std::string getFilePath() const;
    std::string getAbsoluteFilePath() const;
    std::optional<std::string> getContents(const std::string& path) const;

    ConfigStatus getConfigStatus() const;
    std::optional<std::string> getConfig() const;

    const std::optional<ModulePath>& getModulePath() const;

private:
    std::optional<ModulePath> modulePath;

    NavigationStatus doReset(const std::string& path, std::function<bool(const std::string&)> handleRelativePath);
};
