#pragma once

#include "lua.h"

#include "uv.h"

#include <functional>
#include <memory>
#include <string>

struct Runtime;

namespace process
{

struct SignalHandle
{
    SignalHandle(uv_loop_t* loop, int signum, std::function<void()> callback);


    ~SignalHandle();

    void close();

private:
    std::function<void()> callback;
    bool isClosed = false;
    std::unique_ptr<uv_signal_t> uvHandle;
};

// Returns the name of a signal, such as "SIGSEGV", or its number as a string if it has no portable name.
std::string getSignalName(int signum);

int signalFunc(lua_State* L);

} // namespace process

void registerSignalHandle(lua_State* L);
