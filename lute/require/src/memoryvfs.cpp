#include "lute/memoryvfs.h"

#include "lute/common.h"

#include "Luau/Require.h"
#include "Luau/RequireMemory.h"

#include <string>
#include <utility>

struct MemoryVfs::State
{
    std::string prefix;
    std::vector<MemoryVfsFile> files;
    std::vector<luarequire_MemoryFile> memoryFiles;
    luarequire_MemorySource* source = nullptr;
    luarequire_Configuration config = {};

    ~State()
    {
        luarequire_freememorysource(source);
    }
};

namespace
{

NavigationStatus convert(luarequire_NavigateResult result)
{
    if (result == NAVIGATE_SUCCESS)
        return NavigationStatus::Success;
    if (result == NAVIGATE_AMBIGUOUS)
        return NavigationStatus::Ambiguous;
    return NavigationStatus::NotFound;
}

ConfigStatus convert(luarequire_ConfigStatus status)
{
    switch (status)
    {
    case CONFIG_AMBIGUOUS:
        return ConfigStatus::Ambiguous;
    case CONFIG_PRESENT_JSON:
        return ConfigStatus::PresentJson;
    case CONFIG_PRESENT_LUAU:
        return ConfigStatus::PresentLuau;
    case CONFIG_ABSENT:
        break;
    }
    return ConfigStatus::Absent;
}

template<typename Write>
std::optional<std::string> readString(Write write)
{
    std::string buffer(256, '\0');
    size_t size = 0;
    luarequire_WriteResult result = write(buffer.data(), buffer.size(), &size);
    if (result == WRITE_BUFFER_TOO_SMALL)
    {
        buffer.resize(size);
        result = write(buffer.data(), buffer.size(), &size);
    }
    if (result != WRITE_SUCCESS)
        return std::nullopt;
    buffer.resize(size - 1);
    return buffer;
}

} // namespace

MemoryVfs::MemoryVfs(std::string prefix, std::vector<MemoryVfsFile> files)
    : state(std::make_shared<State>())
{
    state->prefix = std::move(prefix);
    state->files = std::move(files);
    for (const MemoryVfsFile& file : state->files)
        state->memoryFiles.push_back({file.path.c_str(), file.contents.data(), file.contents.size(), file.kind, nullptr});

    luarequire_MemoryOptions options = {};
    options.chunkname_prefix = state->prefix.c_str();
    state->source = luarequire_newmemorysource(state->memoryFiles.data(), state->memoryFiles.size(), &options);
    LUTE_ASSERT(state->source);
    luarequire_memoryconfiginit(&state->config);
}

NavigationStatus MemoryVfs::resetToPath(const std::string& path)
{
    std::string chunkname = path;
    if (chunkname + "/" == state->prefix)
        chunkname = state->prefix;
    else if (chunkname.size() > 1 && chunkname[0] == '~' && (chunkname[1] == '/' || chunkname[1] == '\\'))
        chunkname = state->prefix + chunkname.substr(2);

    if (chunkname.rfind(state->prefix, 0) != 0)
        return NavigationStatus::NotFound;

    return convert(state->config.reset(nullptr, state->source, chunkname.c_str()));
}

NavigationStatus MemoryVfs::toParent()
{
    return convert(state->config.to_parent(nullptr, state->source));
}

NavigationStatus MemoryVfs::toChild(const std::string& name)
{
    return convert(state->config.to_child(nullptr, state->source, name.c_str()));
}

bool MemoryVfs::isModulePresent() const
{
    return state->config.is_module_present(nullptr, state->source);
}

std::string MemoryVfs::getIdentifier() const
{
    std::optional<std::string> identifier = readString(
        [this](char* buffer, size_t size, size_t* sizeOut)
        {
            return state->config.get_chunkname(nullptr, state->source, buffer, size, sizeOut);
        }
    );
    LUTE_ASSERT(identifier);
    return *identifier;
}

std::optional<std::string> MemoryVfs::getContents(const std::string& path) const
{
    std::string lookup = path.rfind(state->prefix, 0) == 0 ? path.substr(state->prefix.size()) : path;
    const luarequire_MemoryFile* file = luarequire_findmemoryfile(state->source, lookup.c_str());
    if (!file)
        return std::nullopt;
    return std::string(file->contents, file->size);
}

ConfigStatus MemoryVfs::getConfigStatus() const
{
    return convert(state->config.get_config_status(nullptr, state->source));
}

std::optional<std::string> MemoryVfs::getConfig() const
{
    return readString(
        [this](char* buffer, size_t size, size_t* sizeOut)
        {
            return state->config.get_config(nullptr, state->source, buffer, size, sizeOut);
        }
    );
}
