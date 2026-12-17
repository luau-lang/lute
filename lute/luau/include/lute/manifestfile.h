#pragma once

#include <cstdio>
#include <filesystem>
#include <memory>
#include <string>

namespace Lute
{

std::filesystem::path manifestDiskPath(std::filesystem::path path);

class ManifestFile
{
public:
    explicit ManifestFile(const std::filesystem::path& requested);
    const std::filesystem::path& path() const;
    std::string read(size_t limit) const;

private:
    std::unique_ptr<FILE, decltype(&fclose)> stream{nullptr, fclose};
    std::filesystem::path openedPath;
};

} // namespace Lute
