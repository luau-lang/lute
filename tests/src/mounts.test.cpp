#include "lute/climain.h"
#include "lute/staticrequires.h"
#include "lute/tc.h"
#include "lute/userlandvfs.h"

#include "Luau/FileUtils.h"

#include <string>
#include <vector>

#include "doctest.h"
#include "lutefixture.h"
#include "luteprojectroot.h"

static std::string getMountsFixture(const std::string& path)
{
    return joinPaths(getLuteProjectRootAbsolute(), "tests/src/mounts/" + path);
}

static int runMountsFixture(LuteFixture& fixture, const std::string& path, std::vector<std::string> args = {})
{
    std::string executable = "lute";
    std::string script = getMountsFixture(path);

    std::vector<char*> argv = {executable.data(), script.data()};
    for (std::string& arg : args)
        argv.push_back(arg.data());

    return cliMain(int(argv.size()), argv.data(), fixture.getReporter());
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_runtime_scenarios")
{
    for (const char* scenario : {
             "toplevel",
             "sharedInstance",
             "separateInstance",
             "mountAliases",
             "parentWithinMount",
             "parentStopsAtMountRoot",
             "topLevelAliasesInvisibleInMounts",
             "diskPathIsNotMount",
             "mountsAliasUndefined",
             "caseInsensitiveAliases",
             "aliasChains",
             "configWinsInsideMount",
             "configSearchStopsAtMountRoot",
             "aliasReentersAbsoluteHierarchy",
             "builtinAlias",
             "singleFileMount",
             "mountRootInit",
             "missingSource",
             "configAboveMountsFileIsHidden",
             "childVm",
             "resolveModule",
         })
    {
        CAPTURE(scenario);
        CHECK_EQ(runMountsFixture(*this, "project/main.luau", {scenario}), 0);
    }
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_config_above_is_visible_without_mounts_file")
{
    CHECK_EQ(runMountsFixture(*this, "nomounts/main.luau"), 0);
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_broken_file_only_breaks_alias_lookup")
{
    CHECK_EQ(runMountsFixture(*this, "broken/main.luau"), 0);
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_malformed_entries_error_when_navigated_into")
{
    CHECK_EQ(runMountsFixture(*this, "malformed/main.luau"), 0);
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_discovery_follows_config_discovery")
{
    CHECK_EQ(runMountsFixture(*this, "initcase/init.luau"), 0);
    CHECK_EQ(runMountsFixture(*this, "initcase/main.luau"), 0);
}

TEST_CASE("mounts_reject_absolute_alias_paths_inside_mounts")
{
    std::string sharedModule = getMountsFixture("project/shared/init.luau");

    UserlandVfs disk;
    REQUIRE_EQ(disk.resetToPath(getMountsFixture("project/main.luau")), NavigationStatus::Success);
    CHECK_EQ(disk.jumpToAlias(sharedModule), NavigationStatus::Success);

    UserlandVfs mounted;
    REQUIRE_EQ(mounted.resetToPath(getMountsFixture("project/main.luau")), NavigationStatus::Success);
    REQUIRE_EQ(mounted.toAliasFallback("database").status, NavigationStatus::Success);
    REQUIRE(mounted.isMounted());
    CHECK_EQ(mounted.jumpToAlias(sharedModule), NavigationStatus::NotFound);
    CHECK_EQ(mounted.jumpToAlias("~"), NavigationStatus::NotFound);
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_typecheck")
{
    CHECK_EQ(typecheck({getMountsFixture("check/main.luau")}, getReporter()), 0);
    CHECK_EQ(typecheck({getMountsFixture("checkerror/typeerror.luau")}, getReporter()), 1);
    CHECK_EQ(typecheck({getMountsFixture("check")}, getReporter()), 0);
    CHECK_EQ(typecheck({getMountsFixture("malformed/main.luau")}, getReporter()), 1);
    CHECK_EQ(typecheck({getMountsFixture("broken/main.luau")}, getReporter()), 1);
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_compile_is_not_supported")
{
    StaticRequireTracer tracer{getReporter()};
    CHECK_FALSE(tracer.trace(getMountsFixture("check/main.luau")));
}

TEST_CASE("mounts_resolve_sources_against_the_mounts_file")
{
    LoadedMountsFile entry;
    entry.directory = "/projects/app";

    Mount mount;
    mount.source = "./store/../vendor/lib";
    CHECK_EQ(resolveMountSource(entry, mount), "/projects/app/vendor/lib");

    mount.source = "/opt/lib";
    CHECK_EQ(resolveMountSource(entry, mount), "/opt/lib");

    mount.source = "~/store/lib";
    CHECK_EQ(resolveMountSource(entry, mount), normalizePath(*expandHomeDirectory("~/store/lib")));

    mount.source = std::nullopt;
    CHECK_FALSE(resolveMountSource(entry, mount));
}
