#pragma once

#include "lute/reporter.h"

#include "Luau/DenseHash.h"
#include "Luau/FileResolver.h"

#include <optional>
#include <string>

namespace Luau
{

// Based on CliFileResolver in Analyze.cpp.
struct LuteTypeCheckModuleResolver : Luau::FileResolver
{
    LuteTypeCheckModuleResolver(LuteReporter& reporter);

    std::optional<Luau::SourceCode> readSource(const Luau::ModuleName& name) override;

    // We are currently resolving modules and requires only, and will add support for Roblox globals / types in a subsequent PR.
    std::optional<Luau::ModuleInfo> resolveModule(const Luau::ModuleInfo* context, Luau::AstExpr* node, const TypeCheckLimits& limits) override;
    std::string getHumanReadableModuleName(const Luau::ModuleName& name) const override;

    // Registers a file passed on the command line, so that a require of the same file resolves to this name
    // and the frontend checks and reports the file once.
    void addCommandLineModule(const Luau::ModuleName& name);

    Luau::DenseHashMap<std::string, std::string> sourceCache;
    // Maps the absolute path of each file passed on the command line to the name it was passed as.
    Luau::DenseHashMap<std::string, Luau::ModuleName> commandLineModules;
    LuteReporter& reporter;
};

} // namespace Luau
