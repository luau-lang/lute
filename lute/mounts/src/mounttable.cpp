#include "lute/mounttable.h"

#include "Luau/FileUtils.h"

#include <atomic>
#include <memory>
#include <optional>
#include <string>

// Shared by every runtime's table. Entries never move between tables except through inheritFrom, so a unique ID
// is enough to stop one runtime from decoding another runtime's chunkname as the wrong file.
static std::atomic<size_t> nextMountsFileId = 1;

const LoadedMountsFile& MountTable::load(const std::string& mountsFilePath)
{
    std::string path = normalizePath(mountsFilePath);

    if (const std::shared_ptr<const LoadedMountsFile>* existing = filesByPath.find(path))
        return **existing;

    std::shared_ptr<LoadedMountsFile> entry = std::make_shared<LoadedMountsFile>();
    entry->id = nextMountsFileId.fetch_add(1, std::memory_order_relaxed);
    entry->path = path;
    entry->directory = getParentPath(path).value_or("");

    if (std::optional<std::string> contents = readFile(path))
        entry->file = parseMountsFile(*contents);
    else
        entry->file.errors.push_back({1, 1, "could not read file"});

    filesByPath[path] = entry;
    filesById[entry->id] = entry;
    return *entry;
}

const LoadedMountsFile* MountTable::findById(size_t id) const
{
    const std::shared_ptr<const LoadedMountsFile>* entry = filesById.find(id);
    return entry ? entry->get() : nullptr;
}

void MountTable::inheritFrom(const MountTable& parent)
{
    for (const auto& [path, entry] : parent.filesByPath)
    {
        filesByPath[path] = entry;
        filesById[entry->id] = entry;
    }
}
