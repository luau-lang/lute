#pragma once

#include "lute/filevfs.h"
#include "lute/modulepath.h"
#include "lute/mounttable.h"

#include <optional>
#include <string>
#include <string_view>

// A builtin library that a mount alias chain ends at, such as alias "std" with path "@std/json".
struct BuiltinTarget
{
    std::string alias;
    std::string path;
};

struct AliasFallbackResult
{
    NavigationStatus status = NavigationStatus::NotFound;
    std::optional<BuiltinTarget> builtin;
};

class UserlandVfs
{
public:
    explicit UserlandVfs(MountTable& mountTable);

    NavigationStatus resetToStdIn();
    NavigationStatus resetToPath(const std::string& path);
    NavigationStatus jumpToAlias(const std::string& path);
    AliasFallbackResult toAliasFallback(std::string_view aliasUnprefixed);

    NavigationStatus toParent();
    NavigationStatus toChild(const std::string& name);

    bool isModulePresent() const;
    bool isMounted() const;
    std::optional<std::string> getContents(const std::string& path) const;

    std::string getIdentifier() const;
    std::string getCacheKey() const;
    std::string getAbsoluteFilePath() const;
    std::optional<std::string> getMountDirectory() const;
    const LoadedMountsFile* getMountsFile() const;

    ConfigStatus getConfigStatus() const;
    std::optional<std::string> getConfig() const;

private:
    struct MountPosition
    {
        const LoadedMountsFile* mountsFile = nullptr;
        std::string key;
        std::string root;
        std::optional<ModulePath> modulePath;
        std::optional<std::string> file;
    };

    MountTable& mountTable;
    FileVfs fileVfs;
    std::optional<MountPosition> mount;
    std::optional<ModulePath> requirer;
    mutable std::optional<const LoadedMountsFile*> governingMountsFile;

    NavigationStatus resetToMount(const LoadedMountsFile& entry, std::string_view key, std::optional<std::string_view> path);
    NavigationStatus resetToDisk(NavigationStatus status);
    AliasFallbackResult navigateToAliasValue(const LoadedMountsFile& entry, const MountsAliasMap& scope, const std::string& value, size_t depth);
    NavigationStatus navigateThroughPath(std::string_view path);
};
