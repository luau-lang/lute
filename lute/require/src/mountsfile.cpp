#include "lute/mountsfile.h"

#include "Luau/Config.h"

#include <optional>
#include <string>
#include <string_view>
#include <vector>

struct MountsJsonMember;

struct MountsJsonValue
{
    enum class Kind
    {
        Null,
        Boolean,
        Number,
        String,
        Array,
        Object,
    };

    Kind kind = Kind::Null;
    size_t offset = 0;
    std::string string;
    std::vector<MountsJsonValue> array;
    std::vector<MountsJsonMember> object;
};

struct MountsJsonMember
{
    std::string key;
    size_t offset = 0;
    MountsJsonValue value;
};

class MountsJsonParser
{
public:
    explicit MountsJsonParser(std::string_view source)
        : source(source)
    {
    }

    std::optional<MountsJsonValue> parse()
    {
        MountsJsonValue value;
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

    size_t errorOffset = 0;
    std::string error;

private:
    static constexpr size_t kMaxDepth = 256;

    std::string_view source;
    size_t pos = 0;

    bool fail(std::string message)
    {
        errorOffset = pos;
        error = std::move(message);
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

    bool parseValue(MountsJsonValue& value, size_t depth)
    {
        if (depth > kMaxDepth)
            return fail("values are nested too deeply");

        if (atEnd())
            return fail("unexpected end of file");

        value.offset = pos;

        switch (peek())
        {
        case '{':
            value.kind = MountsJsonValue::Kind::Object;
            return parseObject(value, depth);
        case '[':
            value.kind = MountsJsonValue::Kind::Array;
            return parseArray(value, depth);
        case '"':
            value.kind = MountsJsonValue::Kind::String;
            return parseString(value.string);
        case 't':
            value.kind = MountsJsonValue::Kind::Boolean;
            return parseLiteral("true");
        case 'f':
            value.kind = MountsJsonValue::Kind::Boolean;
            return parseLiteral("false");
        case 'n':
            value.kind = MountsJsonValue::Kind::Null;
            return parseLiteral("null");
        default:
            value.kind = MountsJsonValue::Kind::Number;
            return parseNumber();
        }
    }

    bool parseObject(MountsJsonValue& value, size_t depth)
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

            MountsJsonMember member;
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

    bool parseArray(MountsJsonValue& value, size_t depth)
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
            MountsJsonValue element;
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

    bool parseNumber()
    {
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

static std::string toLower(std::string_view str)
{
    std::string result(str);
    for (char& c : result)
    {
        if (c >= 'A' && c <= 'Z')
            c = char(c - 'A' + 'a');
    }
    return result;
}

static void addProblem(MountsFile& file, std::string_view contents, size_t offset, std::string message)
{
    MountsFileProblem problem;
    problem.line = 1;
    problem.column = 1;
    for (size_t i = 0; i < offset && i < contents.size(); i++)
    {
        if (contents[i] == '\n')
        {
            problem.line++;
            problem.column = 1;
        }
        else
        {
            problem.column++;
        }
    }
    problem.message = std::move(message);
    file.problems.push_back(std::move(problem));
}

static void invalidate(MountsFile& file, std::string_view contents, size_t offset, std::string message)
{
    addProblem(file, contents, offset, std::move(message));
    file.isValid = false;
    file.mounts.clear();
    file.aliases.clear();
}

static const MountsJsonValue* findMember(const MountsJsonValue& object, std::string_view key)
{
    for (const MountsJsonMember& member : object.object)
    {
        if (member.key == key)
            return &member.value;
    }
    return nullptr;
}

static void readAliases(MountsFile& file, std::string_view contents, const MountsJsonValue& value, MountsAliasMap& aliases)
{
    for (const MountsJsonMember& member : value.object)
    {
        std::string name = toLower(member.key);

        if (name == "mounts")
        {
            addProblem(file, contents, member.offset, "alias 'mounts' is reserved");
            continue;
        }

        if (!Luau::isValidAlias(member.key))
        {
            addProblem(file, contents, member.offset, "invalid alias '" + member.key + "'");
            continue;
        }

        if (aliases.contains(name))
        {
            addProblem(file, contents, member.offset, "duplicate alias '" + member.key + "'");
            aliases[name] = std::nullopt;
            continue;
        }

        if (member.value.kind != MountsJsonValue::Kind::String)
        {
            addProblem(file, contents, member.value.offset, "alias '" + member.key + "' must be a string");
            aliases[name] = std::nullopt;
            continue;
        }

        aliases[name] = member.value.string;
    }
}

static std::optional<std::string> findReferenceProblem(const MountsFile& file, const MountsAliasMap& aliases, std::string_view value)
{
    if (value.empty() || value[0] != '@')
        return std::nullopt;

    std::string_view path = value.substr(1);
    size_t slash = path.find('/');
    std::string target = toLower(path.substr(0, slash));

    if (target == "self")
        return "cannot refer to '@self'";

    if (target == "std" || target == "lute")
        return std::nullopt;

    if (target == "mounts")
    {
        if (slash == std::string_view::npos)
            return "must name a mount after '@mounts/'";

        std::string_view key = path.substr(slash + 1);
        key = key.substr(0, key.find('/'));
        if (!file.mounts.contains(toLower(key)))
            return "refers to unknown mount '" + std::string(key) + "'";

        return std::nullopt;
    }

    if (!aliases.contains(target))
        return "refers to unknown alias '" + target + "'";

    return std::nullopt;
}

static void checkAliasReferences(MountsFile& file, std::string_view contents, const MountsJsonValue& value, MountsAliasMap& aliases)
{
    for (const MountsJsonMember& member : value.object)
    {
        std::optional<std::string>* aliasValue = aliases.find(toLower(member.key));
        if (!aliasValue || !*aliasValue || member.value.kind != MountsJsonValue::Kind::String)
            continue;

        if (std::optional<std::string> problem = findReferenceProblem(file, aliases, **aliasValue))
        {
            addProblem(file, contents, member.value.offset, "alias '" + member.key + "' " + *problem);
            *aliasValue = std::nullopt;
        }
    }
}

static void readMounts(MountsFile& file, std::string_view contents, const MountsJsonValue& value)
{
    for (const MountsJsonMember& member : value.object)
    {
        std::string key = toLower(member.key);

        if (!Luau::isValidAlias(member.key))
        {
            addProblem(file, contents, member.offset, "invalid mount key '" + member.key + "'");
            continue;
        }

        if (Mount* existing = file.mounts.find(key))
        {
            addProblem(file, contents, member.offset, "duplicate mount key '" + member.key + "'");
            existing->source = std::nullopt;
            continue;
        }

        Mount& mount = file.mounts[key];
        mount.key = member.key;

        if (member.value.kind != MountsJsonValue::Kind::Object)
        {
            addProblem(file, contents, member.value.offset, "mount '" + member.key + "' must be an object");
            continue;
        }

        const MountsJsonValue* source = findMember(member.value, "source");
        if (!source || source->kind != MountsJsonValue::Kind::String)
            addProblem(file, contents, source ? source->offset : member.value.offset, "mount '" + member.key + "' must have a string 'source'");
        else
            mount.source = source->string;

        const MountsJsonValue* aliases = findMember(member.value, "aliases");
        if (!aliases)
            continue;

        if (aliases->kind != MountsJsonValue::Kind::Object)
        {
            addProblem(file, contents, aliases->offset, "'aliases' of mount '" + member.key + "' must be an object");
            mount.source = std::nullopt;
            continue;
        }

        readAliases(file, contents, *aliases, mount.aliases);
    }

    Luau::DenseHashSet<std::string> checked;
    for (const MountsJsonMember& member : value.object)
    {
        std::string key = toLower(member.key);
        Mount* mount = file.mounts.find(key);
        if (!mount || checked.contains(key))
            continue;

        checked.insert(key);
        if (const MountsJsonValue* aliases = findMember(member.value, "aliases"); aliases && aliases->kind == MountsJsonValue::Kind::Object)
            checkAliasReferences(file, contents, *aliases, mount->aliases);
    }
}

MountsFile parseMountsFile(std::string_view contents)
{
    MountsFile file;

    MountsJsonParser parser{contents};
    std::optional<MountsJsonValue> root = parser.parse();
    if (!root)
    {
        invalidate(file, contents, parser.errorOffset, parser.error);
        return file;
    }

    if (root->kind != MountsJsonValue::Kind::Object)
    {
        invalidate(file, contents, root->offset, "expected an object");
        return file;
    }

    const MountsJsonValue* mounts = findMember(*root, "mounts");
    if (mounts && mounts->kind != MountsJsonValue::Kind::Object)
    {
        invalidate(file, contents, mounts->offset, "'mounts' must be an object");
        return file;
    }

    const MountsJsonValue* aliases = findMember(*root, "aliases");
    if (aliases && aliases->kind != MountsJsonValue::Kind::Object)
    {
        invalidate(file, contents, aliases->offset, "'aliases' must be an object");
        return file;
    }

    if (mounts)
        readMounts(file, contents, *mounts);

    if (aliases)
    {
        readAliases(file, contents, *aliases, file.aliases);
        checkAliasReferences(file, contents, *aliases, file.aliases);
    }

    return file;
}
