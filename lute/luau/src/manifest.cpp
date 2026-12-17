#include "lute/filevfs.h"
#include "lute/luau.h"
#include "lute/manifestfile.h"

#include "Luau/Compiler.h"

#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <variant>
#include <vector>

namespace Lute
{
namespace
{
namespace fs = std::filesystem;
using Clock = std::chrono::steady_clock;

constexpr unsigned maxDepth = 64;
constexpr size_t maxHeapBytes = 16 * ManifestFiles::maxSourceBytes;

struct Budget
{
    size_t heap = 0;
    size_t data = 4 * ManifestFiles::maxSourceBytes;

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

struct Reader : ManifestFiles
{
    Budget budget;
    std::set<fs::path> active;
    std::map<std::pair<fs::path, fs::path>, Data> cache;

    const Data& file(const fs::path& path, const fs::path& inherited)
    {
        if (active.size() >= maxDepth)
            throw std::runtime_error("manifest import limit exceeded");
        checkManifestCheckout(path, inherited);
        auto opened = open(path);
        auto checkout = checkoutFor(opened.path(), inherited);
        auto key = std::make_pair(opened.path(), checkout);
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
        auto result = evaluate(read(opened), opened.path(), true, checkout);
        return cache.emplace(std::move(key), std::move(result)).first->second;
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
        auto path = frame.reader.resolveImport(std::string(spec, length), frame.path, frame.checkout);
        auto key = path.u8string();
        if (lua_rawgetfield(state, lua_upvalueindex(1), key.c_str()) != LUA_TNIL)
            return 1;
        lua_pop(state, 1);
        frame.reader.file(path, frame.checkout).push(state);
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
            if (gc < 0 && Clock::now() >= static_cast<Frame*>(lua_callbacks(state)->userdata)->reader.deadline)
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
            checkTime();
            if (status == LUA_OK)
                status = lua_resume(state, nullptr, 0);
            checkTime();
            if (status == LUA_YIELD || status == LUA_BREAK)
                throw std::runtime_error("manifest execution cannot yield");
            if (status != LUA_OK)
                throw std::runtime_error(lua_type(state, -1) == LUA_TSTRING ? lua_tostring(state, -1) : "non-string error");
            if (lua_gettop(state) != 1 || !lua_istable(state, 1))
                throw std::runtime_error("manifest must return exactly one table");
            std::set<const void*> ancestors;
            auto result = readData(state, 1, budget, ancestors);
            checkTime();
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
    if (length > ManifestFiles::maxSourceBytes)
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
            checkManifestCheckout(path, bound);
            checkout = manifestDiskPath(fs::canonical(bound.parent_path())) / bound.filename();
            path = checkout / path.lexically_relative(bound);
        }
        else
            path = reader.localLookupPath(path);
        reader.file(path, checkout).push(state);
        return 1;
    }
    catch (const std::runtime_error& error)
    {
        luaL_error(state, "%s: %s", lua_tostring(state, 1), error.what());
    }
}

} // namespace Lute
