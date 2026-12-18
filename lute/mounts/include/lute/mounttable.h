#pragma once

#include "lute/mountsfile.h"
#include "lute/runtimesharedstate.h"

#include "Luau/DenseHash.h"

#include <memory>
#include <string>
#include <string_view>
#include <vector>

static constexpr const char* kMountsFileName = ".mounts.json";
static constexpr const char* kMountsLuauFileName = ".mounts.luau";

struct LoadedMountsFile
{
    size_t id = 0;
    std::string path;
    std::string directory;
    MountsFile file;
};

// The .mounts.json and .mounts.luau files one runtime has loaded, keyed by path and by the ID that mounted chunknames carry.
// Each runtime owns its own table and only touches it from the thread running that runtime. IDs come from the
// process-wide RuntimeSharedState, so an ID never names two different files, even across tables.
//
// Copying a table shares its entries with the copy. A child runtime starts from a copy of its parent's table, so
// chunknames passed from parent to child keep resolving.
class MountTable
{
public:
    explicit MountTable(std::shared_ptr<RuntimeSharedState> sharedState);
    MountTable() = delete;

    // Parses the file on first use. Later calls return the same entry, so its ID stays stable.
    const LoadedMountsFile& load(std::string_view mountsFilePath);
    const LoadedMountsFile* findById(size_t id) const;
    // Every file this table has loaded, in the order it loaded them.
    std::vector<const LoadedMountsFile*> loadedFiles() const;

private:
    std::shared_ptr<RuntimeSharedState> sharedState;
    Luau::DenseHashMap<std::string, std::shared_ptr<const LoadedMountsFile>> filesByPath;
    Luau::DenseHashMap<size_t, std::shared_ptr<const LoadedMountsFile>> filesById;
};
