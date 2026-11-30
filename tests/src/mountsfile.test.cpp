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

    CHECK(file.isValid);
    CHECK(file.problems.empty());

    const Mount* mysql = file.mounts.find("mysql-1");
    REQUIRE(mysql);
    CHECK_EQ(mysql->key, "MySQL-1");
    CHECK_EQ(mysql->source, "./store/MySQL");
    CHECK_EQ(*mysql->aliases.find("openssl"), "@mounts/OpenSSL/lib");

    CHECK_EQ(*file.aliases.find("database"), "@mounts/MySQL-1/src");
    CHECK_EQ(*file.aliases.find("db"), "@Database");
}

TEST_CASE("mountsfile_rejects_non_strict_json")
{
    for (const char* contents : {
             "{ // comment\n }",
             R"({ "aliases": { "a": "./a", } })",
             R"({ 'aliases': {} })",
             R"({ "aliases": {} } trailing)",
             R"({ "aliases": { "a": "./a" })",
             R"({ "aliases": { "a": "\q" } })",
         })
    {
        CAPTURE(contents);
        MountsFile file = parseMountsFile(contents);
        CHECK_FALSE(file.isValid);
        CHECK_EQ(file.problems.size(), 1);
        CHECK(file.aliases.empty());
    }
}

TEST_CASE("mountsfile_reports_problem_locations")
{
    MountsFile file = parseMountsFile("{\n    \"aliases\": {\n        \"a\": \"./a\",\n    }\n}");

    REQUIRE_EQ(file.problems.size(), 1);
    CHECK_EQ(file.problems[0].line, 4);
    CHECK_EQ(file.problems[0].column, 5);
}

TEST_CASE("mountsfile_decodes_escapes")
{
    MountsFile file = parseMountsFile(R"({ "mounts": { "Store": { "source": "C:\\store\u00e9\ud83d\ude00\n\"" } } })");

    REQUIRE(file.isValid);
    CHECK_EQ(file.mounts.find("store")->source, "C:\\store\xc3\xa9\xf0\x9f\x98\x80\n\"");
}

TEST_CASE("mountsfile_accepts_any_json_values_and_ignores_unknown_fields")
{
    MountsFile file = parseMountsFile(R"({
        "version": 1.5e3,
        "mounts": { "A": { "source": "./a", "integrity": null, "tags": [true, false, -0.25] } }
    })");

    CHECK(file.isValid);
    CHECK(file.problems.empty());
    CHECK_EQ(file.mounts.find("a")->source, "./a");
}

TEST_CASE("mountsfile_rejects_wrongly_shaped_files")
{
    for (const char* contents : {"[]", R"({ "mounts": [] })", R"({ "aliases": "./a" })"})
    {
        CAPTURE(contents);
        MountsFile file = parseMountsFile(contents);
        CHECK_FALSE(file.isValid);
        CHECK_EQ(file.problems.size(), 1);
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

    CHECK(file.isValid);
    CHECK_EQ(file.problems.size(), 5);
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

    CHECK_EQ(file.problems.size(), 2);
    CHECK_FALSE(file.mounts.find("mysql")->source);
    CHECK_EQ(file.mounts.find("mysql")->key, "MySQL");
    CHECK_FALSE(*file.aliases.find("db"));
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

    CHECK_EQ(file.problems.size(), 6);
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
