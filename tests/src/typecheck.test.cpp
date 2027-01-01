#include "lute/luauflags.h"
#include "lute/tc.h"

#include "Luau/Common.h"
#include "Luau/FileUtils.h"

#include "doctest.h"
#include "lutefixture.h"
#include "luteprojectroot.h"

LUAU_FASTINT(LuauTarjanChildLimit)

TEST_CASE("typecheck_cli_uses_bounded_tarjan_child_limit")
{
    const int previousLimit = FInt::LuauTarjanChildLimit.value;

    FInt::LuauTarjanChildLimit.value = 10000;
    setLuauFlags();
    CHECK(FInt::LuauTarjanChildLimit.value == 15000);

    FInt::LuauTarjanChildLimit.value = 20000;
    setLuauFlags();
    CHECK(FInt::LuauTarjanChildLimit.value == 20000);

    FInt::LuauTarjanChildLimit.value = 0;
    setLuauFlags();
    CHECK(FInt::LuauTarjanChildLimit.value == 0);

    FInt::LuauTarjanChildLimit.value = previousLimit;
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_uses_new_solver")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/staticrequires/newsolver.luau");

    auto result = typecheck({testFilePath}, getReporter());
    CHECK(result == 0);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_all_builtins")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/typecheck/all_builtins.luau");

    auto result = typecheck({testFilePath}, getReporter());
    CHECK(result == 0);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_user_code_doesnt_pass_with_batteries")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/typecheck/batteries_failure.luau");

    auto result = typecheck({testFilePath}, getReporter());
    CHECK(result == 1);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_with_definitions_succeeds")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_success/user_code.luau");
    std::string configPath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_success/.config.luau");

    auto result = typecheck({testFilePath}, getReporter(), configPath);
    CHECK(result == 0);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_without_definitions_fails")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_success/user_code.luau");

    auto result = typecheck({testFilePath}, getReporter());
    CHECK(result == 1);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_definition_file_not_found")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_missing/user_code.luau");
    std::string configPath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_missing/.config.luau");

    auto result = typecheck({testFilePath}, getReporter(), configPath);
    CHECK(result == 1);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_definition_file_parse_error")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_invalid/user_code.luau");
    std::string configPath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_invalid/.config.luau");

    auto result = typecheck({testFilePath}, getReporter(), configPath);
    CHECK(result == 1);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_empty_check_config_succeeds")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_empty_check/user_code.luau");
    std::string configPath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_empty_check/.config.luau");

    auto result = typecheck({testFilePath}, getReporter(), configPath);
    CHECK(result == 0);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_empty_definitions_succeeds")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_empty_defs/user_code.luau");
    std::string configPath = joinPaths(luteProjectRoot, "tests/src/typecheck/definitions_empty_defs/.config.luau");

    auto result = typecheck({testFilePath}, getReporter(), configPath);
    CHECK(result == 0);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_reports_errors_from_modules_with_shared_dependency")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string firstPath = joinPaths(luteProjectRoot, "tests/src/typecheck/shared_dependency/first.luau");
    std::string secondPath = joinPaths(luteProjectRoot, "tests/src/typecheck/shared_dependency/second.luau");

    auto result = typecheck({firstPath, secondPath}, getReporter(), std::nullopt, 4);
    CHECK(result == 1);

    const std::vector<std::string>& outputs = getReporter().getOutputs();
    REQUIRE(outputs.size() == 2);
    CHECK(outputs[0].find("first.luau:4:") != std::string::npos);
    CHECK(outputs[1].find("second.luau:4:") != std::string::npos);
}

TEST_CASE_FIXTURE(LuteFixture, "typecheck_reports_imported_type_in_error")
{
    std::string luteProjectRoot = getLuteProjectRootAbsolute();
    std::string testFilePath = joinPaths(luteProjectRoot, "tests/src/typecheck/imported_type_error/user_code.luau");

    auto result = typecheck({testFilePath}, getReporter());
    CHECK(result == 1);

    const std::vector<std::string>& outputs = getReporter().getOutputs();
    REQUIRE(outputs.size() == 1);
    CHECK(outputs[0].find("user_code.luau:4:9-13: (W0) TypeError: Expected this to be 'string', but got 'Point'") != std::string::npos);
}
