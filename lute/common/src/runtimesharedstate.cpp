#include "lute/runtimesharedstate.h"

std::shared_ptr<RuntimeSharedState> RuntimeSharedState::get()
{
    static std::shared_ptr<RuntimeSharedState> instance = std::make_shared<RuntimeSharedState>();
    return instance;
}
