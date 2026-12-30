#include "lute/os_signal.h"

#include "lute/common.h"
#include "lute/runtime.h"
#include "lute/userdatas.h"

#include "lua.h"
#include "lualib.h"

#include "uv.h"

#include <csignal>
#include <cstring>
#include <memory>
#include <string>
#include <string_view>
#include <unordered_set>

namespace process
{

// These signals cannot be caught or ignored at the OS level.
static const std::unordered_set<std::string_view> kUncatchableSignals = {"SIGKILL", "SIGSTOP"};

// These signals are generated synchronously by hardware exceptions, and thus cannot be safely handled from Luau code.
static const std::unordered_set<std::string_view> kHardwareSynchronousSignals = {"SIGBUS", "SIGFPE", "SIGSEGV", "SIGILL"};

// Returns the signal number for a name.
// Returns -1 for signals that are known but not available on this platform (no-op handle).
// Calls luaL_error for signals that are always invalid (uncatchable, reserved, or unsafe).
static int resolveSignal(lua_State* L, const char* name)
{
    // Uncatchable signals — always an error regardless of platform
    if (kUncatchableSignals.count(name))
        luaL_errorL(L, "%s cannot be handled", name);

    // Reserved by libuv for child process tracking
    if (strcmp(name, "SIGCHLD") == 0)
        luaL_errorL(L, "%s is reserved by the runtime", name);

    // Hardware synchronous signals — unsafe to handle from Luau
    if (kHardwareSynchronousSignals.count(name))
        luaL_errorL(L, "%s is a synchronous hardware signal and cannot be safely handled", name);

    // Always-available signals
    if (strcmp(name, "SIGINT") == 0)
        return SIGINT;
    if (strcmp(name, "SIGTERM") == 0)
        return SIGTERM;

    // Platform-conditional signals: return the signal number if available,
    // or -1 (no-op handle) if not defined on this platform.
    if (strcmp(name, "SIGHUP") == 0)
#ifdef SIGHUP
        return SIGHUP;
#else
        return -1;
#endif

    if (strcmp(name, "SIGQUIT") == 0)
#ifdef SIGQUIT
        return SIGQUIT;
#else
        return -1;
#endif

    if (strcmp(name, "SIGUSR1") == 0)
#ifdef SIGUSR1
        return SIGUSR1;
#else
        return -1;
#endif

    if (strcmp(name, "SIGUSR2") == 0)
#ifdef SIGUSR2
        return SIGUSR2;
#else
        return -1;
#endif

    if (strcmp(name, "SIGWINCH") == 0)
#ifdef SIGWINCH
        return SIGWINCH;
#else
        return -1;
#endif

    if (strcmp(name, "SIGPIPE") == 0)
#ifdef SIGPIPE
        return SIGPIPE;
#else
        return -1;
#endif

    if (strcmp(name, "SIGBREAK") == 0)
#ifdef SIGBREAK
        return SIGBREAK;
#else
        return -1;
#endif

    if (strcmp(name, "SIGALRM") == 0)
#ifdef SIGALRM
        return SIGALRM;
#else
        return -1;
#endif

    luaL_errorL(L, "unknown signal: %s", name);
}

std::string getSignalName(int signum)
{
    switch (signum)
    {
#ifdef SIGHUP
    case SIGHUP:
        return "SIGHUP";
#endif
    case SIGINT:
        return "SIGINT";
#ifdef SIGQUIT
    case SIGQUIT:
        return "SIGQUIT";
#endif
    case SIGILL:
        return "SIGILL";
#ifdef SIGTRAP
    case SIGTRAP:
        return "SIGTRAP";
#endif
    case SIGABRT:
        return "SIGABRT";
#ifdef SIGBUS
    case SIGBUS:
        return "SIGBUS";
#endif
    case SIGFPE:
        return "SIGFPE";
#ifdef SIGKILL
    case SIGKILL:
        return "SIGKILL";
#endif
#ifdef SIGUSR1
    case SIGUSR1:
        return "SIGUSR1";
#endif
    case SIGSEGV:
        return "SIGSEGV";
#ifdef SIGUSR2
    case SIGUSR2:
        return "SIGUSR2";
#endif
#ifdef SIGPIPE
    case SIGPIPE:
        return "SIGPIPE";
#endif
#ifdef SIGALRM
    case SIGALRM:
        return "SIGALRM";
#endif
    case SIGTERM:
        return "SIGTERM";
#ifdef SIGXCPU
    case SIGXCPU:
        return "SIGXCPU";
#endif
#ifdef SIGXFSZ
    case SIGXFSZ:
        return "SIGXFSZ";
#endif
#ifdef SIGVTALRM
    case SIGVTALRM:
        return "SIGVTALRM";
#endif
#ifdef SIGPROF
    case SIGPROF:
        return "SIGPROF";
#endif
#ifdef SIGSYS
    case SIGSYS:
        return "SIGSYS";
#endif
    default:
        return std::to_string(signum);
    }
}

SignalHandle::SignalHandle(uv_loop_t* loop, int signum, std::function<void()> callback)
    : callback(std::move(callback))
{
    if (signum < 0)
        return;

    uvHandle = std::make_unique<uv_signal_t>();
    uvHandle->data = this;

    int err = uv_signal_init(loop, uvHandle.get());
    if (err != 0)
    {
        uvHandle.reset();
        return;
    }

    err = uv_signal_start(
        uvHandle.get(),
        [](uv_signal_t* h, int)
        {
            auto* self = static_cast<SignalHandle*>(h->data);
            self->callback();
        },
        signum
    );

    if (err != 0)
    {
        uv_signal_stop(uvHandle.get());
        this->callback = nullptr;
        auto raw = uvHandle.release();

        uv_close(reinterpret_cast<uv_handle_t*>(raw), [](uv_handle_t* h) { delete reinterpret_cast<uv_signal_t*>(h); });
    }
}

void SignalHandle::close()
{
    if (isClosed)
        return;

    isClosed = true;

    if (!uvHandle)
        return;

    uv_signal_stop(uvHandle.get());
    callback = nullptr;
    auto raw = uvHandle.release();

    uv_close(
        reinterpret_cast<uv_handle_t*>(raw),
        [](uv_handle_t* h)
        {
            delete reinterpret_cast<uv_signal_t*>(h);
        }
    );
}

SignalHandle::~SignalHandle()
{
    close();
}

static int closeSignalHandle(lua_State* L)
{
    auto* handle = static_cast<SignalHandle*>(lua_touserdatatagged(L, 1, kSignalHandleTag));
    if (!handle)
        luaL_errorL(L, "invalid signal handle");

    handle->close();
    return 0;
}

int signalFunc(lua_State* L)
{
    const char* name = luaL_checkstring(L, 1);
    luaL_checktype(L, 2, LUA_TFUNCTION);

    int signum = resolveSignal(L, name);

    auto* runtime = getRuntime(L);
    auto callbackReference = std::make_shared<Ref>(L, 2);

    void* storage = lua_newuserdatataggedwithmetatable(L, sizeof(SignalHandle), kSignalHandleTag);
    new (storage) SignalHandle(
        getRuntimeLoop(L),
        signum,
        [runtime, callbackReference]()
        {
            runtime->scheduleLuauCallback(
                callbackReference,
                [](lua_State*) -> int
                {
                    return 0;
                }
            );
        }
    );

    return 1;
}

} // namespace process

void registerSignalHandle(lua_State* L)
{
    luaL_newmetatable(L, "SignalHandle");

    lua_pushcfunction(
        L,
        [](lua_State* L) -> int
        {
            const char* key = luaL_checkstring(L, 2);
            if (strcmp(key, "close") == 0)
            {
                lua_pushcfunction(L, process::closeSignalHandle, "SignalHandle.close");
                return 1;
            }
            return 0;
        },
        "SignalHandle.__index"
    );
    lua_setfield(L, -2, "__index");

    lua_pushstring(L, "SignalHandle");
    lua_setfield(L, -2, "__type");

    lua_setuserdatadtor(
        L,
        kSignalHandleTag,
        [](lua_State*, void* ud)
        {
            std::destroy_at(static_cast<process::SignalHandle*>(ud));
        }
    );

    lua_setuserdatametatable(L, kSignalHandleTag);
}
