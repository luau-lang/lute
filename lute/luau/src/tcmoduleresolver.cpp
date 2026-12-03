#include "lute/tcmoduleresolver.h"

#include "lute/batteriesvfs.h"
#include "lute/lutevfs.h"
#include "lute/resolvemodule.h"
#include "lute/stdlibvfs.h"

#include "Luau/Ast.h"
#include "Luau/BuiltinDefinitions.h"
#include "Luau/FileUtils.h"

namespace Luau
{

LuteTypeCheckModuleResolver::LuteTypeCheckModuleResolver(LuteReporter& reporter)
    : reporter(reporter)
{
}

std::optional<Luau::SourceCode> LuteTypeCheckModuleResolver::readSource(const Luau::ModuleName& name)
{
    if (auto it = sourceOverrides.find(name); it != sourceOverrides.end())
        return Luau::SourceCode{it->second, Luau::SourceCode::Module};

    if (name == "-")
    {
        std::optional<std::string> source = readStdin();
        if (!source)
            return std::nullopt;
        return Luau::SourceCode{*source, Luau::SourceCode::Script};
    }

    if (const std::string* source = sourceCache.find(name))
        return Luau::SourceCode{*source, Luau::SourceCode::Module};

    if (name == "@luau")
        return Luau::SourceCode{Luau::getBuiltinDefinitionSource(), Luau::SourceCode::Module};

    std::optional<std::string> embedded;
    if (name.compare(0, 5, "@std/") == 0)
        embedded = StdLibVfs{}.getContents(name);
    else if (name.compare(0, 6, "@lute/") == 0)
        embedded = LuteVfs{}.getContents(name);
    else if (name.compare(0, 11, "@batteries/") == 0)
        embedded = BatteriesVfs{}.getContents(name);
    if (embedded)
        return Luau::SourceCode{std::move(*embedded), Luau::SourceCode::Module};

    if (std::optional<std::string> source = readFile(name))
        return Luau::SourceCode{*source, Luau::SourceCode::Module};

    return std::nullopt;
}

// We are currently resolving modules and requires only, and will add support for Roblox globals / types in a subsequent PR.
std::optional<Luau::ModuleInfo> LuteTypeCheckModuleResolver::resolveModule(
    const Luau::ModuleInfo* context,
    Luau::AstExpr* node,
    const TypeCheckLimits& limits
)
{
    if (!context)
        return std::nullopt;

    if (auto expr = node->as<Luau::AstExprConstantString>())
    {
        std::string requirePath(expr->value.data, expr->value.size);

        std::string error;
        std::string requirerChunkname = context->name;
        if (requirerChunkname.empty() || requirerChunkname[0] != '@')
            requirerChunkname = "@" + requirerChunkname;

        std::optional<ResolvedModule> resolved = ::resolveForTypeCheck(requirePath, std::move(requirerChunkname), &error, &sourceOverrides);
        if (!resolved)
        {
            reporter.formatError("Failed to resolve require: %s\n", error.c_str());
            return std::nullopt;
        }

        sourceCache[resolved->path] = resolved->source;

        return Luau::ModuleInfo{resolved->path};
    }

    return std::nullopt;
}

std::string LuteTypeCheckModuleResolver::getHumanReadableModuleName(const Luau::ModuleName& name) const
{
    if (name == "-")
        return "stdin";
    return name;
}

} // namespace Luau
