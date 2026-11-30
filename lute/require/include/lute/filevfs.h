#pragma once

#include "lute/modulepath.h"

#include <optional>
#include <string>

std::optional<std::string> expandHomeDirectory(const std::string& path);
ConfigStatus getModuleConfigStatus(const ModulePath& modulePath);
std::optional<std::string> getModuleConfig(const ModulePath& modulePath);

class FileVfs
{
public:
    NavigationStatus resetToStdIn();
    NavigationStatus resetToPath(const std::string& path);
    NavigationStatus jumpToAlias(const std::string& path);

    NavigationStatus toParent();
    NavigationStatus toChild(const std::string& name);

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
