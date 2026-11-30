#pragma once

#include "lute/mountsfile.h"

#include <optional>
#include <string>

static constexpr const char* kMountsFileName = ".mounts.json";

struct MountsEntry
{
    size_t id = 0;
    std::string path;
    std::string directory;
    MountsFile file;
};

const MountsEntry& getMountsEntry(const std::string& mountsFilePath);
const MountsEntry* getMountsEntryById(size_t id);

std::optional<std::string> resolveMountSource(const MountsEntry& entry, const Mount& mount);
std::string getMountRoot(std::string source);
bool isInsideMountSource(const MountsEntry& entry, const std::string& path);
