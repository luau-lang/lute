#include "lute/manifestfile.h"

#include "lute/fileutils.h"
#include "lute/filevfs.h"

#include "Luau/FileUtils.h"
#include "Luau/RequireNavigator.h"
#include "Luau/StringUtils.h"

#include "lua.h"

#ifdef _WIN32
#include <io.h>
#include <windows.h>
#else
#include <unistd.h>

#include <sys/stat.h>
#endif

#include <array>
#include <fcntl.h>
#include <stdexcept>
#include <string_view>
#include <utility>

namespace Lute
{
namespace fs = std::filesystem;

void checkManifestCheckout(const fs::path& path, const fs::path& checkout)
{
    if (checkout.empty())
        return;
    auto relative = path.lexically_normal().lexically_relative(checkout);
    if (relative.empty() || relative.is_absolute() || *relative.begin() == "..")
        throw std::runtime_error("manifest outside checkout: " + path.u8string());
}

static bool isGitHubCheckoutKey(std::string_view key)
{
    constexpr std::string_view marker = "--github-";
    constexpr size_t digestSize = 64;
    constexpr std::string_view hex = "0123456789abcdefABCDEF";
    constexpr size_t hashPairSize = 2 * digestSize + 1;
    if (key.size() < marker.size() + hashPairSize)
        return false;
    auto hashStart = key.size() - hashPairSize;
    auto hashes = key.substr(hashStart);
    return Luau::equalsLower(key.substr(hashStart - marker.size(), marker.size()), marker) && hashes[digestSize] == '@' &&
           hashes.substr(0, digestSize).find_first_not_of(hex) == hashes.npos && hashes.substr(digestSize + 1).find_first_not_of(hex) == hashes.npos;
}

fs::path ManifestFiles::checkoutFor(const fs::path& path, const fs::path& inherited) const
{
    for (auto dir = path.parent_path(); dir.has_relative_path() && dir != inherited; dir = dir.parent_path())
    {
        if (!isGitHubCheckoutKey(dir.filename().u8string()))
            continue;
        std::error_code error;
        if (dir.parent_path() == storeDirectory || fs::equivalent(dir.parent_path(), storeDirectory, error))
            return dir;
        if (error && error != std::errc::no_such_file_or_directory)
            throw fs::filesystem_error("could not identify manifest checkout", dir, error);
    }
    return inherited;
}

fs::path ManifestFiles::localLookupPath(const fs::path& path) const
{
    auto checkout = checkoutFor(path, {});
    if (!checkout.empty())
        return storeDirectory / checkout.filename() / path.lexically_relative(checkout);
    return manifestDiskPath(fs::canonical(path.parent_path())) / path.filename();
}

static std::runtime_error invalidManifestFile(const fs::path& requested)
{
    return std::runtime_error("manifest file must be a regular, non-symlink file: " + requested.u8string());
}

#ifdef _WIN32
static constexpr std::wstring_view uncPrefix = LR"(\\)";
static constexpr std::wstring_view extendedPrefix = LR"(\\?\)";
static constexpr std::wstring_view extendedUncPrefix = LR"(\\?\UNC\)";
#endif

fs::path manifestDiskPath(fs::path path)
{
#ifdef _WIN32
    // Windows can report the same file with an extended-length prefix. Compare ordinary drive and network paths instead.
    std::wstring native = path.make_preferred().native();
    if (native.rfind(extendedUncPrefix, 0) == 0)
        path = native.replace(0, extendedUncPrefix.size(), uncPrefix);
    else if (native.rfind(extendedPrefix, 0) == 0)
        path = native.substr(extendedPrefix.size());

    auto root = path.root_name().wstring();
    bool drive = root.size() == 2 && root[1] == L':';
    bool network = root.size() > uncPrefix.size() && root.rfind(uncPrefix, 0) == 0 && root != LR"(\\.)" && root != LR"(\\?)";
    if (!path.is_absolute() || (!drive && !network))
        throw std::runtime_error("manifest requires a filesystem path");

    auto relative = path.relative_path();
    bool alternateStream = relative.native().find(L':') != std::wstring::npos;
    if (alternateStream)
        throw std::runtime_error("manifest requires a filesystem path");
    if (network && !relative.empty())
    {
        auto share = *relative.begin();
        if (_wcsicmp(share.c_str(), L"pipe") == 0 || _wcsicmp(share.c_str(), L"mailslot") == 0)
            throw std::runtime_error("manifest requires a filesystem path");
    }
#endif
    return path;
}

static FILE* openManifestStream(const fs::path& requested)
{
#ifdef _WIN32
    std::wstring native = manifestDiskPath(requested).native();
    if (native.rfind(uncPrefix, 0) == 0)
        native.replace(0, uncPrefix.size(), extendedUncPrefix);
    else
        native.insert(0, extendedPrefix);

    DWORD sharing = FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE;
    HANDLE handle = CreateFileW(native.c_str(), GENERIC_READ, sharing, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (handle == INVALID_HANDLE_VALUE)
        throw invalidManifestFile(requested);

    // Each successful conversion transfers ownership; neither one reopens the path.
    int fd = _open_osfhandle(reinterpret_cast<intptr_t>(handle), _O_RDONLY | _O_BINARY);
    if (fd == -1)
    {
        CloseHandle(handle);
        throw invalidManifestFile(requested);
    }
    FILE* stream = _fdopen(fd, "rb");
    if (!stream)
    {
        _close(fd);
        throw invalidManifestFile(requested);
    }
#else
    int fd = open(requested.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY);
    if (fd == -1)
        throw invalidManifestFile(requested);

    FILE* stream = fdopen(fd, "rb");
    if (!stream)
    {
        close(fd);
        throw invalidManifestFile(requested);
    }
#endif
    return stream;
}

static fs::path regularFilePath(FILE* stream, const fs::path& requested)
{
#ifdef _WIN32
    HANDLE handle = reinterpret_cast<HANDLE>(_get_osfhandle(_fileno(stream)));
    BY_HANDLE_FILE_INFORMATION info;
    if (GetFileType(handle) != FILE_TYPE_DISK || !GetFileInformationByHandle(handle, &info) ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)))
        throw invalidManifestFile(requested);

    DWORD size = GetFinalPathNameByHandleW(handle, nullptr, 0, FILE_NAME_NORMALIZED);
    if (!size)
        throw invalidManifestFile(requested);
    std::wstring resolved(size, L'\0');
    DWORD length = GetFinalPathNameByHandleW(handle, resolved.data(), size, FILE_NAME_NORMALIZED);
    if (!length || length >= size)
        throw invalidManifestFile(requested);
    resolved.resize(length);
    return manifestDiskPath(resolved);
#else
    int fd = fileno(stream);
    struct stat info;
    if (fstat(fd, &info) != 0 || !S_ISREG(info.st_mode))
        throw invalidManifestFile(requested);

#ifdef __APPLE__
    char resolved[PATH_MAX];
    if (fcntl(fd, F_GETPATH, resolved) == -1)
        throw invalidManifestFile(requested);
    return resolved;
#else
    return fs::read_symlink("/proc/self/fd/" + std::to_string(fd));
#endif
#endif
}

void ManifestFiles::checkTime() const
{
    if (std::chrono::steady_clock::now() >= deadline)
        throw std::runtime_error("manifest exceeded time limit");
}

ManifestFile ManifestFiles::open(const fs::path& path)
{
    checkTime();
    if (!files)
        throw std::runtime_error("manifest import limit exceeded");
    --files;
    return ManifestFile(path);
}

std::string ManifestFiles::read(const ManifestFile& file)
{
    auto contents = file.read(source);
    source -= contents.size();
    return contents;
}

namespace
{

std::optional<ModulePath> manifestModulePath(const fs::path& path, const fs::path& checkout)
{
    checkManifestCheckout(path, checkout);
    auto relative = path.lexically_relative(checkout.empty() ? path.root_path() : checkout);
    return ModulePath::create(
        (checkout.empty() ? path.root_name() : checkout).generic_u8string(), relative == "." ? "" : relative.generic_u8string(), isFile, isDirectory
    );
}

struct ManifestImportError : Luau::Require::ErrorHandler
{
    std::string message;

    void reportError(std::string error) override
    {
        message = std::move(error);
    }
};

class ManifestNavigation : public Luau::Require::NavigationContext
{
    const ModulePath& requirer;
    const fs::path& checkout;
    ManifestFiles& files;
    mutable fs::path configPath;
    unsigned aliases = 0;

    static NavigateResult result(NavigationStatus status)
    {
        if (status == NavigationStatus::Success)
            return NavigateResult::Success;
        if (status == NavigationStatus::Ambiguous)
            return NavigateResult::Ambiguous;
        return NavigateResult::NotFound;
    }

public:
    ModulePath current;
    bool reachedBoundary = false;

    ManifestNavigation(const ModulePath& requirer, const fs::path& checkout, ManifestFiles& files)
        : requirer(requirer)
        , checkout(checkout)
        , files(files)
        , current(requirer)
    {
        luauConfigInit = [this](lua_State* state)
        {
            lua_callbacks(state)->userdata = &this->files;
        };
        luauConfigInterrupt = [](lua_State* state, int gc)
        {
            if (gc < 0 && std::chrono::steady_clock::now() >= static_cast<ManifestFiles*>(lua_callbacks(state)->userdata)->deadline)
                lua_break(state);
        };
    }

    NavigateResult resetToRequirer() override
    {
        current = requirer;
        return NavigateResult::Success;
    }

    NavigateResult toParent() override
    {
        auto status = current.toParent();
        reachedBoundary = status == NavigationStatus::NotFound && !checkout.empty();
        return result(status);
    }

    NavigateResult toChild(const std::string& name) override
    {
        auto component = fs::u8path(name);
        if (name.find('\0') != name.npos || component.filename() != component)
            throw std::runtime_error("invalid manifest import component");
        if (name == "pkg.luau")
        {
            auto explicitName = current;
            auto status = explicitName.toChild(name);
            if (status != NavigationStatus::NotFound)
            {
                current = std::move(explicitName);
                return result(status);
            }
            return result(current.toChild("pkg"));
        }
        return result(current.toChild(name));
    }

    NavigateResult jumpToAlias(const std::string& value) override
    {
        if (value.find('\0') != value.npos)
            throw std::runtime_error("manifest paths must not contain a NUL byte");
        auto expanded = expandHomeDirectory(value);
        if (!expanded)
            return NavigateResult::NotFound;
        auto path = fs::u8path(*expanded).lexically_normal();
        if (!path.is_absolute())
        {
            if (path.has_root_path() || isAbsolutePath(*expanded))
                return NavigateResult::NotFound;
            return result(navigateModulePath(current, normalizePath(*expanded)));
        }
        path = manifestDiskPath(path);
        auto target = manifestModulePath(checkout.empty() ? files.localLookupPath(path) : path, checkout);
        if (!target)
            return NavigateResult::NotFound;
        current = std::move(*target);
        return result(current.getRealPath().status);
    }

    NavigateResult toAliasOverride(const std::string& name) override
    {
        if (name == "std" || name == "lute")
            throw std::runtime_error("manifest require must target pkg.luau");
        if (++aliases > 64)
            throw std::runtime_error("manifest alias limit exceeded");
        return NavigateResult::NotFound;
    }

    ConfigBehavior getConfigBehavior() const override
    {
        return ConfigBehavior::GetConfig;
    }

    ConfigStatus getConfigStatus() const override
    {
        auto directory = fs::u8path(current.getPotentialConfigPath(""));
        checkManifestCheckout(directory, checkout);
        switch (getModuleConfigStatus(current))
        {
        case ::ConfigStatus::Absent:
            return ConfigStatus::Absent;
        case ::ConfigStatus::Ambiguous:
            return ConfigStatus::Ambiguous;
        case ::ConfigStatus::PresentJson:
            configPath = directory / Luau::kConfigName;
            return ConfigStatus::PresentJson;
        case ::ConfigStatus::PresentLuau:
            configPath = directory / Luau::kLuauConfigName;
            return ConfigStatus::PresentLuau;
        }
        return ConfigStatus::Ambiguous;
    }

    std::optional<std::string> getConfig() const override
    {
        return files.read(files.open(configPath));
    }
};

} // namespace

fs::path ManifestFiles::resolveImport(const std::string& spec, const fs::path& requirer, const fs::path& checkout)
{
    if (spec.find('\0') != spec.npos)
        throw std::runtime_error("manifest paths must not contain a NUL byte");
    auto start = manifestModulePath(requirer, checkout);
    if (!start)
        throw std::runtime_error("manifest require: could not locate requiring manifest");
    ManifestNavigation context(*start, checkout, *this);
    auto spelledPath = fs::u8path(spec);
    if (spelledPath.is_absolute())
    {
        if ((spelledPath.filename() != "pkg" && spelledPath.filename() != "pkg.luau") ||
            context.jumpToAlias(spec) != ManifestNavigation::NavigateResult::Success)
            throw std::runtime_error("manifest require must target pkg.luau unambiguously");
    }
    else
    {
        ManifestImportError error;
        Luau::Require::Navigator navigator(context, error);
        if (navigator.navigate(spec) != Luau::Require::Navigator::Status::Success)
            throw std::runtime_error(
                "manifest require: " + error.message + (context.reachedBoundary ? " (manifest outside checkout is not accessible)" : "")
            );
    }
    auto target = context.current.getRealPath();
    if (target.status != NavigationStatus::Success || target.type != ResolvedRealPath::PathType::File ||
        fs::u8path(target.realPath).filename() != "pkg.luau")
        throw std::runtime_error("manifest require must target pkg.luau");
    auto path = manifestDiskPath(fs::u8path(target.realPath));
    checkManifestCheckout(path, checkout);
    return path;
}

ManifestFile::ManifestFile(const fs::path& requested)
    : stream(openManifestStream(requested), fclose)
    , openedPath(regularFilePath(stream.get(), requested))
{
    if (openedPath != requested)
        throw invalidManifestFile(requested);
}

const fs::path& ManifestFile::path() const
{
    return openedPath;
}

std::string ManifestFile::read(size_t limit) const
{
    std::string source;
    std::array<char, 8192> buffer;
    size_t count;
    while ((count = fread(buffer.data(), 1, buffer.size(), stream.get())) != 0)
    {
        if (count > limit - source.size())
            throw std::runtime_error("could not read manifest within source limit: " + openedPath.u8string());
        source.append(buffer.data(), count);
    }
    if (ferror(stream.get()))
        throw std::runtime_error("could not read manifest: " + openedPath.u8string());
    return source;
}

} // namespace Lute
