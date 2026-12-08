#include "lute/json.h"

#include <cstdlib>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace Lute
{

const JsonValue* JsonValue::find(std::string_view key) const
{
    for (const JsonMember& member : object)
    {
        if (member.key == key)
            return &member.value;
    }
    return nullptr;
}

class JsonParser
{
public:
    explicit JsonParser(std::string_view source)
        : source(source)
    {
    }

    std::optional<JsonValue> parse()
    {
        JsonValue value;
        skipWhitespace();
        if (!parseValue(value, 0))
            return std::nullopt;

        skipWhitespace();
        if (pos != source.size())
        {
            fail("unexpected characters after the end of the file");
            return std::nullopt;
        }

        return value;
    }

    JsonError error;

private:
    static constexpr size_t kMaxDepth = 256;

    std::string_view source;
    size_t pos = 0;

    bool fail(std::string message)
    {
        error.offset = pos;
        error.message = std::move(message);
        return false;
    }

    bool atEnd() const
    {
        return pos >= source.size();
    }

    char peek() const
    {
        return source[pos];
    }

    void skipWhitespace()
    {
        while (!atEnd() && (peek() == ' ' || peek() == '\t' || peek() == '\n' || peek() == '\r'))
            pos++;
    }

    bool parseValue(JsonValue& value, size_t depth)
    {
        if (depth > kMaxDepth)
            return fail("values are nested too deeply");

        if (atEnd())
            return fail("unexpected end of file");

        value.offset = pos;

        switch (peek())
        {
        case '{':
            value.kind = JsonValue::Kind::Object;
            return parseObject(value, depth);
        case '[':
            value.kind = JsonValue::Kind::Array;
            return parseArray(value, depth);
        case '"':
            value.kind = JsonValue::Kind::String;
            return parseString(value.string);
        case 't':
            value.kind = JsonValue::Kind::Boolean;
            value.boolean = true;
            return parseLiteral("true");
        case 'f':
            value.kind = JsonValue::Kind::Boolean;
            return parseLiteral("false");
        case 'n':
            value.kind = JsonValue::Kind::Null;
            return parseLiteral("null");
        default:
            value.kind = JsonValue::Kind::Number;
            return parseNumber(value.number);
        }
    }

    bool parseObject(JsonValue& value, size_t depth)
    {
        pos++;
        skipWhitespace();
        if (!atEnd() && peek() == '}')
        {
            pos++;
            return true;
        }

        while (true)
        {
            skipWhitespace();
            if (atEnd() || peek() != '"')
                return fail("expected a string key");

            JsonMember member;
            member.offset = pos;
            if (!parseString(member.key))
                return false;

            skipWhitespace();
            if (atEnd() || peek() != ':')
                return fail("expected ':'");
            pos++;

            skipWhitespace();
            if (!parseValue(member.value, depth + 1))
                return false;

            value.object.push_back(std::move(member));

            skipWhitespace();
            if (!atEnd() && peek() == ',')
            {
                pos++;
                continue;
            }
            if (!atEnd() && peek() == '}')
            {
                pos++;
                return true;
            }
            return fail("expected ',' or '}'");
        }
    }

    bool parseArray(JsonValue& value, size_t depth)
    {
        pos++;
        skipWhitespace();
        if (!atEnd() && peek() == ']')
        {
            pos++;
            return true;
        }

        while (true)
        {
            skipWhitespace();
            JsonValue element;
            if (!parseValue(element, depth + 1))
                return false;

            value.array.push_back(std::move(element));

            skipWhitespace();
            if (!atEnd() && peek() == ',')
            {
                pos++;
                continue;
            }
            if (!atEnd() && peek() == ']')
            {
                pos++;
                return true;
            }
            return fail("expected ',' or ']'");
        }
    }

    bool parseLiteral(std::string_view literal)
    {
        if (source.substr(pos, literal.size()) != literal)
            return fail("unexpected character");

        pos += literal.size();
        return true;
    }

    bool parseDigits()
    {
        size_t start = pos;
        while (!atEnd() && peek() >= '0' && peek() <= '9')
            pos++;
        return pos != start;
    }

    bool parseNumber(double& number)
    {
        size_t start = pos;

        if (!atEnd() && peek() == '-')
            pos++;

        if (!atEnd() && peek() == '0')
            pos++;
        else if (!parseDigits())
            return fail("unexpected character");

        if (!atEnd() && peek() == '.')
        {
            pos++;
            if (!parseDigits())
                return fail("expected digits after '.'");
        }

        if (!atEnd() && (peek() == 'e' || peek() == 'E'))
        {
            pos++;
            if (!atEnd() && (peek() == '+' || peek() == '-'))
                pos++;
            if (!parseDigits())
                return fail("expected digits in exponent");
        }

        number = std::strtod(std::string(source.substr(start, pos - start)).c_str(), nullptr);
        return true;
    }

    bool parseHexQuad(unsigned& codepoint)
    {
        codepoint = 0;
        for (int i = 0; i < 4; i++)
        {
            if (atEnd())
                return fail("unterminated escape sequence");

            char c = peek();
            unsigned digit = 0;
            if (c >= '0' && c <= '9')
                digit = c - '0';
            else if (c >= 'a' && c <= 'f')
                digit = c - 'a' + 10;
            else if (c >= 'A' && c <= 'F')
                digit = c - 'A' + 10;
            else
                return fail("invalid escape sequence");

            codepoint = codepoint * 16 + digit;
            pos++;
        }
        return true;
    }

    static void appendUtf8(std::string& out, unsigned codepoint)
    {
        if (codepoint < 0x80)
        {
            out += char(codepoint);
        }
        else if (codepoint < 0x800)
        {
            out += char(0xC0 | (codepoint >> 6));
            out += char(0x80 | (codepoint & 0x3F));
        }
        else if (codepoint < 0x10000)
        {
            out += char(0xE0 | (codepoint >> 12));
            out += char(0x80 | ((codepoint >> 6) & 0x3F));
            out += char(0x80 | (codepoint & 0x3F));
        }
        else
        {
            out += char(0xF0 | (codepoint >> 18));
            out += char(0x80 | ((codepoint >> 12) & 0x3F));
            out += char(0x80 | ((codepoint >> 6) & 0x3F));
            out += char(0x80 | (codepoint & 0x3F));
        }
    }

    bool parseUnicodeEscape(std::string& out)
    {
        unsigned codepoint = 0;
        if (!parseHexQuad(codepoint))
            return false;

        if (codepoint >= 0xDC00 && codepoint <= 0xDFFF)
            return fail("invalid unicode escape");

        if (codepoint >= 0xD800 && codepoint <= 0xDBFF)
        {
            if (source.substr(pos, 2) != "\\u")
                return fail("invalid unicode escape");
            pos += 2;

            unsigned low = 0;
            if (!parseHexQuad(low))
                return false;
            if (low < 0xDC00 || low > 0xDFFF)
                return fail("invalid unicode escape");

            codepoint = 0x10000 + ((codepoint - 0xD800) << 10) + (low - 0xDC00);
        }

        appendUtf8(out, codepoint);
        return true;
    }

    bool parseString(std::string& out)
    {
        pos++;
        while (true)
        {
            if (atEnd())
                return fail("unterminated string");

            char c = peek();
            if (c == '"')
            {
                pos++;
                return true;
            }

            if (static_cast<unsigned char>(c) < 0x20)
                return fail("control character in string");

            if (c != '\\')
            {
                out += c;
                pos++;
                continue;
            }

            pos++;
            if (atEnd())
                return fail("unterminated escape sequence");

            char escape = peek();
            pos++;
            switch (escape)
            {
            case '"':
            case '\\':
            case '/':
                out += escape;
                break;
            case 'b':
                out += '\b';
                break;
            case 'f':
                out += '\f';
                break;
            case 'n':
                out += '\n';
                break;
            case 'r':
                out += '\r';
                break;
            case 't':
                out += '\t';
                break;
            case 'u':
                if (!parseUnicodeEscape(out))
                    return false;
                break;
            default:
                pos--;
                return fail("invalid escape sequence");
            }
        }
    }
};

Result<JsonValue, JsonError> parseJson(std::string_view source)
{
    JsonParser parser{source};
    if (std::optional<JsonValue> value = parser.parse())
        return Result<JsonValue, JsonError>::success(std::move(*value));

    return Result<JsonValue, JsonError>::failure(std::move(parser.error));
}

} // namespace Lute
