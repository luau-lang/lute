#pragma once

#include "lute/memoryvfs.h"

#include "Luau/DenseHash.h"

#include <string>

class BundleVfs : public MemoryVfs
{
public:
    BundleVfs(Luau::DenseHashMap<std::string, std::string> luauConfigFiles, Luau::DenseHashMap<std::string, std::string> bundleMap);
};
