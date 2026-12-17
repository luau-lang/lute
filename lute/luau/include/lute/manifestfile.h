#pragma once

#include <chrono>
#include <cstdio>
#include <filesystem>
#include <memory>
#include <string>

namespace Lute
{

std::filesystem::path manifestDiskPath(std::filesystem::path path);
void checkManifestCheckout(const std::filesystem::path& path, const std::filesystem::path& checkout);

class ManifestFile;

struct ManifestFiles
{
    static constexpr size_t maxSourceBytes = 1024 * 1024;
    size_t source = maxSourceBytes;
    unsigned files = 64;
    std::chrono::steady_clock::time_point deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);

    std::filesystem::path storeDirectory;
    void checkTime() const;
    ManifestFile open(const std::filesystem::path& path);
    std::string read(const ManifestFile& file);
    std::filesystem::path checkoutFor(const std::filesystem::path& path, const std::filesystem::path& inherited) const;
    std::filesystem::path localLookupPath(const std::filesystem::path& path) const;
    std::filesystem::path resolveImport(const std::string& spec, const std::filesystem::path& requirer, const std::filesystem::path& checkout);
};

class ManifestFile
{
public:
    explicit ManifestFile(const std::filesystem::path& requested);
    const std::filesystem::path& path() const;
    std::string read(size_t limit) const;

private:
    std::unique_ptr<FILE, int (*)(FILE*)> stream{nullptr, fclose};
    std::filesystem::path openedPath;
};

} // namespace Lute
