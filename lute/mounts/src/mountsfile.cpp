#include "lute/mountsfile.h"

#include "Luau/Common.h"
#include "Luau/Config.h"
#include "Luau/LuauConfig.h"

#include "lua.h"
#include "lualib.h"

#include <algorithm>
#include <chrono>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

struct StringTableEntry
{
    const std::string* key;
    const Luau::ConfigValue* value;
};

struct MountsConfigTimer
{
    std::chrono::steady_clock::time_point startTime;
    std::optional<std::chrono::steady_clock::duration> timeoutDuration;

    void start(int timeoutMs)
    {
        startTime = std::chrono::steady_clock::now();
        if (timeoutMs < 0)
            timeoutDuration = std::nullopt;
        else
            timeoutDuration = std::chrono::milliseconds(timeoutMs);
    }

    bool isFinished() const
    {
        if (!timeoutDuration)
            return false;
        return (std::chrono::steady_clock::now() - startTime) >= *timeoutDuration;
    }
};

std::string toLower(std::string_view str)
{
    std::string result(str);
    for (char& c : result)
    {
        if (c >= 'A' && c <= 'Z')
            c = char(c - 'A' + 'a');
    }
    return result;
}

static std::vector<StringTableEntry> getSortedStringEntries(const Luau::ConfigTable& table, bool* hasNonStringKey = nullptr)
{
    std::vector<StringTableEntry> entries;
    for (const auto& [k, v] : table)
    {
        if (const std::string* key = k.get_if<std::string>())
            entries.push_back({key, &v});
        else if (hasNonStringKey)
            *hasNonStringKey = true;
    }

    std::sort(
        entries.begin(),
        entries.end(),
        [](const StringTableEntry& a, const StringTableEntry& b)
        {
            return *a.key < *b.key;
        }
    );
    return entries;
}

static void readAliases(MountsFile& file, const Luau::ConfigTable& table, MountsAliasMap& aliases)
{
    bool hasNonStringKey = false;
    std::vector<StringTableEntry> entries = getSortedStringEntries(table, &hasNonStringKey);
    if (hasNonStringKey)
        file.errors.emplace_back("alias keys must be strings");

    for (const StringTableEntry& entry : entries)
    {
        const std::string& key = *entry.key;
        std::string name = toLower(key);

        if (name == "mounts")
        {
            file.errors.emplace_back("alias 'mounts' is reserved");
            continue;
        }

        if (!Luau::isValidAlias(key))
        {
            file.errors.emplace_back("invalid alias '" + key + "'");
            continue;
        }

        if (aliases.contains(name))
        {
            file.errors.emplace_back("duplicate alias '" + key + "'");
            aliases[name] = std::nullopt;
            continue;
        }

        const std::string* value = entry.value->get_if<std::string>();
        if (!value)
        {
            file.errors.emplace_back("alias '" + key + "' must be a string");
            aliases[name] = std::nullopt;
            continue;
        }

        aliases[name] = *value;
    }
}

static std::optional<std::string> findReferenceError(const MountsFile& file, const MountsAliasMap& aliases, std::string_view value)
{
    if (value.empty() || value[0] != '@')
        return std::nullopt;

    std::string_view path = value.substr(1);
    size_t slash = path.find('/');
    std::string target = toLower(path.substr(0, slash));

    if (target == "self")
        return "cannot refer to '@self'";

    if (target == "std" || target == "lute")
        return std::nullopt;

    if (target == "mounts")
    {
        if (slash == std::string_view::npos)
            return "must name a mount after '@mounts/'";

        std::string_view key = path.substr(slash + 1);
        key = key.substr(0, key.find('/'));
        if (!file.mounts.contains(toLower(key)))
            return "refers to unknown mount '" + std::string(key) + "'";

        return std::nullopt;
    }

    if (!aliases.contains(target))
        return "refers to unknown alias '" + target + "'";

    return std::nullopt;
}

static void checkAliasReferences(MountsFile& file, const Luau::ConfigTable& table, MountsAliasMap& aliases)
{
    for (const StringTableEntry& entry : getSortedStringEntries(table))
    {
        std::optional<std::string>* aliasValue = aliases.find(toLower(*entry.key));
        if (!aliasValue || !*aliasValue || !entry.value->get_if<std::string>())
            continue;

        if (std::optional<std::string> error = findReferenceError(file, aliases, **aliasValue))
        {
            file.errors.emplace_back("alias '" + *entry.key + "' " + *error);
            *aliasValue = std::nullopt;
        }
    }
}

static Mount readMount(MountsFile& file, const std::string& key, const Luau::ConfigValue& value)
{
    Mount mount;
    mount.key = key;

    const Luau::ConfigTable* table = value.get_if<Luau::ConfigTable>();
    if (!table)
    {
        file.errors.emplace_back("mount '" + key + "' must be a table");
        return mount;
    }

    const Luau::ConfigValue* sourceValue = table->find("source");
    const std::string* source = sourceValue ? sourceValue->get_if<std::string>() : nullptr;
    if (!source)
        file.errors.emplace_back("mount '" + key + "' must have a string 'source'");
    else
        mount.source = *source;

    const Luau::ConfigValue* aliasesValue = table->find("aliases");
    if (!aliasesValue)
        return mount;

    const Luau::ConfigTable* aliases = aliasesValue->get_if<Luau::ConfigTable>();
    if (!aliases)
    {
        file.errors.emplace_back("'aliases' of mount '" + key + "' must be a table");
        mount.source = std::nullopt;
        return mount;
    }

    readAliases(file, *aliases, mount.aliases);
    return mount;
}

static void readMounts(MountsFile& file, const Luau::ConfigTable& table)
{
    bool hasNonStringKey = false;
    std::vector<StringTableEntry> entries = getSortedStringEntries(table, &hasNonStringKey);
    if (hasNonStringKey)
        file.errors.emplace_back("mount keys must be strings");

    for (const StringTableEntry& entry : entries)
    {
        const std::string& rawKey = *entry.key;
        std::string key = toLower(rawKey);

        if (!Luau::isValidAlias(rawKey))
        {
            file.errors.emplace_back("invalid mount key '" + rawKey + "'");
            continue;
        }

        if (Mount* existing = file.mounts.find(key))
        {
            file.errors.emplace_back("duplicate mount key '" + rawKey + "'");
            existing->source = std::nullopt;
            continue;
        }

        file.mounts[key] = readMount(file, rawKey, *entry.value);
    }

    Luau::DenseHashSet<std::string> checked;
    for (const StringTableEntry& entry : entries)
    {
        std::string key = toLower(*entry.key);
        Mount* mount = file.mounts.find(key);
        if (!mount || checked.contains(key))
            continue;

        checked.insert(key);
        if (const Luau::ConfigTable* mountTable = entry.value->get_if<Luau::ConfigTable>())
        {
            if (const Luau::ConfigValue* aliasesValue = mountTable->find("aliases"))
            {
                if (const Luau::ConfigTable* aliases = aliasesValue->get_if<Luau::ConfigTable>())
                    checkAliasReferences(file, *aliases, mount->aliases);
            }
        }
    }
}

MountsFile parseMountsFile(std::string_view contents, int timeoutMs)
{
    MountsFile file;

    MountsConfigTimer timer;
    Luau::InterruptCallbacks callbacks;
    callbacks.initCallback = [&timer, timeoutMs](lua_State* L)
    {
        timer.start(timeoutMs);
        lua_setthreaddata(L, &timer);
    };
    callbacks.interruptCallback = [](lua_State* L, int gc)
    {
        if (gc >= 0)
            return;

        MountsConfigTimer* timer = static_cast<MountsConfigTimer*>(lua_getthreaddata(lua_mainthread(L)));
        LUAU_ASSERT(timer);
        if (timer->isFinished())
            luaL_errorL(L, "configuration execution timed out");
    };

    std::string extractError;
    std::optional<Luau::ConfigTable> parsed = Luau::extractConfig(std::string(contents), callbacks, &extractError);
    if (!parsed)
    {
        file.errors.push_back(std::move(extractError));
        return file;
    }

    const Luau::ConfigTable& root = *parsed;
    for (const auto& [k, _] : root)
    {
        if (!k.get_if<std::string>())
        {
            file.errors.emplace_back("configuration keys must be strings");
            return file;
        }
    }

    const Luau::ConfigTable* mounts = nullptr;
    if (const Luau::ConfigValue* mountsValue = root.find("mounts"))
    {
        mounts = mountsValue->get_if<Luau::ConfigTable>();
        if (!mounts)
        {
            file.errors.emplace_back("'mounts' must be a table");
            return file;
        }
    }

    const Luau::ConfigTable* aliases = nullptr;
    if (const Luau::ConfigValue* aliasesValue = root.find("aliases"))
    {
        aliases = aliasesValue->get_if<Luau::ConfigTable>();
        if (!aliases)
        {
            file.errors.emplace_back("'aliases' must be a table");
            return file;
        }
    }

    if (mounts)
        readMounts(file, *mounts);

    if (aliases)
    {
        readAliases(file, *aliases, file.aliases);
        checkAliasReferences(file, *aliases, file.aliases);
    }

    return file;
}
