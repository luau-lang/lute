#include "lute/stdlibvfs.h"

#include "lute/stdlib.h"

#include <string>
#include <string_view>
#include <vector>

constexpr std::string_view kStdPrefix = "@std/";

static std::vector<MemoryVfsFile> stdLibFiles()
{
    std::vector<MemoryVfsFile> files;
    for (const StdLibFile& file : getStdLibFiles())
    {
        std::string_view path = file.path;
        if (path.rfind(kStdPrefix, 0) == 0)
            path.remove_prefix(kStdPrefix.size());
        files.push_back({std::string(path), std::string(file.contents), MEMORY_FILE_SOURCE});
    }
    return files;
}

StdLibVfs::StdLibVfs()
    : MemoryVfs(std::string(kStdPrefix), stdLibFiles())
{
}
