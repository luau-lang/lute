#include "lute/mountsfile.h"

#include "lute/json.h"

#include "Luau/Config.h"

#include <optional>
#include <string>
#include <string_view>

using Lute::JsonMember;
using Lute::JsonValue;

static std::string toLower(std::string_view str)
{
    std::string result(str);
    for (char& c : result)
    {
        if (c >= 'A' && c <= 'Z')
            c = char(c - 'A' + 'a');
    }
    return result;
}

static void addProblem(MountsFile& file, std::string_view contents, size_t offset, std::string message)
{
    MountsFileProblem problem;
    problem.line = 1;
    problem.column = 1;
    for (size_t i = 0; i < offset && i < contents.size(); i++)
    {
        if (contents[i] == '\n')
        {
            problem.line++;
            problem.column = 1;
        }
        else
        {
            problem.column++;
        }
    }
    problem.message = std::move(message);
    file.problems.push_back(std::move(problem));
}

static void invalidate(MountsFile& file, std::string_view contents, size_t offset, std::string message)
{
    addProblem(file, contents, offset, std::move(message));
    file.isValid = false;
    file.mounts.clear();
    file.aliases.clear();
}

static void readAliases(MountsFile& file, std::string_view contents, const JsonValue& value, MountsAliasMap& aliases)
{
    for (const JsonMember& member : value.object)
    {
        std::string name = toLower(member.key);

        if (name == "mounts")
        {
            addProblem(file, contents, member.offset, "alias 'mounts' is reserved");
            continue;
        }

        if (!Luau::isValidAlias(member.key))
        {
            addProblem(file, contents, member.offset, "invalid alias '" + member.key + "'");
            continue;
        }

        if (aliases.contains(name))
        {
            addProblem(file, contents, member.offset, "duplicate alias '" + member.key + "'");
            aliases[name] = std::nullopt;
            continue;
        }

        if (member.value.kind != JsonValue::Kind::String)
        {
            addProblem(file, contents, member.value.offset, "alias '" + member.key + "' must be a string");
            aliases[name] = std::nullopt;
            continue;
        }

        aliases[name] = member.value.string;
    }
}

static std::optional<std::string> findReferenceProblem(const MountsFile& file, const MountsAliasMap& aliases, std::string_view value)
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

        if (std::optional<std::string> problem = findReferenceProblem(file, aliases, **aliasValue))
        {
            addProblem(file, contents, member.value.offset, "alias '" + member.key + "' " + *problem);
            *aliasValue = std::nullopt;
        }
    }
}

static void readMounts(MountsFile& file, std::string_view contents, const JsonValue& value)
{
    for (const JsonMember& member : value.object)
    {
        std::string key = toLower(member.key);

        if (!Luau::isValidAlias(member.key))
        {
            addProblem(file, contents, member.offset, "invalid mount key '" + member.key + "'");
            continue;
        }

        if (Mount* existing = file.mounts.find(key))
        {
            addProblem(file, contents, member.offset, "duplicate mount key '" + member.key + "'");
            existing->source = std::nullopt;
            continue;
        }

        Mount& mount = file.mounts[key];
        mount.key = member.key;

        if (member.value.kind != JsonValue::Kind::Object)
        {
            addProblem(file, contents, member.value.offset, "mount '" + member.key + "' must be an object");
            continue;
        }

        const JsonValue* source = member.value.find("source");
        if (!source || source->kind != JsonValue::Kind::String)
            addProblem(file, contents, source ? source->offset : member.value.offset, "mount '" + member.key + "' must have a string 'source'");
        else
            mount.source = source->string;

        const JsonValue* aliases = member.value.find("aliases");
        if (!aliases)
            continue;

        if (aliases->kind != JsonValue::Kind::Object)
        {
            addProblem(file, contents, aliases->offset, "'aliases' of mount '" + member.key + "' must be an object");
            mount.source = std::nullopt;
            continue;
        }

        readAliases(file, contents, *aliases, mount.aliases);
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
        invalidate(file, contents, parsed.error().offset, parsed.error().message);
        return file;
    }

    const JsonValue& root = parsed.value();
    if (root.kind != JsonValue::Kind::Object)
    {
        invalidate(file, contents, root.offset, "expected an object");
        return file;
    }

    const JsonValue* mounts = root.find("mounts");
    if (mounts && mounts->kind != JsonValue::Kind::Object)
    {
        invalidate(file, contents, mounts->offset, "'mounts' must be an object");
        return file;
    }

    const JsonValue* aliases = root.find("aliases");
    if (aliases && aliases->kind != JsonValue::Kind::Object)
    {
        invalidate(file, contents, aliases->offset, "'aliases' must be an object");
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
