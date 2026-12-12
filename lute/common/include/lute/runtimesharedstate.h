#pragma once

#include <atomic>
#include <memory>

// State shared by every runtime in the process. Runtimes run on separate threads, so every field must be safe to
// use from any thread.
struct RuntimeSharedState
{
    // Gives each loaded .mounts.json file an ID that no other file in the process uses, in any runtime.
    std::atomic<size_t> nextMountsFileId = 1;

    static std::shared_ptr<RuntimeSharedState> get();
};
