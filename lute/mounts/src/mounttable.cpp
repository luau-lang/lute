#include "lute/mounttable.h"

#include "lute/common.h"

#include "Luau/FileUtils.h"

#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <utility>

MountTable::MountTable(std::shared_ptr<RuntimeSharedState> sharedState)
    : sharedState(std::move(sharedState))
{
    LUTE_ASSERT(this->sharedState);
}

const LoadedMountsFile& MountTable::load(std::string_view mountsFilePath)
{
    std::string path = normalizePath(mountsFilePath);

    if (const std::shared_ptr<const LoadedMountsFile>* existing = filesByPath.find(path))
        return **existing;

    std::shared_ptr<LoadedMountsFile> entry = std::make_shared<LoadedMountsFile>();
    entry->id = sharedState->nextMountsFileId.fetch_add(1, std::memory_order_relaxed);
    entry->path = path;
    entry->directory = getParentPath(path).value_or("");

    // A folder with both files is broken, so neither one can quietly win.
    std::string jsonPath = joinPaths(entry->directory, kMountsFileName);
    std::string luauPath = joinPaths(entry->directory, kMountsLuauFileName);
    bool isLuau = path == luauPath;
    if (isFile(jsonPath) && isFile(luauPath))
        entry->file.errors.emplace_back(1, 1, std::string("both ") + kMountsFileName + " and " + kMountsLuauFileName + " exist");
    else if (std::optional<std::string> contents = readFile(path))
        entry->file = isLuau ? parseMountsLuau(*contents) : parseMountsFile(*contents);
    else
        entry->file.errors.emplace_back(1, 1, "could not read file");

    filesByPath[path] = entry;
    filesById[entry->id] = entry;
    return *entry;
}

std::vector<const LoadedMountsFile*> MountTable::loadedFiles() const
{
    std::vector<const LoadedMountsFile*> files;
    for (const auto& [_, entry] : filesById)
        files.push_back(entry.get());

    std::sort(
        files.begin(),
        files.end(),
        [](const LoadedMountsFile* a, const LoadedMountsFile* b)
        {
            return a->id < b->id;
        }
    );
    return files;
}

const LoadedMountsFile* MountTable::findById(size_t id) const
{
    const std::shared_ptr<const LoadedMountsFile>* entry = filesById.find(id);
    return entry ? entry->get() : nullptr;
}
