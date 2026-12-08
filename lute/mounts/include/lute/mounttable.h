#pragma once

#include "lute/mountsfile.h"

#include "Luau/DenseHash.h"

#include <memory>
#include <string>
#include <string_view>

static constexpr const char* kMountsFileName = ".mounts.json";

struct LoadedMountsFile
{
    size_t id = 0;
    std::string path;
    std::string directory;
    MountsFile file;
};

// The .mounts.json files one runtime has loaded, keyed by path and by the ID that mounted chunknames carry.
// Each runtime owns its own table and only touches it from the thread running that runtime. IDs come from one
// process-wide counter, so an ID never names two different files, even across tables.
class MountTable
{
public:
    // Parses the file on first use. Later calls return the same entry, so its ID stays stable.
    const LoadedMountsFile& load(std::string_view mountsFilePath);
    const LoadedMountsFile* findById(size_t id) const;

    // Gives a child runtime the parent's entries, so chunknames passed from parent to child keep resolving.
    void inheritFrom(const MountTable& parent);

private:
    Luau::DenseHashMap<std::string, std::shared_ptr<const LoadedMountsFile>> filesByPath;
    Luau::DenseHashMap<size_t, std::shared_ptr<const LoadedMountsFile>> filesById;
};
