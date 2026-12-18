#include "lute/climain.h"
#include "lute/mountsource.h"
#include "lute/mounttable.h"
#include "lute/staticrequires.h"
#include "lute/tc.h"
#include "lute/userlandvfs.h"

#include "Luau/FileUtils.h"

#include <string>
#include <vector>

#include "doctest.h"
#include "lutefixture.h"
#include "luteprojectroot.h"

static std::string getMountsFixture(std::string_view path)
{
    return joinPaths(joinPaths(getLuteProjectRootAbsolute(), "tests/src/mounts"), path);
}

static int runMountsFixture(LuteFixture& fixture, std::string_view path, std::vector<std::string> args = {})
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

TEST_CASE_FIXTURE(LuteFixture, "mounts_allowed_targets_limit_requires_from_outside")
{
    CHECK_EQ(runMountsFixture(*this, "access/main.luau"), 0);
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_luau_file_works_like_the_json_file")
{
    CHECK_EQ(runMountsFixture(*this, "luau/main.luau"), 0);
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_folder_with_both_files_is_broken")
{
    CHECK_EQ(runMountsFixture(*this, "both/main.luau"), 0);
}

TEST_CASE_FIXTURE(LuteFixture, "mounts_discovery_follows_config_discovery")
{
    CHECK_EQ(runMountsFixture(*this, "initcase/init.luau"), 0);
    CHECK_EQ(runMountsFixture(*this, "initcase/main.luau"), 0);
}

TEST_CASE("mounts_reject_absolute_alias_paths_inside_mounts")
{
    std::string sharedModule = getMountsFixture("project/shared/init.luau");

    MountTable mounts{RuntimeSharedState::get()};
    UserlandVfs disk{mounts};
    REQUIRE_EQ(disk.resetToPath(getMountsFixture("project/main.luau")), NavigationStatus::Success);
    CHECK_EQ(disk.jumpToAlias(sharedModule), NavigationStatus::Success);

    UserlandVfs mounted{mounts};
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
    CHECK_EQ(typecheck({getMountsFixture("access/checkallowed.luau")}, getReporter()), 0);
    CHECK_EQ(typecheck({getMountsFixture("access/checkblocked.luau")}, getReporter()), 1);
    CHECK_EQ(typecheck({getMountsFixture("luau/main.luau")}, getReporter()), 0);
    CHECK_EQ(typecheck({getMountsFixture("luauerror/main.luau")}, getReporter()), 1);
    CHECK_EQ(typecheck({getMountsFixture("both/main.luau")}, getReporter()), 1);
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

TEST_CASE("mounts_tables_share_inherited_entries_and_never_reuse_ids")
{
    MountTable parent{RuntimeSharedState::get()};
    const LoadedMountsFile& project = parent.load(getMountsFixture("project/.mounts.json"));
    CHECK_EQ(&parent.load(getMountsFixture("project/.mounts.json")), &project);

    MountTable child = parent;
    CHECK_EQ(child.findById(project.id), &project);
    CHECK_EQ(&child.load(getMountsFixture("project/.mounts.json")), &project);

    const LoadedMountsFile& loadedByChild = child.load(getMountsFixture("broken/.mounts.json"));
    const LoadedMountsFile& loadedByParent = parent.load(getMountsFixture("initcase/.mounts.json"));
    CHECK_NE(loadedByChild.id, loadedByParent.id);
    CHECK_FALSE(parent.findById(loadedByChild.id));
    CHECK_FALSE(child.findById(loadedByParent.id));
}

TEST_CASE("mounts_alias_paths_walk_within_the_mount_root")
{
    MountTable mounts{RuntimeSharedState::get()};

    UserlandVfs inside{mounts};
    REQUIRE_EQ(inside.resetToPath(getMountsFixture("project/main.luau")), NavigationStatus::Success);
    REQUIRE_EQ(inside.toAliasFallback("MySQLRoot").status, NavigationStatus::Success);
    CHECK(inside.isMounted());
    CHECK_EQ(inside.toChild("src"), NavigationStatus::Success);

    UserlandVfs above{mounts};
    REQUIRE_EQ(above.resetToPath(getMountsFixture("project/main.luau")), NavigationStatus::Success);
    CHECK_EQ(above.toAliasFallback("AboveRoot").status, NavigationStatus::NotFound);
}

TEST_CASE("mounts_parse_identifier_with_a_path")
{
    std::optional<MountIdentifier> identifier = parseMountIdentifier("(12) MySQL/src/init");
    REQUIRE(identifier);
    CHECK_EQ(identifier->id, 12);
    CHECK_EQ(std::string(identifier->key), "MySQL");
    REQUIRE(identifier->path);
    CHECK_EQ(std::string(*identifier->path), "src/init");
}

TEST_CASE("mounts_parse_identifier_without_a_path")
{
    std::optional<MountIdentifier> identifier = parseMountIdentifier("(3) Json");
    REQUIRE(identifier);
    CHECK_EQ(identifier->id, 3);
    CHECK_EQ(std::string(identifier->key), "Json");
    CHECK_FALSE(identifier->path);
}

TEST_CASE("mounts_parse_identifier_keeps_an_empty_path_after_a_slash")
{
    std::optional<MountIdentifier> identifier = parseMountIdentifier("(3) Root/");
    REQUIRE(identifier);
    CHECK_EQ(std::string(identifier->key), "Root");
    REQUIRE(identifier->path);
    CHECK_EQ(std::string(*identifier->path), "");
}

TEST_CASE("mounts_parse_identifier_rejects_malformed_identifiers")
{
    CHECK_FALSE(parseMountIdentifier(""));
    CHECK_FALSE(parseMountIdentifier("/projects/app/main"));
    CHECK_FALSE(parseMountIdentifier("1) MySQL/src"));
    CHECK_FALSE(parseMountIdentifier("() MySQL/src"));
    CHECK_FALSE(parseMountIdentifier("(1a) MySQL/src"));
    CHECK_FALSE(parseMountIdentifier("(-1) MySQL/src"));
    CHECK_FALSE(parseMountIdentifier("(1)MySQL/src"));
    CHECK_FALSE(parseMountIdentifier("(1 MySQL/src"));
    CHECK_FALSE(parseMountIdentifier("(1) "));
    CHECK_FALSE(parseMountIdentifier("(1) /src"));
}
