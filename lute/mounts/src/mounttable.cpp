#include "lute/mounttable.h"

#include "lute/common.h"

#include "Luau/FileUtils.h"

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

    if (std::optional<std::string> contents = readFile(path))
        entry->file = parseMountsFile(*contents);
    else
        // With C++20 this would be emplace_back(1, 1, ...), but C++17 can't construct an aggregate from parentheses,
        // so the temporary is made explicit.
        entry->file.errors.emplace_back(MountsFileError{1, 1, "could not read file"});

    filesByPath[path] = entry;
    filesById[entry->id] = entry;
    return *entry;
}

const LoadedMountsFile* MountTable::findById(size_t id) const
{
    const std::shared_ptr<const LoadedMountsFile>* entry = filesById.find(id);
    return entry ? entry->get() : nullptr;
}
