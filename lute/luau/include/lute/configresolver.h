#pragma once

#include "Luau/Config.h"
#include "Luau/ConfigResolver.h"
#include "Luau/DenseHash.h"

class MountTable;
struct LoadedMountsFile;

namespace Luau
{

// Based on LuteConfigResolver in tc.cpp.
struct LuteConfigResolver : Luau::ConfigResolver
{
    Luau::Config defaultConfig;
    mutable std::unordered_map<std::string, Luau::Config> configCache;
    mutable std::unordered_map<std::string, std::unordered_map<std::string, Luau::Config>> mountConfigCaches;
    mutable std::vector<std::pair<std::string, std::string>> configErrors;
    mutable Luau::DenseHashSet<size_t> reportedMountsFiles;

    LuteConfigResolver(Luau::Mode mode, MountTable& mountTable);

    MountTable& mountTable;

    const Luau::Config& getConfig(const Luau::ModuleName& name, const TypeCheckLimits& limits) const override;

    const Luau::Config& readConfigRec(const std::string& path, const std::string& boundary = "") const;
    void reportMountsErrors(const LoadedMountsFile* entry) const;
};

} // namespace Luau
