#pragma once

#include "lute/configresolver.h"
#include "lute/tcmoduleresolver.h"

#include "Luau/Frontend.h"

#include <optional>
#include <string>
#include <vector>

struct lua_State;

namespace Lute
{

// Analysis positions are zero-based UTF-8 byte offsets, as in Luau's AST.
struct AnalysisLocation
{
    std::string module;
    Luau::Location range;
};

struct AnalysisDiagnostic : AnalysisLocation
{
    std::string message;
    std::string code;
    bool warning = false;
};

struct AnalysisHover
{
    std::string type;
    Luau::Location range;
};

struct AnalysisBinding
{
    std::string name;
    Luau::Location range;
};

struct AnalysisCompletion
{
    std::string label;
    std::string kind;
    std::string detail;
    bool deprecated = false;
};

struct AnalysisSymbol
{
    std::string name;
    std::string kind;
    Luau::Location range;
    Luau::Location selection;
};

struct AnalysisSignature
{
    std::string label;
    std::vector<std::string> parameters;
    unsigned activeParameter = 0;
};

struct TypeCheckerOptions
{
    std::optional<std::string> rootPath;
    std::optional<std::string> configPath;
};

// Owns the frontend and all its type/AST arenas. Query results are value types,
// so callers can safely retain them across edits and subsequent checks.
class TypeChecker
{
public:
    explicit TypeChecker(const TypeCheckerOptions& options = {});

    static std::string moduleName(const std::string& path);
    void setSource(const std::string& path, std::optional<std::string> source);
    void invalidate(const std::string& path);
    std::optional<std::string> source(const std::string& path);

    std::vector<AnalysisDiagnostic> check(const std::string& path);
    std::optional<AnalysisHover> hover(const std::string& path, Luau::Position position);
    std::vector<AnalysisLocation> definition(const std::string& path, Luau::Position position);
    std::vector<AnalysisCompletion> complete(const std::string& path, Luau::Position position);
    std::vector<AnalysisLocation> references(const std::string& path, Luau::Position position, bool includeDeclaration);
    std::optional<AnalysisBinding> localBinding(const std::string& path, Luau::Position position);
    std::vector<AnalysisLocation> rename(const std::string& path, Luau::Position position, const std::string& newName);
    std::vector<AnalysisSymbol> symbols(const std::string& path);
    std::vector<AnalysisSignature> signatures(const std::string& path, Luau::Position position);

private:
    struct Reporter : LuteReporter
    {
        std::string errors;
        void reportError(const std::string& message) override;
        void reportOutput(const std::string& message) override;
    } reporter;

    Luau::LuteTypeCheckModuleResolver fileResolver;
    struct ConfigResolver : Luau::LuteConfigResolver
    {
        ConfigResolver();
        const Luau::Config& getConfig(const Luau::ModuleName& name, const Luau::TypeCheckLimits& limits) const override;
        mutable std::unordered_map<std::string, Luau::Config> definitionConfigs;
    } configResolver;
    Luau::Frontend frontend;

    Luau::ModulePtr checkedModule(const std::string& name);
};

} // namespace Lute

int newTypeChecker(lua_State* L);
void registerTypeChecker(lua_State* L);
