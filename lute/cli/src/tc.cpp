#include "lute/tc.h"

#include "lute/configresolver.h"
#include "lute/mountsource.h"
#include "lute/mounttable.h"
#include "lute/result.h"
#include "lute/tcmoduleresolver.h"
#include "lute/userlandvfs.h"

#include "Luau/BuiltinDefinitions.h"
#include "Luau/ConfigResolver.h"
#include "Luau/Error.h"
#include "Luau/FileUtils.h"
#include "Luau/Frontend.h"
#include "Luau/LuauConfig.h"
#include "Luau/VecDeque.h"

#include <algorithm>
#include <condition_variable>
#include <functional>
#include <mutex>
#include <thread>

static void report(const char* name, const Luau::Location& loc, const char* type, const char* message, LuteReporter& reporter)
{
    // fprintf(stderr, "%s(%d,%d): %s: %s\n", name, loc.begin.line + 1, loc.begin.column + 1, type, message);
    int columnEnd = (loc.begin.line == loc.end.line) ? loc.end.column : 100;

    // Use stdout to match luacheck behavior
    reporter.formatOutput("%s:%d:%d-%d: (W0) %s: %s\n", name, loc.begin.line + 1, loc.begin.column + 1, columnEnd, type, message);
}

static void reportError(const Luau::Frontend& frontend, const Luau::TypeError& error, LuteReporter& reporter)
{
    std::string humanReadableName = frontend.fileResolver->getHumanReadableModuleName(error.moduleName);

    if (const Luau::SyntaxError* syntaxError = Luau::get_if<Luau::SyntaxError>(&error.data))
        report(humanReadableName.c_str(), error.location, "SyntaxError", syntaxError->message.c_str(), reporter);
    else
        report(
            humanReadableName.c_str(),
            error.location,
            "TypeError",
            Luau::toString(error, Luau::TypeErrorToStringOptions{frontend.fileResolver}).c_str(),
            reporter
        );
}

static void reportWarning(const char* name, const Luau::LintWarning& warning, LuteReporter& reporter)
{
    report(name, warning.location, Luau::LintWarning::getName(warning.code), warning.text.c_str(), reporter);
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

    for (auto& error : cr->errors)
        reportError(frontend, error, reporter);

    std::string humanReadableName = frontend.fileResolver->getHumanReadableModuleName(name);
    for (auto& error : cr->lintResult.errors)
        reportWarning(humanReadableName.c_str(), error, reporter);
    for (auto& warning : cr->lintResult.warnings)
        reportWarning(humanReadableName.c_str(), warning, reporter);

    return cr->errors.empty() && cr->lintResult.errors.empty();
}

static std::string getExtension(const std::string& path)
{
    size_t dot = path.find_last_of(".\\/");

    if (dot == std::string::npos || path[dot] != '.')
        return "";

    return path.substr(dot);
}

static bool isMountSourceFile(MountTable& mountTable, std::string_view path)
{
    UserlandVfs vfs{mountTable};
    if (vfs.resetToPath(std::string(path)) != NavigationStatus::Success)
        return false;

    const LoadedMountsFile* entry = vfs.getMountsFile();
    return entry && isInsideMountSource(*entry, vfs.getAbsoluteFilePath());
}

std::vector<std::string> processSourceFiles(MountTable& mountTable, const std::vector<std::string>& sourceFilesInput)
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

                    if ((ext == ".lua" || ext == ".luau") && !isMountSourceFile(mountTable, name))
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

// The schema of .mounts.luau, which matches .mounts.json. Lute's own checks still catch what a type can't say,
// such as allowedTargets syntax and keys that differ only in case.
//
// The type checker doesn't yet check a table literal inside an optional field, so a nested typo such as `sorce` is
// only caught by Lute's own checks. Making the fields required would catch it, but would also reject valid files
// that build an optional field in a helper.
static constexpr const char* kMountsLuauPrelude = "type MountAliases = { [string]: string } "
                                                  "type Mount = { source: string, aliases: MountAliases?, allowedTargets: { string }? } "
                                                  "type MountsFile = { mounts: { [string]: Mount }?, aliases: MountAliases? } "
                                                  "local function mountsFile(): MountsFile ";

struct MountsLuauFileResolver : Luau::FileResolver
{
    std::string name;
    std::string source;

    std::optional<Luau::SourceCode> readSource(const Luau::ModuleName& requested) override
    {
        if (requested != name)
            return std::nullopt;

        return Luau::SourceCode{source, Luau::SourceCode::Module};
    }
};

// Type checks the table a .mounts.luau file returns, without the file needing an annotation. The file's code becomes
// the body of a function whose return type is the mounts schema. The prelude shares the file's first line, so every
// line number stays the same.
static int checkMountsLuauTypes(const std::string& path, LuteReporter& reporter)
{
    std::optional<std::string> contents = readFile(path);
    if (!contents)
        return 0;

    MountsLuauFileResolver fileResolver;
    fileResolver.name = path;
    fileResolver.source = std::string(kMountsLuauPrelude) + *contents + "\nend\nreturn mountsFile()\n";

    Luau::NullConfigResolver configResolver;
    configResolver.defaultConfig.mode = Luau::Mode::Strict;

    Luau::Frontend frontend(Luau::SolverMode::New, &fileResolver, &configResolver, Luau::FrontendOptions{});
    Luau::registerBuiltinGlobals(frontend, frontend.globals);
    Luau::freeze(frontend.globals.globalTypes);

    Luau::CheckResult result = frontend.check(path);
    unsigned int preludeLength = unsigned(std::char_traits<char>::length(kMountsLuauPrelude));
    int failures = 0;
    for (Luau::TypeError error : result.errors)
    {

        for (Luau::Position* position : {&error.location.begin, &error.location.end})
        {
            if (position->line == 0)
                position->column = position->column >= preludeLength ? position->column - preludeLength : 0;
        }

        reportError(frontend, error, reporter);
        failures++;
    }

    return failures;
}

int typecheck(
    const std::vector<std::string>& sourceFilesInput,
    LuteReporter& reporter,
    std::optional<std::string> configPathOverride,
    std::optional<unsigned int> threadCount
)
{
    MountTable mountTable{RuntimeSharedState::get()};
    std::vector<std::string> sourceFiles = processSourceFiles(mountTable, sourceFilesInput);

    if (sourceFiles.empty())
    {
        reporter.reportError("Error: lute check expects a file to type check.\n\n");
        return 1;
    }

    Luau::Mode mode = Luau::Mode::Strict;
    std::string basePath = "";

    Luau::FrontendOptions frontendOptions;

    Luau::LuteTypeCheckModuleResolver fileResolver{reporter, mountTable};
    Luau::LuteConfigResolver configResolver(mode, mountTable);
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
        report(
            humanReadableName.c_str(),
            location,
            "InternalCompilerError",
            Luau::toString(error, Luau::TypeErrorToStringOptions{frontend.fileResolver}).c_str(),
            reporter
        );
        return 1;
    }

    int failed = 0;

    for (const Luau::ModuleName& name : checkedModules)
        failed += !reportModuleResult(frontend, name, reporter);

    for (const LoadedMountsFile* entry : mountTable.loadedFiles())
    {
        // A folder with both files is already an error, so its .mounts.luau isn't checked.
        bool isLuau = entry->path == joinPaths(entry->directory, kMountsLuauFileName);
        if (isLuau && !isFile(joinPaths(entry->directory, kMountsFileName)))
            failed += checkMountsLuauTypes(entry->path, reporter);
    }

    if (!configResolver.configErrors.empty())
    {
        failed += int(configResolver.configErrors.size());

        for (const auto& pair : configResolver.configErrors)
            reporter.formatError("%s: %s\n", pair.first.c_str(), pair.second.c_str());
    }

    return failed ? 1 : 0;
}
