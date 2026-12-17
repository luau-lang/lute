#include "lute/filevfs.h"
#include "lute/luau.h"
#include "lute/manifestfile.h"

#include "Luau/Compiler.h"
#include "Luau/Config.h"
#include "Luau/StringUtils.h"

#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <tuple>
#include <variant>
#include <vector>

namespace Lute
{
namespace
{
namespace fs = std::filesystem;
using Clock = std::chrono::steady_clock;

constexpr unsigned maxDepth = 64;
constexpr size_t maxSourceBytes = 1024 * 1024;
constexpr size_t maxHeapBytes = 16 * maxSourceBytes;

struct Budget
{
    Clock::time_point deadline = Clock::now() + std::chrono::seconds(2);
    size_t heap = 0;
    size_t source = maxSourceBytes;
    size_t data = 4 * maxSourceBytes;
    unsigned files = 64;

    void checkTime() const
    {
        if (Clock::now() >= deadline)
            throw std::runtime_error("manifest exceeded time limit");
    }

    void chargeData(size_t size)
    {
        if (size > data)
            throw std::runtime_error("expanded manifest data limit exceeded");
        data -= size;
    }

    static void* allocate(void* context, void* ptr, size_t oldSize, size_t newSize)
    {
        auto& used = static_cast<Budget*>(context)->heap;
        size_t remaining = used - (ptr ? oldSize : 0);
        if (!newSize)
        {
            free(ptr);
            used = remaining;
            return nullptr;
        }
        if (newSize > maxHeapBytes - remaining)
            return nullptr;
        void* result = realloc(ptr, newSize);
        if (result)
            used = remaining + newSize;
        return result;
    }
};

struct Data
{
    using Fields = std::vector<std::pair<Data, Data>>;
    std::variant<bool, double, std::string, Fields> value;
    bool frozen = false;

    const Data* field(const std::string& name, bool ignoreCase = false) const
    {
        if (auto fields = std::get_if<Fields>(&value))
            for (const auto& [key, item] : *fields)
                if (auto text = std::get_if<std::string>(&key.value); text && (ignoreCase ? Luau::equalsLower(*text, name) : *text == name))
                    return &item;
        return nullptr;
    }

    void push(lua_State* state) const
    {
        if (auto text = std::get_if<std::string>(&value))
            lua_pushlstring(state, text->data(), text->size());
        else if (auto number = std::get_if<double>(&value))
            lua_pushnumber(state, *number);
        else if (auto boolean = std::get_if<bool>(&value))
            lua_pushboolean(state, *boolean);
        else
        {
            luaL_checkstack(state, 3, "manifest data");
            lua_newtable(state);
            for (const auto& [key, item] : std::get<Fields>(value))
            {
                key.push(state);
                item.push(state);
                lua_rawset(state, -3);
            }
            lua_setreadonly(state, -1, frozen);
        }
    }
};

Data readData(lua_State* state, int index, Budget& budget, std::set<const void*>& ancestors)
{
    budget.chargeData(16);
    switch (lua_type(state, index))
    {
    case LUA_TNUMBER:
        return {lua_tonumber(state, index)};
    case LUA_TBOOLEAN:
        return {bool(lua_toboolean(state, index))};
    case LUA_TSTRING:
    {
        size_t size;
        const char* bytes = lua_tolstring(state, index, &size);
        budget.chargeData(size);
        return {std::string(bytes, size)};
    }
    case LUA_TTABLE:
    {
        index = lua_absindex(state, index);
        luaL_checkstack(state, 2, "manifest data");
        if (lua_getmetatable(state, index))
            throw std::runtime_error("manifest tables must not have metatables");
        if (ancestors.size() >= maxDepth)
            throw std::runtime_error("manifest data depth limit exceeded");
        auto identity = lua_topointer(state, index);
        if (!ancestors.insert(identity).second)
            throw std::runtime_error("manifest data is cyclic");
        Data::Fields fields;
        lua_pushnil(state);
        while (lua_next(state, index))
        {
            if (lua_type(state, -2) != LUA_TSTRING && lua_type(state, -2) != LUA_TNUMBER)
                throw std::runtime_error("manifest keys must be strings or numbers");
            auto key = readData(state, -2, budget, ancestors);
            fields.emplace_back(std::move(key), readData(state, -1, budget, ancestors));
            lua_pop(state, 1);
        }
        ancestors.erase(identity);
        return {std::move(fields), bool(lua_getreadonly(state, index))};
    }
    default:
        throw std::runtime_error("manifest values must be plain data");
    }
}

bool within(const fs::path& file, const fs::path& root)
{
    auto relative = file.lexically_relative(root);
    return !relative.empty() && !relative.is_absolute() && *relative.begin() != "..";
}

bool isGitHubCheckoutKey(std::string_view key)
{
    constexpr std::string_view marker = "--github-";
    constexpr size_t digestSize = 64;
    constexpr std::string_view hex = "0123456789abcdefABCDEF";
    constexpr size_t hashPairSize = 2 * digestSize + 1;
    if (key.size() < marker.size() + hashPairSize)
        return false;
    auto hashStart = key.size() - hashPairSize;
    auto hashes = key.substr(hashStart);
    return Luau::equalsLower(key.substr(hashStart - marker.size(), marker.size()), marker) && hashes[digestSize] == '@' &&
           hashes.substr(0, digestSize).find_first_not_of(hex) == hashes.npos && hashes.substr(digestSize + 1).find_first_not_of(hex) == hashes.npos;
}

struct Reader
{
    Budget budget;
    fs::path storeDirectory;
    std::set<fs::path> active;
    std::map<std::tuple<fs::path, fs::path, bool>, Data> cache;

    fs::path checkoutFor(const fs::path& path, const fs::path& inherited) const
    {
        for (auto dir = path.parent_path(); dir.has_relative_path() && dir != inherited; dir = dir.parent_path())
        {
            if (!isGitHubCheckoutKey(dir.filename().u8string()))
                continue;
            std::error_code error;
            if (dir.parent_path() == storeDirectory || fs::equivalent(dir.parent_path(), storeDirectory, error))
                return dir;
            if (error && error != std::errc::no_such_file_or_directory)
                throw fs::filesystem_error("could not identify manifest checkout", dir, error);
        }
        return inherited;
    }

    fs::path localLookupPath(const fs::path& path) const
    {
        auto checkout = checkoutFor(path, {});
        if (!checkout.empty())
            return storeDirectory / checkout.filename() / path.lexically_relative(checkout);
        return manifestDiskPath(fs::canonical(path.parent_path())) / path.filename();
    }

    fs::path resolveLocalManifestLinks(fs::path path) const
    {
        for (unsigned links = 0; fs::is_symlink(fs::symlink_status(path)); ++links)
        {
            if (!checkoutFor(path, {}).empty() || manifestDiskPath(fs::canonical(path.parent_path())) != path.parent_path())
                break;
            if (links == maxDepth)
                throw std::runtime_error("too many manifest symlinks: " + path.u8string());
            path = localLookupPath(manifestDiskPath(path.parent_path() / fs::read_symlink(path)));
        }
        return path;
    }

    const Data& file(fs::path path, bool imports, const fs::path& inherited)
    {
        budget.checkTime();
        if (!budget.files || active.size() >= maxDepth)
            throw std::runtime_error("manifest import limit exceeded");
        --budget.files;
        if (!inherited.empty() && !within(path, inherited))
            throw std::runtime_error("manifest outside checkout: " + path.u8string());
        if (inherited.empty() && imports && path.filename() == "pkg.luau")
            path = resolveLocalManifestLinks(path);
        ManifestFile opened(path);
        if (opened.path() != path)
            throw std::runtime_error("manifest file must be a regular, non-symlink file: " + path.u8string());
        auto checkout = checkoutFor(opened.path(), inherited);
        auto key = std::make_tuple(opened.path(), checkout, imports);
        if (auto it = cache.find(key); it != cache.end())
            return it->second;
        if (!active.insert(path).second)
            throw std::runtime_error("cyclic manifest import: " + path.u8string());
        struct ActiveFile
        {
            std::set<fs::path>& active;
            const fs::path& path;
            ~ActiveFile()
            {
                active.erase(path);
            }
        } guard{active, path};
        auto source = opened.read(budget.source);
        budget.source -= source.size();
        auto result = evaluate(source, opened.path(), imports, checkout);
        return cache.emplace(std::move(key), std::move(result)).first->second;
    }

    std::string alias(const std::string& name, fs::path& base, const fs::path& checkout)
    {
        for (;; base = base.parent_path())
        {
            auto config = base / ".config.luau";
            if (fs::exists(fs::symlink_status(config)))
            {
                const Data* luau = file(config, false, checkout).field("luau");
                const Data* aliases = luau ? luau->field("aliases") : nullptr;
                if (const Data* target = aliases ? aliases->field(name, true) : nullptr)
                {
                    if (auto text = std::get_if<std::string>(&target->value))
                        return *text;
                    throw std::runtime_error("manifest import alias must be a path string");
                }
            }
            if (base == checkout || base == base.root_path() || (checkout.empty() && fs::exists(base / ".git")))
                throw std::runtime_error("manifest require: unknown alias @" + name);
        }
    }

    fs::path resolve(std::string spec, fs::path base, const fs::path& checkout)
    {
        if (!spec.empty() && spec.front() == '@')
        {
            auto slash = spec.find('/');
            auto name = spec.substr(1, slash == spec.npos ? spec.npos : slash - 1);
            if (!Luau::isValidAlias(name))
                throw std::runtime_error("invalid manifest import alias");
            std::string target = alias(name, base, checkout);
            if (target.empty())
                throw std::runtime_error("empty manifest import alias: @" + name);
            spec = target + (slash == spec.npos ? "" : spec.substr(slash));
        }
        if (spec.find('\0') != std::string::npos)
            throw std::runtime_error("manifest paths must not contain a NUL byte");
        fs::path module = fs::u8path(spec);
        if (!module.is_absolute() && (module.has_root_path() || module.empty() || (*module.begin() != "." && *module.begin() != "..")))
            throw std::runtime_error("manifest require must target pkg.luau via a filesystem path or configured alias");
        if (module.filename() == "pkg")
            module += ".luau";
        if (module.filename() != "pkg.luau")
            throw std::runtime_error("manifest require must target pkg.luau");
        if (module.is_absolute())
        {
            module = manifestDiskPath(module);
            if (checkout.empty())
                return localLookupPath(module);
        }
        return (base / module).lexically_normal();
    }

    struct Frame
    {
        Reader& reader;
        const fs::path& path;
        bool imports;
        const fs::path& checkout;
    };

    static int requireData(lua_State* state)
    {
        auto& frame = *static_cast<Frame*>(lua_callbacks(state)->userdata);
        size_t length;
        const char* spec = luaL_checklstring(state, 1, &length);
        if (length > 4096)
            throw std::runtime_error("manifest import path too long");
        auto path = frame.reader.resolve(std::string(spec, length), frame.path.parent_path(), frame.checkout);
        auto key = path.u8string();
        if (lua_rawgetfield(state, lua_upvalueindex(1), key.c_str()) != LUA_TNIL)
            return 1;
        lua_pop(state, 1);
        frame.reader.file(path, true, frame.checkout).push(state);
        lua_pushvalue(state, -1);
        lua_rawsetfield(state, lua_upvalueindex(1), key.c_str());
        return 1;
    }

    static int initSandbox(lua_State* state)
    {
        auto& frame = *static_cast<Frame*>(lua_touserdata(state, 1));
        lua_callbacks(state)->userdata = &frame;
        luaL_openlibs(state);
        if (frame.imports)
        {
            lua_newtable(state);
            lua_pushcclosure(state, requireData, "require", 1);
            lua_setglobal(state, "require");
        }
        luaL_sandbox(state);
        lua_callbacks(state)->interrupt = [](lua_State* state, int gc)
        {
            if (gc < 0 && Clock::now() >= static_cast<Frame*>(lua_callbacks(state)->userdata)->reader.budget.deadline)
                lua_break(state);
        };
        return 0;
    }

    Data evaluate(const std::string& source, const fs::path& path, bool imports, const fs::path& checkout)
    {
        if (source.find('\0') != std::string::npos)
            throw std::runtime_error("manifest source contains a NUL byte");
        Frame frame{*this, path, imports, checkout};
        std::unique_ptr<lua_State, decltype(&lua_close)> vm(lua_newstate(Budget::allocate, &budget), lua_close);
        lua_State* state = vm.get();
        if (!state)
            throw std::runtime_error("manifest ran out of memory");
        try
        {
            auto bytecode = Luau::compile(source);
            int status = lua_cpcall(state, initSandbox, &frame);
            if (status == LUA_OK)
                status = luau_load(state, "=manifest", bytecode.data(), bytecode.size(), 0);
            budget.checkTime();
            if (status == LUA_OK)
                status = lua_resume(state, nullptr, 0);
            budget.checkTime();
            if (status == LUA_YIELD || status == LUA_BREAK)
                throw std::runtime_error("manifest execution cannot yield");
            if (status != LUA_OK)
                throw std::runtime_error(lua_type(state, -1) == LUA_TSTRING ? lua_tostring(state, -1) : "non-string error");
            if (lua_gettop(state) != 1 || !lua_istable(state, 1))
                throw std::runtime_error("manifest must return exactly one table");
            std::set<const void*> ancestors;
            auto result = readData(state, 1, budget, ancestors);
            budget.checkTime();
            return result;
        }
        catch (const std::exception& error)
        {
            throw std::runtime_error("manifest evaluation failed: " + std::string(error.what()));
        }
    }
};

fs::path absolutePath(lua_State* state, int index)
{
    size_t size;
    const char* text = luaL_checklstring(state, index, &size);
    if (std::string_view(text, size).find('\0') != std::string_view::npos)
        throw std::runtime_error("manifest paths must not contain a NUL byte");
    return manifestDiskPath(fs::absolute(fs::u8path(text)).lexically_normal());
}

} // namespace

int parseManifest_luau(lua_State* state)
{
    size_t length;
    const char* source = luaL_checklstring(state, 1, &length);
    if (length > maxSourceBytes)
        luaL_error(state, "manifest source limit exceeded");
    try
    {
        Reader reader;
        reader.evaluate(std::string(source, length), {}, false, {}).push(state);
        return 1;
    }
    catch (const std::runtime_error& error)
    {
        luaL_error(state, "%s", error.what());
    }
}

int readManifest_luau(lua_State* state)
{
    try
    {
        Reader reader;
        fs::path path = absolutePath(state, 1);
        auto store = expandHomeDirectory("~/.loom/store");
        if (!store)
            throw std::runtime_error("could not locate package store");
        reader.storeDirectory = manifestDiskPath(fs::weakly_canonical(fs::u8path(*store)));
        fs::path checkout;
        if (!lua_isnoneornil(state, 2))
        {
            auto bound = absolutePath(state, 2);
            if (!within(path, bound))
                throw std::runtime_error("manifest outside checkout");
            checkout = manifestDiskPath(fs::canonical(bound.parent_path())) / bound.filename();
            path = checkout / path.lexically_relative(bound);
        }
        else
            path = reader.localLookupPath(path);
        reader.file(path, true, checkout).push(state);
        return 1;
    }
    catch (const std::runtime_error& error)
    {
        luaL_error(state, "%s: %s", lua_tostring(state, 1), error.what());
    }
}

} // namespace Lute
