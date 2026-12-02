#include "lute/bundlevfs.h"

#include <string>
#include <vector>

static std::vector<MemoryVfsFile> bundleFiles(
    const Luau::DenseHashMap<std::string, std::string>& luauConfigFiles,
    const Luau::DenseHashMap<std::string, std::string>& bundleMap
)
{
    std::vector<MemoryVfsFile> files;
    for (const auto& [path, bytecode] : bundleMap)
        files.push_back({path, bytecode, MEMORY_FILE_BYTECODE});
    for (const auto& [path, config] : luauConfigFiles)
        files.push_back({path, config, MEMORY_FILE_CONFIG});
    return files;
}

BundleVfs::BundleVfs(Luau::DenseHashMap<std::string, std::string> luauConfigFiles, Luau::DenseHashMap<std::string, std::string> bundleMap)
    : MemoryVfs("@bundle/", bundleFiles(luauConfigFiles, bundleMap))
{
}
