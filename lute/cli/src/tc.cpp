#include "lute/tc.h"

#include "lute/configresolver.h"
#include "lute/result.h"
#include "lute/tcmoduleresolver.h"

#include "Luau/BuiltinDefinitions.h"
#include "Luau/Error.h"
#include "Luau/FileUtils.h"
#include "Luau/Frontend.h"
#include "Luau/LuauConfig.h"
#include "Luau/VecDeque.h"

#include <algorithm>
#include <condition_variable>
#include <functional>
#include <mutex>
#include <optional>
#include <string_view>
#include <thread>

static int firstLineEndColumn(std::string_view source, unsigned line)
{
    unsigned current = 0;
    size_t start = 0;

    for (size_t i = 0; i <= source.size(); ++i)
    {
        if (i == source.size() || source[i] == '\n')
        {
            if (current == line)
                return int(i - start);

            if (i == source.size())
                break;

            current++;
            start = i + 1;
        }
    }

    return 100;
}

static std::string_view moduleSource(const std::optional<Luau::SourceCode>& sourceCode)
{
    return sourceCode ? std::string_view(sourceCode->source) : std::string_view{};
}

static void report(
    const char* name,
    const Luau::Location& loc,
    const char* type,
    const char* message,
    std::string_view source,
    LuteReporter& reporter
)
{
    // fprintf(stderr, "%s(%d,%d): %s: %s\n", name, loc.begin.line + 1, loc.begin.column + 1, type, message);
    int columnEnd = (loc.begin.line == loc.end.line) ? loc.end.column : firstLineEndColumn(source, loc.begin.line);

    // Use stdout to match luacheck behavior
    reporter.formatOutput("%s:%d:%d-%d: (W0) %s: %s\n", name, loc.begin.line + 1, loc.begin.column + 1, columnEnd, type, message);
}

static void reportError(const Luau::Frontend& frontend, const Luau::TypeError& error, std::string_view source, LuteReporter& reporter)
{
    std::string humanReadableName = frontend.fileResolver->getHumanReadableModuleName(error.moduleName);

    if (const Luau::SyntaxError* syntaxError = Luau::get_if<Luau::SyntaxError>(&error.data))
        report(humanReadableName.c_str(), error.location, "SyntaxError", syntaxError->message.c_str(), source, reporter);
    else
        report(
            humanReadableName.c_str(),
            error.location,
            "TypeError",
            Luau::toString(error, Luau::TypeErrorToStringOptions{frontend.fileResolver}).c_str(),
            source,
            reporter
        );
}

static void reportWarning(const char* name, const Luau::LintWarning& warning, std::string_view source, LuteReporter& reporter)
{
    report(name, warning.location, Luau::LintWarning::getName(warning.code), warning.text.c_str(), source, reporter);
}

static bool reportModuleResult(Luau::Frontend& frontend, const Luau::ModuleName& name, LuteReporter& reporter)
{
    std::optional<Luau::CheckResult> cr = frontend.getCheckResult(name, false);

    if (!cr)
    {
        reporter.formatError("Failed to find result for %s\n", name.c_str());
        return false;
    }

    if (!frontend.getSourceModule(name))
    {
        reporter.formatError("Error opening %s\n", name.c_str());
        return false;
    }

    std::optional<Luau::SourceCode> sourceCode = frontend.fileResolver->readSource(name);
    std::string_view source = moduleSource(sourceCode);

    for (auto& error : cr->errors)
        reportError(frontend, error, source, reporter);

    std::string humanReadableName = frontend.fileResolver->getHumanReadableModuleName(name);
    for (auto& error : cr->lintResult.errors)
        reportWarning(humanReadableName.c_str(), error, source, reporter);
    for (auto& warning : cr->lintResult.warnings)
        reportWarning(humanReadableName.c_str(), warning, source, reporter);

    return cr->errors.empty() && cr->lintResult.errors.empty();
}

static std::string getExtension(const std::string& path)
{
    size_t dot = path.find_last_of(".\\/");

    if (dot == std::string::npos || path[dot] != '.')
        return "";

    return path.substr(dot);
}

std::vector<std::string> processSourceFiles(const std::vector<std::string>& sourceFilesInput)
{
    std::vector<std::string> files;

    for (const auto& path : sourceFilesInput)
    {
        std::string normalized = normalizePath(path);

        if (isDirectory(normalized))
        {
            traverseDirectory(
                normalized,
                [&](const std::string& name)
                {
                    std::string ext = getExtension(name);

                    if (ext == ".lua" || ext == ".luau")
                        files.push_back(name);
                }
            );
        }
        else
        {
            files.push_back(normalized);
        }
    }


    return files;
}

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

static Lute::Result<std::vector<DefinitionEntry>> findDefinitions(const std::optional<std::string>& configPathOverride)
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

    for (auto dir = getCurrentWorkingDirectory(); dir; dir = getParentPath(*dir))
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

        std::string packageName = "@definitions/" + entry.name;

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

static int loadTypeDefinitions(Luau::Frontend& frontend, LuteReporter& reporter, std::optional<std::string> configPathOverride)
{
    auto definitions = findDefinitions(configPathOverride);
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

struct TaskScheduler
{
    explicit TaskScheduler(unsigned int threadCount)
        : threadCount(threadCount)
    {
        for (unsigned int i = 0; i < threadCount; i++)
        {
            workers.emplace_back(
                [this]
                {
                    workerFunction();
                }
            );
        }
    }

    ~TaskScheduler()
    {
        for (unsigned int i = 0; i < threadCount; i++)
            push({});

        for (std::thread& worker : workers)
            worker.join();
    }

    TaskScheduler(const TaskScheduler&) = delete;
    TaskScheduler& operator=(const TaskScheduler&) = delete;

    std::function<void()> pop()
    {
        std::unique_lock guard(mtx);

        cv.wait(
            guard,
            [this]
            {
                return !tasks.empty();
            }
        );

        std::function<void()> task = std::move(tasks.front());
        tasks.pop_front();
        return task;
    }

    void push(std::function<void()> task)
    {
        {
            std::unique_lock guard(mtx);
            tasks.emplace_back(std::move(task));
        }

        cv.notify_one();
    }

    static unsigned int getThreadCount()
    {
        return std::max(std::thread::hardware_concurrency(), 1u);
    }

private:
    void workerFunction()
    {
        while (std::function<void()> task = pop())
            task();
    }

    unsigned int threadCount = 1;
    std::mutex mtx;
    std::condition_variable cv;
    std::vector<std::thread> workers;
    Luau::VecDeque<std::function<void()>> tasks;
};

int typecheck(
    const std::vector<std::string>& sourceFilesInput,
    LuteReporter& reporter,
    std::optional<std::string> configPathOverride,
    std::optional<unsigned int> threadCount
)
{
    std::vector<std::string> sourceFiles = processSourceFiles(sourceFilesInput);

    if (sourceFiles.empty())
    {
        reporter.reportError("Error: lute check expects a file to type check.\n\n");
        return 1;
    }

    Luau::Mode mode = Luau::Mode::Strict;
    std::string basePath = "";

    Luau::FrontendOptions frontendOptions;

    Luau::LuteTypeCheckModuleResolver fileResolver{reporter};
    Luau::LuteConfigResolver configResolver(mode);
    Luau::Frontend frontend(Luau::SolverMode::New, &fileResolver, &configResolver, frontendOptions);

    Luau::registerBuiltinGlobals(frontend, frontend.globals);
    int definitionFailures = loadTypeDefinitions(frontend, reporter, configPathOverride);
    Luau::freeze(frontend.globals.globalTypes);

    if (definitionFailures > 0)
        return 1;

    for (const std::string& path : sourceFiles)
        frontend.queueModuleCheck(path);

    std::vector<Luau::ModuleName> checkedModules;
    try
    {
        TaskScheduler scheduler{threadCount.value_or(std::min(TaskScheduler::getThreadCount(), 8u))};

        checkedModules = frontend.checkQueuedModules(
            std::nullopt,
            [&](std::vector<std::function<void()>> tasks)
            {
                for (auto& task : tasks)
                    scheduler.push(std::move(task));
            }
        );
    }
    catch (const Luau::InternalCompilerError& ice)
    {
        Luau::Location location = ice.location ? *ice.location : Luau::Location();

        std::string moduleName = ice.moduleName ? *ice.moduleName : "<unknown module>";
        std::string humanReadableName = frontend.fileResolver->getHumanReadableModuleName(moduleName);

        Luau::TypeError error(location, moduleName, Luau::InternalError{ice.message});
        std::optional<Luau::SourceCode> sourceCode = frontend.fileResolver->readSource(moduleName);
        report(
            humanReadableName.c_str(),
            location,
            "InternalCompilerError",
            Luau::toString(error, Luau::TypeErrorToStringOptions{frontend.fileResolver}).c_str(),
            moduleSource(sourceCode),
            reporter
        );
        return 1;
    }

    int failed = 0;

    for (const Luau::ModuleName& name : checkedModules)
        failed += !reportModuleResult(frontend, name, reporter);

    if (!configResolver.configErrors.empty())
    {
        failed += int(configResolver.configErrors.size());

        for (const auto& pair : configResolver.configErrors)
            reporter.formatError("%s: %s\n", pair.first.c_str(), pair.second.c_str());
    }

    return failed ? 1 : 0;
}
