#include "lute/json.h"

#include <string>

#include "doctest.h"

using Lute::JsonValue;
using Lute::parseJson;

TEST_CASE("json_parses_every_kind_of_value")
{
    auto result = parseJson(R"({ "s": "text", "n": -1.5e3, "t": true, "f": false, "z": null, "a": [1, {}] })");
    REQUIRE(result.ok());

    const JsonValue& root = result.value();
    CHECK(root.kind == JsonValue::Kind::Object);
    REQUIRE_EQ(root.object.size(), 6);

    CHECK_EQ(root.find("s")->string, "text");
    CHECK_EQ(root.find("n")->number, -1500.0);
    CHECK(root.find("t")->boolean);
    CHECK(root.find("f")->kind == JsonValue::Kind::Boolean);
    CHECK_FALSE(root.find("f")->boolean);
    CHECK(root.find("z")->kind == JsonValue::Kind::Null);

    const JsonValue* array = root.find("a");
    REQUIRE_EQ(array->array.size(), 2);
    CHECK_EQ(array->array[0].number, 1.0);
    CHECK(array->array[1].kind == JsonValue::Kind::Object);

    CHECK_FALSE(root.find("missing"));
}

TEST_CASE("json_records_offsets")
{
    auto result = parseJson(R"({ "key": [true] })");
    REQUIRE(result.ok());

    const Lute::JsonMember& member = result.value().object[0];
    CHECK_EQ(member.offset, 2);
    CHECK_EQ(member.value.offset, 9);
    CHECK_EQ(member.value.array[0].offset, 10);
}

TEST_CASE("json_decodes_escapes")
{
    auto result = parseJson(R"("C:\\store\/\u00e9\ud83d\ude00\b\f\n\r\t\"")");
    REQUIRE(result.ok());
    CHECK_EQ(result.value().string, "C:\\store/\xc3\xa9\xf0\x9f\x98\x80\b\f\n\r\t\"");
}

TEST_CASE("json_rejects_non_strict_json")
{
    for (const char* source : {
             "",
             "{ // comment\n }",
             R"({ "a": 1, })",
             R"([1, 2,])",
             R"({ 'a': 1 })",
             R"({ a: 1 })",
             R"({ "a": 1 } trailing)",
             R"({ "a": 1)",
             R"("\q")",
             R"("\ud83d")",
             R"("\ude00")",
             "\"line\nbreak\"",
             "01",
             "1.",
             "1e",
             "+1",
             "tru",
             "NaN",
         })
    {
        CAPTURE(source);
        CHECK_FALSE(parseJson(source).ok());
    }
}

TEST_CASE("json_reports_error_offsets")
{
    auto result = parseJson(R"({ "a": 1, })");
    REQUIRE_FALSE(result.ok());
    CHECK_EQ(result.error().offset, 10);
    CHECK_EQ(result.error().message, "expected a string key");
}

TEST_CASE("json_limits_nesting_depth")
{
    CHECK(parseJson(std::string(256, '[') + std::string(256, ']')).ok());
    CHECK_FALSE(parseJson(std::string(300, '[') + std::string(300, ']')).ok());
}
