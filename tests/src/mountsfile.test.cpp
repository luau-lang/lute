#include "lute/mountsfile.h"

#include <string>

#include "doctest.h"

TEST_CASE("mountsfile_parses_mounts_and_aliases")
{
    MountsFile file = parseMountsFile(R"({
        "mounts": {
            "MySQL-1": { "source": "./store/MySQL", "aliases": { "OpenSSL": "@mounts/OpenSSL/lib" } },
            "OpenSSL": { "source": "./store/OpenSSL" }
        },
        "aliases": { "Database": "@mounts/MySQL-1/src", "Db": "@Database" }
    })");

    CHECK(file.errors.empty());

    const Mount* mysql = file.mounts.find("mysql-1");
    REQUIRE(mysql);
    CHECK_EQ(mysql->key, "MySQL-1");
    CHECK_EQ(mysql->source, "./store/MySQL");
    CHECK_EQ(*mysql->aliases.find("openssl"), "@mounts/OpenSSL/lib");

    CHECK_EQ(*file.aliases.find("database"), "@mounts/MySQL-1/src");
    CHECK_EQ(*file.aliases.find("db"), "@Database");
}

TEST_CASE("mountsfile_treats_invalid_json_as_a_broken_file")
{
    for (const char* contents : {"{ // comment\n }", R"({ "aliases": { "a": "./a", } })"})
    {
        CAPTURE(contents);
        MountsFile file = parseMountsFile(contents);
        CHECK_EQ(file.errors.size(), 1);
        CHECK(file.mounts.empty());
        CHECK(file.aliases.empty());
    }
}

TEST_CASE("mountsfile_reports_error_locations")
{
    MountsFile file = parseMountsFile("{\n    \"aliases\": {\n        \"a\": \"./a\",\n    }\n}");

    REQUIRE_EQ(file.errors.size(), 1);
    CHECK_EQ(file.errors[0].line, 4);
    CHECK_EQ(file.errors[0].column, 5);
}

TEST_CASE("mountsfile_accepts_any_json_values_and_ignores_unknown_fields")
{
    MountsFile file = parseMountsFile(R"({
        "version": 1.5e3,
        "mounts": { "A": { "source": "./a", "integrity": null, "tags": [true, false, -0.25] } }
    })");

    CHECK(file.errors.empty());
    CHECK_EQ(file.mounts.find("a")->source, "./a");
}

TEST_CASE("mountsfile_rejects_wrongly_shaped_files")
{
    for (const char* contents : {"[]", R"({ "mounts": [] })", R"({ "aliases": "./a" })"})
    {
        CAPTURE(contents);
        MountsFile file = parseMountsFile(contents);
        CHECK_EQ(file.errors.size(), 1);
        CHECK(file.mounts.empty());
        CHECK(file.aliases.empty());
    }
}

TEST_CASE("mountsfile_breaks_only_malformed_entries")
{
    MountsFile file = parseMountsFile(R"({
        "mounts": {
            "Good": { "source": "./good" },
            "Bad/Key": { "source": "./bad" },
            "NumberSource": { "source": 5 },
            "NotAnObject": "./x",
            "BadAliases": { "source": "./x", "aliases": [] }
        },
        "aliases": { "Good": "@mounts/Good", "Number": 5 }
    })");

    CHECK_EQ(file.errors.size(), 5);
    CHECK_EQ(file.mounts.find("good")->source, "./good");
    CHECK_FALSE(file.mounts.contains("bad/key"));
    CHECK_FALSE(file.mounts.find("numbersource")->source);
    CHECK_FALSE(file.mounts.find("notanobject")->source);
    CHECK_FALSE(file.mounts.find("badaliases")->source);
    CHECK_EQ(*file.aliases.find("good"), "@mounts/Good");
    CHECK_FALSE(*file.aliases.find("number"));
}

TEST_CASE("mountsfile_treats_case_insensitive_duplicates_as_errors")
{
    MountsFile file = parseMountsFile(R"({
        "mounts": { "MySQL": { "source": "./a" }, "mysql": { "source": "./b" } },
        "aliases": { "Db": "./a", "DB": "./b" }
    })");

    CHECK_EQ(file.errors.size(), 2);
    CHECK_FALSE(file.mounts.find("mysql")->source);
    CHECK_EQ(file.mounts.find("mysql")->key, "MySQL");
    CHECK_FALSE(*file.aliases.find("db"));
}

TEST_CASE("mountsfile_broken_entries_still_catch_later_duplicates")
{
    MountsFile file = parseMountsFile(R"({
        "mounts": { "A": "./a", "a": { "source": "./b" } },
        "aliases": { "B": 5, "b": "./b" }
    })");

    REQUIRE_EQ(file.errors.size(), 4);
    CHECK_EQ(file.errors[1].message, "duplicate mount key 'a'");
    CHECK_EQ(file.errors[3].message, "duplicate alias 'b'");
    CHECK_FALSE(file.mounts.find("a")->source);
    CHECK_FALSE(*file.aliases.find("b"));
}

TEST_CASE("mountsfile_reports_each_broken_alias_once")
{
    MountsFile file = parseMountsFile(R"({
        "mounts": { "A": { "source": "./a", "aliases": { "Number": 5, "Chain": "@Number/x" } } },
        "aliases": { "Number": 5, "Chain": "@Number/x" }
    })");

    REQUIRE_EQ(file.errors.size(), 2);
    CHECK_EQ(file.errors[0].message, "alias 'Number' must be a string");
    CHECK_EQ(file.errors[1].message, "alias 'Number' must be a string");
    CHECK_EQ(*file.aliases.find("chain"), "@Number/x");
    CHECK_EQ(*file.mounts.find("a")->aliases.find("chain"), "@Number/x");
}

TEST_CASE("mountsfile_validates_alias_references")
{
    MountsFile file = parseMountsFile(R"({
        "mounts": { "A": { "source": "./a", "aliases": { "Self": "@self/x", "Fs": "@std/fs", "Top": "@Database" } } },
        "aliases": {
            "mounts": "./reserved",
            "Database": "@mounts/A",
            "Missing": "@mounts/B",
            "Bare": "@mounts",
            "Unknown": "@Nowhere/x",
            "Chain": "@Database/src",
            "Vm": "@lute/vm",
            "Absolute": "/usr/lib",
            "Home": "~/lib"
        }
    })");

    CHECK_EQ(file.errors.size(), 6);
    CHECK_FALSE(file.aliases.contains("mounts"));
    CHECK_FALSE(*file.aliases.find("missing"));
    CHECK_FALSE(*file.aliases.find("bare"));
    CHECK_FALSE(*file.aliases.find("unknown"));
    CHECK_EQ(*file.aliases.find("chain"), "@Database/src");
    CHECK_EQ(*file.aliases.find("vm"), "@lute/vm");
    CHECK_EQ(*file.aliases.find("absolute"), "/usr/lib");
    CHECK_EQ(*file.aliases.find("home"), "~/lib");

    const Mount* mount = file.mounts.find("a");
    CHECK_FALSE(*mount->aliases.find("self"));
    CHECK_EQ(*mount->aliases.find("fs"), "@std/fs");
    CHECK_FALSE(*mount->aliases.find("top"));
}

TEST_CASE("mountsfile_parses_allowed_targets_into_passable_paths_and_targets")
{
    MountsFile file = parseMountsFile(R"({
        "mounts": {
            "Lib": { "source": "./lib", "allowedTargets": ["Paths", "collections/deck", "collections/deck", "missing/target"] },
            "Open": { "source": "./lib" },
            "Empty": { "source": "./lib", "allowedTargets": [] }
        }
    })");

    CHECK(file.errors.empty());

    const Mount* lib = file.mounts.find("lib");
    REQUIRE(lib);
    REQUIRE(lib->allowedTargets);
    CHECK(lib->allowedTargets->targets.contains("paths"));
    CHECK(lib->allowedTargets->targets.contains("collections/deck"));
    CHECK_FALSE(lib->allowedTargets->targets.contains("collections"));
    CHECK(lib->allowedTargets->passable.contains("collections"));
    CHECK(lib->allowedTargets->passable.contains("collections/deck"));
    CHECK(lib->allowedTargets->passable.contains("missing"));
    CHECK_FALSE(lib->allowedTargets->passable.contains("math"));

    CHECK_FALSE(file.mounts.find("open")->allowedTargets);

    const Mount* empty = file.mounts.find("empty");
    REQUIRE(empty->allowedTargets);
    CHECK(empty->allowedTargets->targets.empty());
    CHECK_EQ(empty->source, "./lib");
}

TEST_CASE("mountsfile_rejects_invalid_allowed_targets")
{
    for (const char* target : {
             R"("")",
             R"(".")",
             R"("..")",
             R"("a/../b")",
             R"("./a")",
             R"("/a")",
             R"("a/")",
             R"("a//b")",
             R"("a.luau")",
             R"("a/b.LUA")",
             R"(5)",
         })
    {
        CAPTURE(target);
        std::string contents = std::string(R"({ "mounts": { "Lib": { "source": "./lib", "allowedTargets": ["ok", )") + target + "] } } }";
        MountsFile file = parseMountsFile(contents);
        CHECK_EQ(file.errors.size(), 1);
        CHECK_FALSE(file.mounts.find("lib")->source);
    }

    MountsFile notAnArray = parseMountsFile(R"({ "mounts": { "Lib": { "source": "./lib", "allowedTargets": "paths" } } })");
    REQUIRE_EQ(notAnArray.errors.size(), 1);
    CHECK_EQ(notAnArray.errors[0].message, "'allowedTargets' of mount 'Lib' must be an array");
    CHECK_FALSE(notAnArray.mounts.find("lib")->source);
}

TEST_CASE("mountsfile_names_the_problem_with_each_invalid_allowed_target")
{
    MountsFile file = parseMountsFile(R"({ "mounts": { "Lib": { "source": "./lib", "allowedTargets": ["a/../b", 5] } } })");
    REQUIRE_EQ(file.errors.size(), 2);
    CHECK_EQ(file.errors[0].message, "'allowedTargets' of mount 'Lib' has invalid target 'a/../b'");
    CHECK_EQ(file.errors[1].message, "'allowedTargets' of mount 'Lib' has a target that isn't a string");
}

TEST_CASE("mountsfile_allows_dots_inside_allowed_target_segments")
{
    MountsFile file = parseMountsFile(R"({ "mounts": { "Lib": { "source": "./lib", "allowedTargets": [".hidden", "v1.2/api", "a.luaux"] } } })");
    CHECK(file.errors.empty());
}

TEST_CASE("mountsfile_reads_luau_with_the_json_schema")
{
    MountsFile file = parseMountsLuau(R"(
        -- Comments and helpers are allowed.
        local function mount(source: string)
            return { source = source, allowedTargets = { "a/b", "c" } }
        end

        return {
            mounts = { Lib = mount("./store/lib"), Closed = { source = "./store/lib", allowedTargets = {} } },
            aliases = { Lib = "@mounts/Lib" },
        }
    )");

    CHECK(file.errors.empty());

    const Mount* lib = file.mounts.find("lib");
    REQUIRE(lib);
    CHECK_EQ(lib->source, "./store/lib");
    REQUIRE(lib->allowedTargets);
    CHECK(lib->allowedTargets->targets.contains("a/b"));
    CHECK(lib->allowedTargets->targets.contains("c"));
    CHECK(lib->allowedTargets->passable.contains("a"));

    const Mount* closed = file.mounts.find("closed");
    REQUIRE(closed);
    REQUIRE(closed->allowedTargets);
    CHECK_EQ(closed->allowedTargets->targets.size(), 0);

    CHECK_EQ(*file.aliases.find("lib"), "@mounts/Lib");
}

TEST_CASE("mountsfile_reports_luau_values_json_cant_hold")
{
    // A function can't be converted, so the whole file is broken, the same as a JSON syntax error.
    CHECK_EQ(parseMountsLuau("return { mounts = { Lib = { source = function() end } } }").errors.size(), 1);

    // A table with keys other than 1 to n is an object, so it fails where an array is expected.
    MountsFile mixed = parseMountsLuau(R"(return { mounts = { Lib = { source = "./lib", allowedTargets = { "a", x = "b" } } } })");
    REQUIRE_EQ(mixed.errors.size(), 1);
    CHECK_EQ(mixed.errors[0].message, "'allowedTargets' of mount 'Lib' must be an array");
    CHECK_FALSE(mixed.mounts.find("lib")->source);

    // A numeric key in "mounts" becomes the key "1", which is a valid name, but its value is not a mount.
    CHECK_EQ(parseMountsLuau(R"(return { mounts = { "./lib" } })").errors.size(), 1);
}

TEST_CASE("mountsfile_treats_luau_runtime_errors_as_a_broken_file")
{
    MountsFile file = parseMountsLuau("error('nope')");
    REQUIRE_EQ(file.errors.size(), 1);
    CHECK_EQ(file.errors[0].line, 1);
    CHECK(file.mounts.empty());

    CHECK_EQ(parseMountsLuau("return 5").errors.size(), 1);
    CHECK_EQ(parseMountsLuau("return require('x')").errors.size(), 1);
}
