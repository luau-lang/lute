#include "lute/manifestfile.h"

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

namespace Lute
{
namespace fs = std::filesystem;

static std::runtime_error invalidManifestFile(const fs::path& requested)
{
    return std::runtime_error("manifest file must be a regular, non-symlink file: " + requested.u8string());
}

#ifdef _WIN32
static constexpr std::wstring_view uncPrefix = LR"(\\)";
static constexpr std::wstring_view extendedPrefix = LR"(\\?\)";
static constexpr std::wstring_view extendedUncPrefix = LR"(\\?\UNC\)";

fs::path manifestDiskPath(fs::path path)
{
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
    return path;
}

static FILE* openManifestStream(const fs::path& requested)
{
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
    return stream;
}

static fs::path regularFilePath(FILE* stream, const fs::path& requested)
{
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
}
#else
fs::path manifestDiskPath(fs::path path)
{
    return path;
}

static FILE* openManifestStream(const fs::path& requested)
{
    int fd = open(requested.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY);
    if (fd == -1)
        throw invalidManifestFile(requested);

    FILE* stream = fdopen(fd, "rb");
    if (!stream)
    {
        close(fd);
        throw invalidManifestFile(requested);
    }
    return stream;
}

static fs::path regularFilePath(FILE* stream, const fs::path& requested)
{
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
}
#endif

ManifestFile::ManifestFile(const fs::path& requested)
    : stream(openManifestStream(requested), fclose)
    , openedPath(regularFilePath(stream.get(), requested))
{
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
