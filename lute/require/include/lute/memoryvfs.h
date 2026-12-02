#pragma once

#include "lute/modulepath.h"

#include "Luau/RequireMemory.h"

#include <memory>
#include <optional>
#include <string>
#include <vector>

struct MemoryVfsFile
{
    std::string path;
    std::string contents;
    luarequire_MemoryFileKind kind;
};

class MemoryVfs
{
public:
    MemoryVfs(std::string prefix, std::vector<MemoryVfsFile> files);

    NavigationStatus resetToPath(const std::string& path);

    NavigationStatus toParent();
    NavigationStatus toChild(const std::string& name);

    bool isModulePresent() const;
    std::string getIdentifier() const;
    std::optional<std::string> getContents(const std::string& path) const;

    ConfigStatus getConfigStatus() const;
    std::optional<std::string> getConfig() const;

private:
    struct State;
    std::shared_ptr<State> state;
};
