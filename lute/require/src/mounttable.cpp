#include "lute/mounttable.h"

#include "lute/filevfs.h"

#include "Luau/DenseHash.h"
#include "Luau/FileUtils.h"

#include <array>
#include <memory>
#include <mutex>
#include <string_view>
#include <vector>

struct MountTable
{
    std::mutex mutex;
    std::vector<std::unique_ptr<MountsEntry>> entries;
    Luau::DenseHashMap<std::string, size_t> idsByPath;
};

static MountTable& getMountTable()
{
    static MountTable table;
    return table;
}

const MountsEntry& getMountsEntry(const std::string& mountsFilePath)
{
    std::string path = normalizePath(mountsFilePath);

    MountTable& table = getMountTable();
    std::lock_guard<std::mutex> lock(table.mutex);

    if (const size_t* id = table.idsByPath.find(path))
        return *table.entries[*id - 1];

    std::unique_ptr<MountsEntry> entry = std::make_unique<MountsEntry>();
    entry->id = table.entries.size() + 1;
    entry->path = path;
    entry->directory = getParentPath(path).value_or("");

    if (std::optional<std::string> contents = readFile(path))
    {
        entry->file = parseMountsFile(*contents);
    }
    else
    {
        entry->file.isValid = false;
        entry->file.problems.push_back({1, 1, "could not read file"});
    }

    table.idsByPath[path] = entry->id;
    table.entries.push_back(std::move(entry));
    return *table.entries.back();
}

const MountsEntry* getMountsEntryById(size_t id)
{
    MountTable& table = getMountTable();
    std::lock_guard<std::mutex> lock(table.mutex);

    if (id == 0 || id > table.entries.size())
        return nullptr;

    return table.entries[id - 1].get();
}

std::optional<std::string> resolveMountSource(const MountsEntry& entry, const Mount& mount)
{
    if (!mount.source)
        return std::nullopt;

    std::optional<std::string> source = expandHomeDirectory(*mount.source);
    if (!source)
        return std::nullopt;

    if (!isAbsolutePath(*source))
        source = joinPaths(entry.directory, *source);

    return normalizePath(*source);
}

std::string getMountRoot(std::string source)
{
    static constexpr std::array<std::string_view, 4> kSuffixes = {"/init.luau", "/init.lua", ".luau", ".lua"};

    for (std::string_view suffix : kSuffixes)
    {
        if (source.size() > suffix.size() && source.compare(source.size() - suffix.size(), suffix.size(), suffix) == 0)
        {
            source.resize(source.size() - suffix.size());
            break;
        }
    }

    return source;
}

bool isInsideMountSource(const MountsEntry& entry, const std::string& path)
{
    std::string normalizedPath = normalizePath(path);

    for (const auto& [_, mount] : entry.file.mounts)
    {
        std::optional<std::string> source = resolveMountSource(entry, mount);
        if (!source)
            continue;

        std::string root = getMountRoot(*source);
        if (normalizedPath.rfind(root + "/", 0) == 0 || getMountRoot(normalizedPath) == root)
            return true;
    }

    return false;
}
