#include "lute/manifestfile.h"

#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#include <windows.h>
#else
#include <fcntl.h>
#include <unistd.h>

#include <sys/stat.h>
#endif

#include <array>
#include <stdexcept>

namespace Lute
{
namespace fs = std::filesystem;

fs::path manifestDiskPath(fs::path path)
{
#ifdef _WIN32
    auto native = path.make_preferred().wstring();
    if (native.rfind(L"\\\\?\\UNC\\", 0) == 0)
        path = L"\\\\" + native.substr(8);
    else if (native.rfind(L"\\\\?\\", 0) == 0)
        path = native.substr(4);
    auto root = path.root_name().wstring();
    bool drive = root.size() == 2 && root[1] == L':';
    bool unc = root.size() > 2 && root.rfind(L"\\\\", 0) == 0 && root != L"\\\\." && root != L"\\\\?";
    if ((!drive && !unc) || !path.is_absolute() || path.relative_path().wstring().find(L':') != std::wstring::npos)
        throw std::runtime_error("manifest requires a filesystem path");
    if (unc)
    {
        auto relative = path.relative_path();
        if (!relative.empty() && (_wcsicmp(relative.begin()->c_str(), L"pipe") == 0 || _wcsicmp(relative.begin()->c_str(), L"mailslot") == 0))
            throw std::runtime_error("manifest requires a filesystem path");
    }
#endif
    return path;
}

ManifestFile::ManifestFile(const fs::path& requested)
{
    auto invalid = [&]
    {
        return std::runtime_error("manifest file must be a regular, non-symlink file: " + requested.u8string());
    };
#ifdef _WIN32
    auto native = manifestDiskPath(requested).wstring();
    native = native.rfind(L"\\\\", 0) == 0 ? L"\\\\?\\UNC\\" + native.substr(2) : L"\\\\?\\" + native;
    DWORD sharing = FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE;
    HANDLE handle = CreateFileW(native.c_str(), GENERIC_READ, sharing, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (handle == INVALID_HANDLE_VALUE)
        throw invalid();
    int fd = _open_osfhandle(reinterpret_cast<intptr_t>(handle), _O_RDONLY | _O_BINARY);
    if (fd == -1)
    {
        CloseHandle(handle);
        throw invalid();
    }
    stream.reset(_fdopen(fd, "rb"));
    if (!stream)
    {
        _close(fd);
        throw invalid();
    }
    BY_HANDLE_FILE_INFORMATION info;
    if (GetFileType(handle) != FILE_TYPE_DISK || !GetFileInformationByHandle(handle, &info) ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)))
        throw invalid();
    DWORD size = GetFinalPathNameByHandleW(handle, nullptr, 0, FILE_NAME_NORMALIZED);
    if (!size)
        throw invalid();
    std::wstring resolved(size, L'\0');
    DWORD length = GetFinalPathNameByHandleW(handle, resolved.data(), size, FILE_NAME_NORMALIZED);
    if (!length || length >= size)
        throw invalid();
    resolved.resize(length);
    openedPath = manifestDiskPath(resolved);
#else
    int fd = open(requested.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY);
    if (fd == -1)
        throw invalid();
    stream.reset(fdopen(fd, "rb"));
    if (!stream)
    {
        close(fd);
        throw invalid();
    }
    struct stat info;
    if (fstat(fd, &info) != 0 || !S_ISREG(info.st_mode))
        throw invalid();
#ifdef __APPLE__
    char resolved[PATH_MAX];
    if (fcntl(fd, F_GETPATH, resolved) == -1)
        throw invalid();
    openedPath = resolved;
#else
    openedPath = fs::read_symlink("/proc/self/fd/" + std::to_string(fd));
#endif
#endif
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
