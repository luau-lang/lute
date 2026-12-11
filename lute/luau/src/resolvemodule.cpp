#include "lute/resolvemodule.h"

#include "lute/batteriesvfs.h"
#include "lute/lutevfs.h"
#include "lute/modulepath.h"
#include "lute/runtime.h"
#include "lute/stdlibvfs.h"
#include "lute/userlandvfs.h"

#include "Luau/FileUtils.h"
#include "Luau/RequireNavigator.h"

#include "lua.h"
#include "lualib.h"

#include <optional>
#include <string>

using NC = Luau::Require::NavigationContext;

static NC::NavigateResult convert(NavigationStatus status)
{
    NC::NavigateResult result = NC::NavigateResult::NotFound;
    switch (status)
    {
    case NavigationStatus::Success:
        result = NC::NavigateResult::Success;
        break;
    case NavigationStatus::Ambiguous:
        result = NC::NavigateResult::Ambiguous;
        break;
    case NavigationStatus::NotFound:
        result = NC::NavigateResult::NotFound;
        break;
    }
    return result;
}

static NC::ConfigStatus convert(ConfigStatus status)
{
    NC::ConfigStatus result = NC::ConfigStatus::Ambiguous;
    switch (status)
    {
    case ConfigStatus::Absent:
        result = NC::ConfigStatus::Absent;
        break;
    case ConfigStatus::Ambiguous:
        result = NC::ConfigStatus::Ambiguous;
        break;
    case ConfigStatus::PresentJson:
        result = NC::ConfigStatus::PresentJson;
        break;
    case ConfigStatus::PresentLuau:
        result = NC::ConfigStatus::PresentLuau;
        break;
    }
    return result;
}

// FileVfsContext
class FileVfsContext : public Luau::Require::NavigationContext
{
public:
    FileVfsContext(MountTable& mountTable, std::string requirerChunkname);

    NavigateResult resetToRequirer() override;
    NavigateResult jumpToAlias(const std::string& path) override;
    NavigateResult toAliasFallback(const std::string& aliasUnprefixed) override;

    NavigateResult toParent() override;
    NavigateResult toChild(const std::string& component) override;

    ConfigStatus getConfigStatus() const override;

    ConfigBehavior getConfigBehavior() const override;
    std::optional<std::string> getConfig() const override;

    UserlandVfs vfs;
    std::string requirerChunkname;
};

FileVfsContext::FileVfsContext(MountTable& mountTable, std::string requirerChunkname)
    : vfs(mountTable)
    , requirerChunkname(std::move(requirerChunkname))
{
}

NC::NavigateResult FileVfsContext::resetToRequirer()
{
    return convert(vfs.resetToPath(requirerChunkname));
}

NC::NavigateResult FileVfsContext::jumpToAlias(const std::string& path)
{
    return convert(vfs.jumpToAlias(path));
}

NC::NavigateResult FileVfsContext::toAliasFallback(const std::string& aliasUnprefixed)
{
    AliasFallbackResult result = vfs.toAliasFallback(aliasUnprefixed);
    // resolveModule returns a file path, and builtin libraries have none.
    if (result.builtin)
        return NC::NavigateResult::NotFound;

    return convert(result.status);
}

NC::NavigateResult FileVfsContext::toParent()
{
    return convert(vfs.toParent());
}

NC::NavigateResult FileVfsContext::toChild(const std::string& component)
{
    return convert(vfs.toChild(component));
}

NC::ConfigStatus FileVfsContext::getConfigStatus() const
{
    return convert(vfs.getConfigStatus());
}

NC::ConfigBehavior FileVfsContext::getConfigBehavior() const
{
    return NC::ConfigBehavior::GetConfig;
}

std::optional<std::string> FileVfsContext::getConfig() const
{
    return vfs.getConfig();
}

struct LuteTypeCheckVfs
{
    explicit LuteTypeCheckVfs(MountTable& mountTable)
        : userlandVfs(mountTable)
    {
    }

    UserlandVfs userlandVfs;
    StdLibVfs stdLibVfs;
    LuteVfs luteVfs;
    BatteriesVfs batteriesVfs;

    enum class VFSType
    {
        Disk,
        Std,
        Lute,
        Batteries,
    };
    VFSType vfsType = VFSType::Disk;

    NavigationStatus jumpToAlias(const std::string& path)
    {
        if (vfsType == VFSType::Disk)
        {
            return userlandVfs.jumpToAlias(path);
        }
        return resetToPath(path);
    }

    NavigationStatus resetToPath(const std::string& path)
    {
        if (path.rfind("@std", 0) == 0)
        {
            vfsType = VFSType::Std;
            return stdLibVfs.resetToPath(path);
        }
        else if (path.rfind("@lute", 0) == 0)
        {
            vfsType = VFSType::Lute;
            return luteVfs.resetToPath(path);
        }
        else if (path.rfind("@batteries", 0) == 0)
        {
            vfsType = VFSType::Batteries;
            return batteriesVfs.resetToPath(path);
        }
        else
        {
            vfsType = VFSType::Disk;
            std::string diskPath = path;
            if (!diskPath.empty() && diskPath[0] == '@')
                diskPath = diskPath.substr(1);
            return userlandVfs.resetToPath(diskPath);
        }
    }

    NavigationStatus toParent()
    {
        switch (vfsType)
        {
        case VFSType::Disk:
            return userlandVfs.toParent();
        case VFSType::Std:
            return stdLibVfs.toParent();
        case VFSType::Lute:
            return luteVfs.toParent();
        case VFSType::Batteries:
            return batteriesVfs.toParent();
        }
        return NavigationStatus::NotFound;
    }

    NavigationStatus toChild(const std::string& component)
    {
        switch (vfsType)
        {
        case VFSType::Disk:
            return userlandVfs.toChild(component);
        case VFSType::Std:
            return stdLibVfs.toChild(component);
        case VFSType::Lute:
            return luteVfs.toChild(component);
        case VFSType::Batteries:
            return batteriesVfs.toChild(component);
        }
        return NavigationStatus::NotFound;
    }

    std::string getIdentifier() const
    {
        switch (vfsType)
        {
        case VFSType::Disk:
            return userlandVfs.getCacheKey();
        case VFSType::Std:
            return stdLibVfs.getIdentifier();
        case VFSType::Lute:
            return luteVfs.getIdentifier();
        case VFSType::Batteries:
            return batteriesVfs.getIdentifier();
        }
        return "";
    }

    std::optional<std::string> readSource() const
    {
        std::string identifier = getIdentifier();
        if (identifier.empty())
            return std::nullopt;

        switch (vfsType)
        {
        case VFSType::Std:
            return stdLibVfs.getContents(identifier);
        case VFSType::Lute:
            return luteVfs.getContents(identifier);
        case VFSType::Batteries:
            return batteriesVfs.getContents(identifier);
        default:
            return userlandVfs.getContents(userlandVfs.getAbsoluteFilePath());
        }
    }
};

class LuteTypeCheckContext : public Luau::Require::NavigationContext
{
public:
    LuteTypeCheckContext(MountTable& mountTable, std::string requirerChunkname)
        : vfs(mountTable)
        , requirerChunkname(std::move(requirerChunkname))
    {
    }

    NavigateResult resetToRequirer() override
    {
        return convert(vfs.resetToPath(requirerChunkname));
    }

    NavigateResult jumpToAlias(const std::string& path) override
    {
        return convert(vfs.jumpToAlias(path));
    }

    NavigateResult toParent() override
    {
        return convert(vfs.toParent());
    }

    NavigateResult toChild(const std::string& component) override
    {
        return convert(vfs.toChild(component));
    }

    NavigateResult toAliasOverride(const std::string& aliasUnprefixed) override
    {
        return toBuiltin(aliasUnprefixed, "@" + aliasUnprefixed);
    }

    NavigateResult toAliasFallback(const std::string& aliasUnprefixed) override
    {
        if (vfs.vfsType != LuteTypeCheckVfs::VFSType::Disk)
            return NC::NavigateResult::NotFound;

        AliasFallbackResult result = vfs.userlandVfs.toAliasFallback(aliasUnprefixed);
        if (result.builtin)
            return toBuiltin(result.builtin->alias, result.builtin->path);

        return convert(result.status);
    }

    ConfigStatus getConfigStatus() const override
    {
        if (vfs.vfsType == LuteTypeCheckVfs::VFSType::Disk)
            return convert(vfs.userlandVfs.getConfigStatus());
        return NC::ConfigStatus::Absent;
    }

    ConfigBehavior getConfigBehavior() const override
    {
        return NC::ConfigBehavior::GetConfig;
    }

    std::optional<std::string> getConfig() const override
    {
        if (vfs.vfsType == LuteTypeCheckVfs::VFSType::Disk)
            return vfs.userlandVfs.getConfig();
        return std::nullopt;
    }

    // Enters the builtin library named by `alias`, or returns NotFound if the current requirer can't use it.
    NavigateResult toBuiltin(std::string_view alias, std::string_view path)
    {
        if (alias == "std")
        {
            vfs.vfsType = LuteTypeCheckVfs::VFSType::Std;
            return convert(vfs.stdLibVfs.resetToPath(std::string(path)));
        }

        if (alias == "lute")
        {
            vfs.vfsType = LuteTypeCheckVfs::VFSType::Lute;
            return convert(vfs.luteVfs.resetToPath(std::string(path)));
        }

        // @batteries is internal, so disk modules can't use it.
        if (alias == "batteries" && vfs.vfsType != LuteTypeCheckVfs::VFSType::Disk)
        {
            vfs.vfsType = LuteTypeCheckVfs::VFSType::Batteries;
            return convert(vfs.batteriesVfs.resetToPath(std::string(path)));
        }

        return NC::NavigateResult::NotFound;
    }

    LuteTypeCheckVfs vfs;
    std::string requirerChunkname;
};

// ErrorCapturer
class ErrorCapturer : public Luau::Require::ErrorHandler
{
public:
    void reportError(std::string message) override;
    std::optional<std::string> error = std::nullopt;
};

void ErrorCapturer::reportError(std::string message)
{
    error = message;
}

// Public API
std::optional<std::string> resolveModule(
    MountTable& mountTable,
    std::string requirePath,
    std::string requirerChunkname,
    std::string* error,
    bool* isMounted
)
{
    if (requirerChunkname.empty() || requirerChunkname[0] != '@')
    {
        if (error)
            *error = "requirer chunkname must start with '@'";
        return std::nullopt;
    }

    FileVfsContext context{mountTable, requirerChunkname.substr(1)};
    ErrorCapturer errorCapturer{};

    Luau::Require::Navigator navigator{context, errorCapturer};
    Luau::Require::Navigator::Status status = navigator.navigate(requirePath);

    if (status == Luau::Require::Navigator::Status::ErrorReported)
    {
        if (error && errorCapturer.error)
            *error = *errorCapturer.error;
        return std::nullopt;
    }

    if (isMounted)
        *isMounted = context.vfs.isMounted();

    return context.vfs.getAbsoluteFilePath();
}

std::optional<ResolvedModule> resolveForTypeCheck(MountTable& mountTable, std::string requirePath, std::string requirerChunkname, std::string* error)
{
    if (requirerChunkname.empty() || requirerChunkname[0] != '@')
    {
        if (error)
            *error = "requirer chunkname must start with '@'";
        return std::nullopt;
    }

    LuteTypeCheckContext context{mountTable, requirerChunkname};
    ErrorCapturer errorCapturer{};

    Luau::Require::Navigator navigator{context, errorCapturer};
    Luau::Require::Navigator::Status status = navigator.navigate(requirePath);

    if (status == Luau::Require::Navigator::Status::ErrorReported)
    {
        if (error && errorCapturer.error)
            *error = *errorCapturer.error;
        return std::nullopt;
    }

    std::optional<std::string> source = context.vfs.readSource();
    if (!source)
    {
        if (error)
            *error = "failed to read source for '" + context.vfs.getIdentifier() + "'";
        return std::nullopt;
    }

    ResolvedModule result;
    result.path = context.vfs.getIdentifier();
    result.source = std::move(*source);

    return result;
}

int resolveModule_luau(lua_State* L)
{
    std::string requirePath = luaL_checkstring(L, 1);
    std::string requirerChunkname = luaL_checkstring(L, 2);

    std::string error;
    std::optional<std::string> absolutePath = resolveModule(getRuntime(L)->mounts, requirePath, requirerChunkname, &error);
    if (!absolutePath)
        luaL_error(L, "%s", error.c_str());

    lua_pushlstring(L, absolutePath->c_str(), absolutePath->size());
    return 1;
}
