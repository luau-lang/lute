#include "lute/typedefinitions.h"

#include "lute/result.h"

#include "Luau/Error.h"
#include "Luau/FileUtils.h"
#include "Luau/Frontend.h"
#include "Luau/LuauConfig.h"

struct DefinitionEntry
{
    std::string name;
    std::string path;

    DefinitionEntry(std::string name, std::string path)
        : name(std::move(name))
        , path(std::move(path))
    {
    }
};

static Lute::Result<std::vector<DefinitionEntry>> extractDefinitionEntries(const Luau::ConfigTable& configTable, const std::string& configDir)
{
    using Result = Lute::Result<std::vector<DefinitionEntry>>;

    auto* luteValue = configTable.find("lute");
    if (!luteValue)
        return Result::success({});

    auto* luteTable = luteValue->get_if<Luau::ConfigTable>();
    if (!luteTable)
        return Result::failure("configuration value for key \"lute\" must be a table");

    auto* checkValue = luteTable->find("check");
    if (!checkValue)
        return Result::success({});

    auto* checkTable = checkValue->get_if<Luau::ConfigTable>();
    if (!checkTable)
        return Result::failure("configuration value for key \"lute.check\" must be a table");

    auto* defsValue = checkTable->find("definitions");
    if (!defsValue)
        return Result::success({});

    auto* defsTable = defsValue->get_if<Luau::ConfigTable>();
    if (!defsTable)
        return Result::failure("configuration value for key \"lute.check.definitions\" must be a table");

    std::vector<DefinitionEntry> entries;

    for (const auto& [k, v] : *defsTable)
    {
        const std::string* key = k.get_if<std::string>();
        if (!key)
            return Result::failure("configuration keys in \"lute.check.definitions\" must be strings");

        const std::string* value = v.get_if<std::string>();
        if (!value)
            return Result::failure("configuration values in \"lute.check.definitions\" must be strings (file paths)");

        entries.emplace_back(*key, normalizePath(joinPaths(configDir, *value)));
    }

    return Result::success(std::move(entries));
}

static Lute::Result<std::vector<DefinitionEntry>> findDefinitions(
    const std::optional<std::string>& configPathOverride,
    const std::optional<std::string>& searchDirectory
)
{
    using Result = Lute::Result<std::vector<DefinitionEntry>>;

    if (configPathOverride)
    {
        std::optional<std::string> contents = readFile(*configPathOverride);
        if (!contents)
            return Result::success({});

        std::string parseError;
        std::optional<Luau::ConfigTable> configTable = Luau::extractConfig(*contents, {}, &parseError);
        if (!configTable)
            return Result::failure(std::move(parseError));

        std::optional<std::string> configDir = getParentPath(*configPathOverride);
        return extractDefinitionEntries(*configTable, configDir.value_or(""));
    }

    for (auto dir = searchDirectory ? searchDirectory : getCurrentWorkingDirectory(); dir; dir = getParentPath(*dir))
    {
        std::string candidate = joinPaths(*dir, Luau::kLuauConfigName);
        if (!isFile(candidate))
            continue;

        std::optional<std::string> contents = readFile(candidate);
        if (!contents)
            continue;

        std::string parseError;
        std::optional<Luau::ConfigTable> configTable = Luau::extractConfig(*contents, {}, &parseError);
        if (!configTable)
            return Result::failure(std::move(parseError));

        auto result = extractDefinitionEntries(*configTable, *dir);
        if (!result.ok())
            return Result::failure(result.error());
        if (!result.value().empty())
            return result;
    }
    return Result::success({});
}

static int loadDefinitions(const std::vector<DefinitionEntry>& entries, Luau::Frontend& frontend, LuteReporter& reporter)
{
    int failures = 0;

    for (const DefinitionEntry& entry : entries)
    {
        if (!isFile(entry.path))
        {
            reporter.formatError("Error: Definition file not found: %s\n", entry.path.c_str());
            failures++;
            continue;
        }

        std::optional<std::string> source = readFile(entry.path);
        if (!source)
        {
            reporter.formatError("Error: Failed to read definition file: %s\n", entry.path.c_str());
            failures++;
            continue;
        }

        // Retain the real filename so editor navigation can open declarations.
        std::string packageName = entry.path;

        Luau::LoadDefinitionFileResult result =
            frontend.loadDefinitionFile(frontend.globals, frontend.globals.globalScope, *source, packageName, false);

        if (!result.success)
        {
            reporter.formatError("Error: Failed to load definition file: %s\n", entry.path.c_str());

            for (const auto& parseError : result.parseResult.errors)
            {
                reporter.formatError(
                    "  %s:%d:%d: %s\n",
                    entry.path.c_str(),
                    parseError.getLocation().begin.line + 1,
                    parseError.getLocation().begin.column + 1,
                    parseError.getMessage().c_str()
                );
            }

            if (result.module)
            {
                for (const auto& error : result.module->errors)
                {
                    reporter.formatError(
                        "  %s:%d:%d: %s\n",
                        entry.path.c_str(),
                        error.location.begin.line + 1,
                        error.location.begin.column + 1,
                        Luau::toString(error).c_str()
                    );
                }
            }

            failures++;
        }
    }

    return failures;
}

int loadTypeDefinitions(
    Luau::Frontend& frontend,
    LuteReporter& reporter,
    std::optional<std::string> configPathOverride,
    std::optional<std::string> searchDirectory
)
{
    auto definitions = findDefinitions(configPathOverride, searchDirectory);
    if (!definitions.ok())
    {
        reporter.formatError("%s\n", definitions.error().c_str());
        return 1;
    }

    const std::vector<DefinitionEntry>& entries = definitions.value();
    if (!entries.empty())
    {
        if (int defFailures = loadDefinitions(entries, frontend, reporter); defFailures > 0)
            return 1;
    }

    return 0;
}
