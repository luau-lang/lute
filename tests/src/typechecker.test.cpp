#include "lute/typechecker.h"

#include "Luau/FileUtils.h"

#include <algorithm>
#include <stdexcept>

#include "doctest.h"
#include "luteprojectroot.h"

namespace
{

struct TypeCheckerFixture
{
    std::string root = getLuteProjectRootAbsolute();
    std::string main = joinPaths(root, "tests/lsp-memory/main.luau");
    std::string dependency = joinPaths(root, "tests/lsp-memory/dependency.luau");
    Lute::TypeChecker checker;

    size_t errors(const std::string& path)
    {
        auto diagnostics = checker.check(path);
        return std::count_if(
            diagnostics.begin(),
            diagnostics.end(),
            [](const auto& diagnostic)
            {
                return diagnostic.code == "TypeError" || diagnostic.code == "SyntaxError" || diagnostic.code == "FileError";
            }
        );
    }
};

} // namespace

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_diagnostics_and_snapshots_survive_edits")
{
    checker.setSource(main, "local value: number = 'bad'\nreturn value\n");
    auto diagnostics = checker.check(main);
    REQUIRE(diagnostics.size() == 1);
    CHECK(diagnostics[0].module == main);
    CHECK(diagnostics[0].code == "TypeError");
    CHECK(diagnostics[0].range.begin.line == 0);
    CHECK(diagnostics[0].range.begin.column == 22);

    auto hover = checker.hover(main, {1, 8});
    REQUIRE(hover);
    CHECK(hover->type == "number");

    checker.setSource(main, "local value: string = 'good'\nreturn value\n");
    CHECK(errors(main) == 0);
    CHECK(hover->type == "number");
    CHECK(checker.hover(main, {1, 8})->type == "string");

    checker.setSource(main, "local value =\n");
    CHECK(errors(main) > 0);
    checker.setSource(main, "return 42\n");
    CHECK(errors(main) == 0);
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_unsaved_dependencies_are_invalidated")
{
    checker.setSource(dependency, "return {value = 42}\n");
    checker.setSource(main, "local dep = require('./dependency')\nlocal value: number = dep.value\nreturn value\n");
    CHECK(errors(main) == 0);
    checker.setSource(dependency, "return {value = 'changed'}\n");
    CHECK(errors(main) == 1);
    CHECK(checker.hover(main, {1, 26})->type == "string");
    checker.setSource(dependency, std::nullopt);
    CHECK(errors(main) > 0);
    checker.setSource(dependency, "return {value = 42}\n");
    CHECK(errors(main) == 0);
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_new_files_resolve_previous_unknown_requires")
{
    checker.setSource(main, "return require('./dependency').value\n");
    CHECK(errors(main) > 0);
    checker.setSource(dependency, "return {value = 42}\n");
    CHECK(errors(main) == 0);

    auto ambiguity = joinPaths(root, "tests/lsp-memory/dependency/init.luau");
    checker.setSource(ambiguity, "return {}\n");
    CHECK(errors(main) > 0);
    checker.setSource(ambiguity, std::nullopt);
    CHECK(errors(main) == 0);
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_navigation_across_unsaved_modules_and_types")
{
    checker.setSource(dependency, "export type Item = {value: number}\nreturn {value = 42}\n");
    checker.setSource(main, "local dep = require('./dependency')\nlocal value: dep.Item = {value = dep.value}\nreturn value\n");
    CHECK(errors(main) == 0);

    auto require = checker.definition(main, {0, 24});
    REQUIRE(require.size() == 1);
    CHECK(require[0].module == dependency);

    auto property = checker.definition(main, {1, 38});
    REQUIRE(property.size() == 1);
    CHECK(property[0].module == dependency);
    CHECK(property[0].range == Luau::Location({1, 8}, {1, 13}));

    auto alias = checker.definition(main, {1, 18});
    REQUIRE(alias.size() == 1);
    CHECK(alias[0].module == dependency);
    CHECK(alias[0].range == Luau::Location({0, 12}, {0, 16}));

    auto local = checker.definition(main, {2, 8});
    REQUIRE(local.size() == 1);
    CHECK(local[0].module == main);
    CHECK(local[0].range == Luau::Location({1, 6}, {1, 11}));
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_locals_respect_shadowing_and_type_prefixes")
{
    checker.setSource(dependency, "export type Item = number\nreturn {}\n");
    checker.setSource(
        main,
        "local dep = require('./dependency')\n"
        "local item: dep.Item = 2\n"
        "do local dep = 3; print(dep) end\n"
        "return dep, item\n"
    );
    auto references = checker.references(main, {0, 7}, true);
    REQUIRE(references.size() == 3);
    CHECK(references[0].range.begin.line == 0);
    CHECK(references[1].range.begin.line == 1);
    CHECK(references[2].range.begin.line == 3);
    CHECK(checker.references(main, {0, 7}, false).size() == 2);
    CHECK(checker.rename(main, {0, 7}, "renamed").size() == 3);
    CHECK_THROWS_AS(checker.rename(main, {0, 7}, "end"), std::invalid_argument);
    CHECK_THROWS_AS(checker.rename(main, {0, 7}, "bad name"), std::invalid_argument);
    CHECK_THROWS_AS(checker.rename(main, {0, 7}, "item"), std::invalid_argument);
    CHECK_THROWS_AS(checker.rename(main, {0, 7}, "print"), std::invalid_argument);
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_completion_signature_and_symbols")
{
    checker.setSource(
        main,
        "local function greet(name: string, count: number): string return name end\n"
        "local object = {greet = greet, value = 42}\n"
        "object.greet('hello', 2)\n"
        "object.\n"
    );
    auto completions = checker.complete(main, {3, 7});
    REQUIRE(completions.size() == 2);
    CHECK(completions[0].label == "greet");
    CHECK(completions[0].kind == "function");
    CHECK(completions[1].label == "value");
    CHECK(completions[1].detail == "number");

    auto signatures = checker.signatures(main, {2, 22});
    REQUIRE(signatures.size() == 1);
    REQUIRE(signatures[0].parameters.size() == 2);
    CHECK(signatures[0].parameters[0] == "name: string");
    CHECK(signatures[0].activeParameter == 1);

    auto symbols = checker.symbols(main);
    REQUIRE(symbols.size() == 2);
    CHECK(symbols[0].name == "greet");
    CHECK(symbols[0].kind == "function");
    CHECK(symbols[1].name == "object");
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_embedded_modules_work_without_setup")
{
    checker.setSource(main, "local io = require('@std/io')\nio.write('hello')\n");
    CHECK(errors(main) == 0);
    auto target = checker.definition(main, {1, 4});
    REQUIRE(target.size() == 1);
    CHECK(target[0].module == "@std/io.luau");
    auto contents = checker.source(target[0].module);
    REQUIRE(contents);
    CHECK(contents->find("function iolib.write") != std::string::npos);
    checker.invalidate(main);
    CHECK(checker.source(target[0].module) == contents);
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_custom_definitions_share_cli_configuration")
{
    Lute::TypeCheckerOptions options;
    options.rootPath = joinPaths(root, "tests/src/typecheck/definitions_success");
    Lute::TypeChecker configured(options);
    auto diagnostics = configured.check(joinPaths(*options.rootPath, "user_code.luau"));
    CHECK(diagnostics.empty());

    auto global = configured.definition(joinPaths(*options.rootPath, "user_code.luau"), {0, 20});
    REQUIRE(global.size() == 1);
    CHECK(global[0].module == joinPaths(root, "tests/src/typecheck/definitions/globals.d.luau"));
    CHECK(global[0].range == Luau::Location({0, 8}, {0, 16}));

    options.configPath = joinPaths(root, "tests/src/typecheck/definitions_missing/.config.luau");
    CHECK_THROWS_AS(Lute::TypeChecker{options}, std::runtime_error);
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_builtin_definitions_and_definition_files")
{
    checker.setSource(main, "return math.abs(-1)\n");
    auto target = checker.definition(main, {0, 13});
    REQUIRE(target.size() == 1);
    CHECK(target[0].module == "@luau");
    REQUIRE(checker.source("@luau"));
    CHECK(errors("@luau") == 0);
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_signature_help_respects_argument_separators")
{
    checker.setSource(
        main,
        "local function greet(a: string, b: number) end\n"
        "greet('a'  , 42)\n"
        "greet('a' --[[ , ]] , 42)\n"
    );
    auto before = checker.signatures(main, {1, 10});
    auto after = checker.signatures(main, {1, 12});
    auto comment = checker.signatures(main, {2, 19});
    REQUIRE(before.size() == 1);
    REQUIRE(after.size() == 1);
    REQUIRE(comment.size() == 1);
    CHECK(before[0].activeParameter == 0);
    CHECK(after[0].activeParameter == 1);
    CHECK(comment[0].activeParameter == 0);
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_removing_override_restores_disk_source")
{
    auto file = joinPaths(root, "tests/src/resolver/mainmodule.luau");
    auto original = checker.source(file);
    REQUIRE(original);
    checker.setSource(file, "return 'overridden'\n");
    CHECK(checker.source(file) == "return 'overridden'\n");
    checker.setSource(file, std::nullopt);
    CHECK(checker.source(file) == original);
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_quoted_properties_and_local_self")
{
    checker.setSource(main, "local object = {value = 42}\nlocal self = object['value']\nreturn self\n");
    auto property = checker.definition(main, {1, 23});
    REQUIRE(property.size() == 1);
    CHECK(property[0].range == Luau::Location({0, 16}, {0, 21}));
    CHECK(checker.rename(main, {2, 9}, "renamed").size() == 2);

    checker.setSource(main, "local object = {}\nfunction object:method() return self end\nreturn object\n");
    CHECK_FALSE(checker.localBinding(main, {1, 33}));
}

TEST_CASE_FIXTURE(TypeCheckerFixture, "typechecker_rename_does_not_capture_typeof_globals")
{
    checker.setSource(main, "local value = 42\nlocal number: typeof(math.pi) = value\nreturn number\n");
    CHECK_THROWS_AS(checker.rename(main, {0, 8}, "math"), std::invalid_argument);
}
