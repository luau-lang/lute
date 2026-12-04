#pragma once

#include "lute/mountsfile.h"

#include <optional>
#include <string>

static constexpr const char* kMountsFileName = ".mounts.json";

struct LoadedMountsFile
{
    size_t id = 0;
    std::string path;
    std::string directory;
    MountsFile file;
};

const LoadedMountsFile& loadMountsFile(const std::string& mountsFilePath);
const LoadedMountsFile* findMountsFileById(size_t id);

std::optional<std::string> resolveMountSource(const LoadedMountsFile& entry, const Mount& mount);
std::string getMountRoot(std::string source);
bool isInsideMountSource(const LoadedMountsFile& entry, const std::string& path);
