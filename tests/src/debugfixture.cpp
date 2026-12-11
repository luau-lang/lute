#include "debugfixture.h"

#include "lute/runtime.h"

#include <string>

#include "luteprojectroot.h"

std::string getDebugFixturePath(const std::string& name)
{
    return getLuteProjectRootAbsolute() + "/tests/src/debug/" + name;
}

DebugFixture::DebugFixture()
    : runtime(std::make_unique<Runtime>(getReporter(), MountTable{RuntimeSharedState::get()}))
{
    setupState(*runtime, nullptr);
    exitFuture = exitPromise.get_future();
    config.onExit = [this](bool success)
    {
        exitPromise.set_value(success);
    };
}
