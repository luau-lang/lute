#include "lute/mountsfile.h"

#include <string>

#include "doctest.h"

TEST_CASE("mountsfile_parses_mounts_and_aliases")
{
    MountsFile file = parseMountsFile(R"(
        -- Comments and Luau expressions are supported.
        local store = "./store"
        return {
            mounts = {
                ["MySQL-1"] = { source = store .. "/MySQL", aliases = { OpenSSL = "@mounts/OpenSSL/lib" } },
                OpenSSL = { source = store .. "/OpenSSL" },
            },
            aliases = { Database = "@mounts/MySQL-1/src", Db = "@Database" },
        }
    )");

    CHECK(file.errors.empty());

    const Mount* mysql = file.mounts.find("mysql-1");
    REQUIRE(mysql);
    CHECK_EQ(mysql->key, "MySQL-1");
    CHECK_EQ(mysql->source, "./store/MySQL");
    CHECK_EQ(*mysql->aliases.find("openssl"), "@mounts/OpenSSL/lib");

    CHECK_EQ(*file.aliases.find("database"), "@mounts/MySQL-1/src");
    CHECK_EQ(*file.aliases.find("db"), "@Database");
}

TEST_CASE("mountsfile_treats_invalid_luau_as_a_broken_file")
{
    for (const char* contents : {
             "return {",
             "error('boom')",
             "",
             "return {}, {}",
             "return 5",
             "return { mounts = { A = { source = './a', fn = function() end } } }",
         })
    {
        CAPTURE(contents);
        MountsFile file = parseMountsFile(contents);
        CHECK_EQ(file.errors.size(), 1);
        CHECK(file.mounts.empty());
        CHECK(file.aliases.empty());
    }
}

TEST_CASE("mountsfile_enforces_sandbox_restrictions")
{
    for (const char* contents : {
             "require('./other'); return {}",
             "string.injected = true; return {}",
             "coroutine.yield(); return {}",
         })
    {
        CAPTURE(contents);
        MountsFile file = parseMountsFile(contents);
        CHECK_EQ(file.errors.size(), 1);
        CHECK(file.mounts.empty());
        CHECK(file.aliases.empty());
    }

    MountsFile timedOut = parseMountsFile("while true do end", 10);
    REQUIRE_EQ(timedOut.errors.size(), 1);
    CHECK_EQ(timedOut.errors[0], "configuration execution timed out");
    CHECK(timedOut.mounts.empty());
    CHECK(timedOut.aliases.empty());

    MountsFile coroutineTimedOut = parseMountsFile(
        R"(
        local co = coroutine.create(function()
            while true do end
        end)
        local ok, err = coroutine.resume(co)
        if not ok then
            error(err)
        end
        return {}
    )",
        10
    );
    REQUIRE_EQ(coroutineTimedOut.errors.size(), 1);
    CHECK(coroutineTimedOut.errors[0].find("configuration execution timed out") != std::string::npos);
    CHECK(coroutineTimedOut.mounts.empty());
    CHECK(coroutineTimedOut.aliases.empty());
}

TEST_CASE("mountsfile_accepts_any_config_values_and_ignores_unknown_fields")
{
    MountsFile file = parseMountsFile(R"(
        return {
            version = 1.5e3,
            mounts = { A = { source = "./a", integrity = nil, tags = { true, false, -0.25 } } },
        }
    )");

    CHECK(file.errors.empty());
    CHECK_EQ(file.mounts.find("a")->source, "./a");
}

TEST_CASE("mountsfile_rejects_wrongly_shaped_files")
{
    for (const char* contents : {
             "return { 'a' }",
             "return { mounts = './a' }",
             "return { aliases = './a' }",
         })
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
    MountsFile file = parseMountsFile(R"(
        return {
            mounts = {
                Good = { source = "./good" },
                ["Bad/Key"] = { source = "./bad" },
                NumberSource = { source = 5 },
                NotATable = "./x",
                BadAliases = { source = "./x", aliases = 5 },
                "./stray",
            },
            aliases = { Good = "@mounts/Good", Number = 5, "./stray" },
        }
    )");

    CHECK_EQ(file.errors.size(), 7);
    CHECK_EQ(file.mounts.find("good")->source, "./good");
    CHECK_FALSE(file.mounts.contains("bad/key"));
    CHECK_FALSE(file.mounts.find("numbersource")->source);
    CHECK_FALSE(file.mounts.find("notatable")->source);
    CHECK_FALSE(file.mounts.find("badaliases")->source);
    CHECK_EQ(*file.aliases.find("good"), "@mounts/Good");
    CHECK_FALSE(*file.aliases.find("number"));
}

TEST_CASE("mountsfile_treats_case_insensitive_duplicates_as_errors")
{
    MountsFile file = parseMountsFile(R"(
        return {
            mounts = { MySQL = { source = "./a" }, mysql = { source = "./b" } },
            aliases = { Db = "./a", DB = "./b" },
        }
    )");

    CHECK_EQ(file.errors.size(), 2);
    CHECK_FALSE(file.mounts.find("mysql")->source);
    CHECK_EQ(file.mounts.find("mysql")->key, "MySQL");
    CHECK_FALSE(*file.aliases.find("db"));
}

TEST_CASE("mountsfile_broken_entries_still_catch_later_duplicates")
{
    MountsFile file = parseMountsFile(R"(
        return {
            mounts = { A = "./a", a = { source = "./b" } },
            aliases = { B = 5, b = "./b" },
        }
    )");

    REQUIRE_EQ(file.errors.size(), 4);
    CHECK_EQ(file.errors[1], "duplicate mount key 'a'");
    CHECK_EQ(file.errors[3], "duplicate alias 'b'");
    CHECK_FALSE(file.mounts.find("a")->source);
    CHECK_FALSE(*file.aliases.find("b"));
}

TEST_CASE("mountsfile_reports_each_broken_alias_once")
{
    MountsFile file = parseMountsFile(R"(
        return {
            mounts = { A = { source = "./a", aliases = { Number = 5, Chain = "@Number/x" } } },
            aliases = { Number = 5, Chain = "@Number/x" },
        }
    )");

    REQUIRE_EQ(file.errors.size(), 2);
    CHECK_EQ(file.errors[0], "alias 'Number' must be a string");
    CHECK_EQ(file.errors[1], "alias 'Number' must be a string");
    CHECK_EQ(*file.aliases.find("chain"), "@Number/x");
    CHECK_EQ(*file.mounts.find("a")->aliases.find("chain"), "@Number/x");
}

TEST_CASE("mountsfile_validates_alias_references")
{
    MountsFile file = parseMountsFile(R"(
        return {
            mounts = { A = { source = "./a", aliases = { Self = "@self/x", Fs = "@std/fs", Top = "@Database" } } },
            aliases = {
                mounts = "./reserved",
                Database = "@mounts/A",
                Missing = "@mounts/B",
                Bare = "@mounts",
                Unknown = "@Nowhere/x",
                Chain = "@Database/src",
                Vm = "@lute/vm",
                Absolute = "/usr/lib",
                Home = "~/lib",
            },
        }
    )");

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
