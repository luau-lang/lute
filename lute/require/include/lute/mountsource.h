#pragma once

#include "lute/mounttable.h"

#include <optional>
#include <string>
#include <string_view>

// The part of a mounted chunkname after the "@", such as "(1) MySQL/src/init" for the file src/init.luau inside
// the mount MySQL, from the .mounts.json file with ID 1.
struct MountIdentifier
{
    size_t id = 0;
    std::string_view key;
    std::optional<std::string_view> path;
};

// Returns nullopt for anything that isn't a mount identifier, such as a plain file path.
std::optional<MountIdentifier> parseMountIdentifier(std::string_view identifier);

std::optional<std::string> resolveMountSource(const LoadedMountsFile& entry, const Mount& mount);
std::string getMountRoot(std::string source);
bool isInsideMountSource(const LoadedMountsFile& entry, std::string_view path);
