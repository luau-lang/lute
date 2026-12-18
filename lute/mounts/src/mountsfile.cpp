#include "lute/mountsfile.h"

#include "lute/json.h"

#include "Luau/Config.h"

#include <optional>
#include <string>
#include <string_view>

using Lute::JsonMember;
using Lute::JsonValue;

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

static void addError(MountsFile& file, std::string_view contents, size_t offset, std::string message)
{
    size_t line = 1;
    size_t column = 1;
    for (size_t i = 0; i < offset && i < contents.size(); i++)
    {
        if (contents[i] == '\n')
        {
            line++;
            column = 1;
        }
        else
        {
            column++;
        }
    }
    file.errors.emplace_back(line, column, std::move(message));
}

static void readAliases(MountsFile& file, std::string_view contents, const JsonValue& value, MountsAliasMap& aliases)
{
    for (const JsonMember& member : value.object)
    {
        std::string name = toLower(member.key);

        if (name == "mounts")
        {
            addError(file, contents, member.offset, "alias 'mounts' is reserved");
            continue;
        }

        if (!Luau::isValidAlias(member.key))
        {
            addError(file, contents, member.offset, "invalid alias '" + member.key + "'");
            continue;
        }

        if (aliases.contains(name))
        {
            addError(file, contents, member.offset, "duplicate alias '" + member.key + "'");
            aliases[name] = std::nullopt;
            continue;
        }

        if (member.value.kind != JsonValue::Kind::String)
        {
            addError(file, contents, member.value.offset, "alias '" + member.key + "' must be a string");
            aliases[name] = std::nullopt;
            continue;
        }

        aliases[name] = member.value.string;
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

static void checkAliasReferences(MountsFile& file, std::string_view contents, const JsonValue& value, MountsAliasMap& aliases)
{
    for (const JsonMember& member : value.object)
    {
        std::optional<std::string>* aliasValue = aliases.find(toLower(member.key));
        if (!aliasValue || !*aliasValue || member.value.kind != JsonValue::Kind::String)
            continue;

        if (std::optional<std::string> error = findReferenceError(file, aliases, **aliasValue))
        {
            addError(file, contents, member.value.offset, "alias '" + member.key + "' " + *error);
            *aliasValue = std::nullopt;
        }
    }
}

static bool endsWith(std::string_view str, std::string_view suffix)
{
    return str.size() >= suffix.size() && str.compare(str.size() - suffix.size(), suffix.size(), suffix) == 0;
}

// An allowed target is one or more segments joined by '/', such as "collections/deck". It is a require
// path, so the last segment can't name a file extension.
static bool isValidAllowedTarget(std::string_view target)
{
    size_t start = 0;
    while (true)
    {
        size_t slash = target.find('/', start);
        std::string_view segment = target.substr(start, slash == std::string_view::npos ? std::string_view::npos : slash - start);
        if (segment.empty() || segment == "." || segment == "..")
            return false;

        if (slash == std::string_view::npos)
        {
            std::string last = toLower(segment);
            return !endsWith(last, ".luau") && !endsWith(last, ".lua");
        }

        start = slash + 1;
    }
}

static bool readAllowedTargets(MountsFile& file, std::string_view contents, const JsonMember& member, const JsonValue& value, Mount& mount)
{
    if (value.kind != JsonValue::Kind::Array)
    {
        addError(file, contents, value.offset, "'allowedTargets' of mount '" + member.key + "' must be an array");
        return false;
    }

    AllowedTargets allowedTargets;
    bool valid = true;
    for (const JsonValue& element : value.array)
    {
        if (element.kind != JsonValue::Kind::String || !isValidAllowedTarget(element.string))
        {
            std::string problem =
                element.kind == JsonValue::Kind::String ? "has invalid target '" + element.string + "'" : "has a target that isn't a string";
            addError(file, contents, element.offset, "'allowedTargets' of mount '" + member.key + "' " + problem);
            valid = false;
            continue;
        }

        std::string target = toLower(element.string);
        allowedTargets.targets.insert(target);
        for (size_t slash = target.find('/'); slash != std::string::npos; slash = target.find('/', slash + 1))
            allowedTargets.passable.insert(target.substr(0, slash));
        allowedTargets.passable.insert(target);
    }

    if (valid)
        mount.allowedTargets = std::move(allowedTargets);

    return valid;
}

static Mount readMount(MountsFile& file, std::string_view contents, const JsonMember& member)
{
    Mount mount;
    mount.key = member.key;

    if (member.value.kind != JsonValue::Kind::Object)
    {
        addError(file, contents, member.value.offset, "mount '" + member.key + "' must be an object");
        return mount;
    }

    const JsonValue* source = member.value.find("source");
    if (!source || source->kind != JsonValue::Kind::String)
        addError(file, contents, source ? source->offset : member.value.offset, "mount '" + member.key + "' must have a string 'source'");
    else
        mount.source = source->string;

    // An invalid list makes the mount unusable, so that a mistake never exposes more than intended.
    if (const JsonValue* allowedTargets = member.value.find("allowedTargets"))
    {
        if (!readAllowedTargets(file, contents, member, *allowedTargets, mount))
            mount.source = std::nullopt;
    }

    const JsonValue* aliases = member.value.find("aliases");
    if (!aliases)
        return mount;

    if (aliases->kind != JsonValue::Kind::Object)
    {
        addError(file, contents, aliases->offset, "'aliases' of mount '" + member.key + "' must be an object");
        mount.source = std::nullopt;
        return mount;
    }

    readAliases(file, contents, *aliases, mount.aliases);
    return mount;
}

static void readMounts(MountsFile& file, std::string_view contents, const JsonValue& value)
{
    for (const JsonMember& member : value.object)
    {
        std::string key = toLower(member.key);

        if (!Luau::isValidAlias(member.key))
        {
            addError(file, contents, member.offset, "invalid mount key '" + member.key + "'");
            continue;
        }

        if (Mount* existing = file.mounts.find(key))
        {
            addError(file, contents, member.offset, "duplicate mount key '" + member.key + "'");
            existing->source = std::nullopt;
            continue;
        }

        file.mounts[key] = readMount(file, contents, member);
    }

    Luau::DenseHashSet<std::string> checked;
    for (const JsonMember& member : value.object)
    {
        std::string key = toLower(member.key);
        Mount* mount = file.mounts.find(key);
        if (!mount || checked.contains(key))
            continue;

        checked.insert(key);
        if (const JsonValue* aliases = member.value.find("aliases"); aliases && aliases->kind == JsonValue::Kind::Object)
            checkAliasReferences(file, contents, *aliases, mount->aliases);
    }
}

MountsFile parseMountsFile(std::string_view contents)
{
    MountsFile file;

    Lute::Result<JsonValue, Lute::JsonError> parsed = Lute::parseJson(contents);
    if (!parsed.ok())
    {
        addError(file, contents, parsed.error().offset, parsed.error().message);
        return file;
    }

    const JsonValue& root = parsed.value();
    if (root.kind != JsonValue::Kind::Object)
    {
        addError(file, contents, root.offset, "expected an object");
        return file;
    }

    const JsonValue* mounts = root.find("mounts");
    if (mounts && mounts->kind != JsonValue::Kind::Object)
    {
        addError(file, contents, mounts->offset, "'mounts' must be an object");
        return file;
    }

    const JsonValue* aliases = root.find("aliases");
    if (aliases && aliases->kind != JsonValue::Kind::Object)
    {
        addError(file, contents, aliases->offset, "'aliases' must be an object");
        return file;
    }

    if (mounts)
        readMounts(file, contents, *mounts);

    if (aliases)
    {
        readAliases(file, contents, *aliases, file.aliases);
        checkAliasReferences(file, contents, *aliases, file.aliases);
    }

    return file;
}
