#include "lute/typechecker.h"

#include "lute/typedefinitions.h"

#include "Luau/AstQuery.h"
#include "Luau/Autocomplete.h"
#include "Luau/BuiltinDefinitions.h"
#include "Luau/Error.h"
#include "Luau/FileUtils.h"
#include "Luau/Lexer.h"
#include "Luau/Scope.h"
#include "Luau/ToString.h"
#include "Luau/TypePack.h"

#include <algorithm>
#include <cstring>
#include <stdexcept>
#include <unordered_set>

namespace Lute
{
namespace
{

Luau::FrontendOptions frontendOptions()
{
    Luau::FrontendOptions options;
    options.retainFullTypeGraphs = true;
    options.runLintChecks = true;
    return options;
}

std::string displayType(Luau::TypeId type)
{
    Luau::ToStringOptions options;
    options.functionTypeArguments = true;
    options.hideTableKind = true;
    options.maxTypeLength = 4096;
    options.maxTableLength = 4096;
    return Luau::toString(type, options);
}

Luau::AstLocal* localAt(const Luau::SourceModule& source, Luau::Position position)
{
    auto target = Luau::findExprOrLocalAtPosition(source, position);
    if (auto local = target.getLocal())
        return local;
    if (auto expr = target.getExpr())
        if (auto local = expr->as<Luau::AstExprLocal>())
            return local->local;

    // A module alias can also occur in a type annotation: module.ExportedType.
    auto ancestry = Luau::findAstAncestryOfPosition(source, position, true);
    if (!ancestry.empty())
        if (auto ref = ancestry.back()->as<Luau::AstTypeReference>(); ref && ref->prefixLocation && ref->prefixLocation->contains(position))
            return ref->prefixLocal;
    return nullptr;
}

std::optional<Luau::TypeId> localType(const Luau::Module& module, Luau::AstLocal* local)
{
    for (const auto& [_, scope] : module.scopes)
        if (auto binding = scope->bindings.find(local); binding != scope->bindings.end())
            return binding->second.typeId;
    return std::nullopt;
}

struct LocalReferences : Luau::AstVisitor
{
    Luau::AstLocal* target;
    std::vector<Luau::Location> locations;

    explicit LocalReferences(Luau::AstLocal* target)
        : target(target)
    {
    }

    bool visit(Luau::AstExprLocal* expr) override
    {
        if (expr->local == target)
            locations.push_back(expr->location);
        return true;
    }

    bool visit(Luau::AstType* type) override
    {
        return true;
    }

    bool visit(Luau::AstTypeReference* type) override
    {
        if (type->prefixLocal == target && type->prefixLocation)
            locations.push_back(*type->prefixLocation);
        return true;
    }
};

std::optional<AnalysisLocation> functionDefinition(Luau::TypeId type)
{
    const auto* function = Luau::get<Luau::FunctionType>(Luau::follow(type));
    if (!function || !function->definition || !function->definition->definitionModuleName)
        return std::nullopt;
    const auto& definition = *function->definition;
    const auto range = definition.originalNameLocation == Luau::Location{} ? definition.definitionLocation : definition.originalNameLocation;
    return AnalysisLocation{*definition.definitionModuleName, range};
}

std::optional<AnalysisLocation> propertyDefinition(
    Luau::TypeId type,
    const std::string& name,
    const std::string& module,
    std::unordered_set<Luau::TypeId>& visited
)
{
    type = Luau::follow(type);
    if (!visited.insert(type).second)
        return std::nullopt;

    if (const auto* table = Luau::get<Luau::TableType>(type))
    {
        if (auto it = table->props.find(name); it != table->props.end())
        {
            const Luau::Property& property = it->second;
            if (auto location = property.location ? property.location : property.typeLocation)
                return AnalysisLocation{table->definitionModuleName.empty() ? module : table->definitionModuleName, *location};
            if (auto type = property.readTy ? property.readTy : property.writeTy)
                return functionDefinition(*type);
        }
    }
    else if (const auto* metatable = Luau::get<Luau::MetatableType>(type))
    {
        if (auto result = propertyDefinition(metatable->table, name, module, visited))
            return result;
        if (const auto* table = Luau::get<Luau::TableType>(Luau::follow(metatable->metatable)))
        {
            auto index = table->props.find("__index");
            if (index != table->props.end() && index->second.readTy)
                return propertyDefinition(*index->second.readTy, name, module, visited);
        }
    }
    else if (const auto* intersection = Luau::get<Luau::IntersectionType>(type))
    {
        for (auto part : intersection->parts)
            if (auto result = propertyDefinition(part, name, module, visited))
                return result;
    }
    return std::nullopt;
}

struct SymbolVisitor : Luau::AstVisitor
{
    std::vector<AnalysisSymbol> result;

    bool visit(Luau::AstStatLocal* stat) override
    {
        for (size_t i = 0; i < stat->vars.size; ++i)
        {
            bool function = i < stat->values.size && stat->values.data[i]->is<Luau::AstExprFunction>();
            auto local = stat->vars.data[i];
            result.push_back({local->name.value, function ? "function" : "variable", stat->location, local->location});
        }
        return true;
    }

    bool visit(Luau::AstStatLocalFunction* stat) override
    {
        result.push_back({stat->name->name.value, "function", stat->location, stat->name->location});
        return true;
    }

    bool visit(Luau::AstStatFunction* stat) override
    {
        Luau::AstName name = Luau::getIdentifier(stat->name);
        if (name.value)
        {
            auto index = stat->name->as<Luau::AstExprIndexName>();
            result.push_back({name.value, "function", stat->location, index ? index->indexLocation : stat->name->location});
        }
        return true;
    }

    bool visit(Luau::AstStatTypeAlias* stat) override
    {
        result.push_back({stat->name.value, "type", stat->location, stat->nameLocation});
        return false;
    }

    bool visit(Luau::AstStatTypeFunction* stat) override
    {
        result.push_back({stat->name.value, "function", stat->location, stat->nameLocation});
        return false;
    }
};

bool isIdentifier(const std::string& name)
{
    auto alpha = [](char c)
    {
        return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
    };
    if (name.empty() || !alpha(name.front()))
        return false;
    for (char c : name)
        if (!alpha(c) && !(c >= '0' && c <= '9'))
            return false;
    return !Luau::Lexer::isReserved(name) && name != "continue";
}

size_t sourceOffset(const std::string& source, Luau::Position position)
{
    size_t offset = 0;
    for (unsigned line = 0; line < position.line; ++line)
    {
        auto newline = source.find('\n', offset);
        if (newline == std::string::npos)
            return source.size();
        offset = newline + 1;
    }
    return std::min(offset + position.column, source.size());
}

unsigned activeArgument(const Luau::AstExprCall& call, Luau::Position position, const std::string& source)
{
    unsigned argument = 0;
    const Luau::AstExpr* previous = nullptr;
    for (size_t i = 0; i < call.args.size; ++i)
    {
        auto arg = call.args.data[i];
        if (position < arg->location.begin)
            break;
        argument = unsigned(i);
        previous = arg;
    }
    if (previous && previous->location.end < position)
    {
        size_t start = sourceOffset(source, previous->location.end);
        size_t end = sourceOffset(source, position);
        Luau::Allocator allocator;
        Luau::AstNameTable names(allocator);
        Luau::Lexer lexer(source.data() + start, end - start, names);
        // Only a separator advances to the next argument. Whitespace and
        // comments (even comments containing commas) remain on the current one.
        if (lexer.next().type == ',')
            ++argument;
    }
    return argument;
}

} // namespace

TypeChecker::ConfigResolver::ConfigResolver()
    : Luau::LuteConfigResolver(Luau::Mode::Strict)
{
}

const Luau::Config& TypeChecker::ConfigResolver::getConfig(const Luau::ModuleName& name, const Luau::TypeCheckLimits& limits) const
{
    const auto& config = Luau::LuteConfigResolver::getConfig(name, limits);
    if (name == "@luau" || (name.size() >= 7 && name.compare(name.size() - 7, 7, ".d.luau") == 0) ||
        (name.size() >= 6 && name.compare(name.size() - 6, 6, ".d.lua") == 0))
    {
        auto [it, inserted] = definitionConfigs.try_emplace(name, config);
        if (inserted)
        {
            it->second.mode = Luau::Mode::Definition;
            it->second.parseOptions.allowDeclarationSyntax = true;
        }
        return it->second;
    }
    return config;
}

void TypeChecker::Reporter::reportError(const std::string& message)
{
    errors += message;
}

void TypeChecker::Reporter::reportOutput(const std::string& message)
{
    errors += message;
}

TypeChecker::TypeChecker(const TypeCheckerOptions& options)
    : fileResolver(reporter)
    , frontend(Luau::SolverMode::New, &fileResolver, &configResolver, frontendOptions())
{
    Luau::registerBuiltinGlobals(frontend, frontend.globals);
    auto configPath = options.configPath ? std::optional<std::string>{moduleName(*options.configPath)} : std::nullopt;
    auto rootPath = options.rootPath ? std::optional<std::string>{moduleName(*options.rootPath)} : std::nullopt;
    if (loadTypeDefinitions(frontend, reporter, configPath, rootPath))
        throw std::runtime_error(reporter.errors);
    reporter.errors.clear();
    Luau::freeze(frontend.globals.globalTypes);
}

std::string TypeChecker::moduleName(const std::string& path)
{
    if (path.empty())
        throw std::invalid_argument("module path must not be empty");
    if (path[0] == '@')
        return path;
    if (isAbsolutePath(path))
        return normalizePath(path);
    auto cwd = getCurrentWorkingDirectory();
    if (!cwd)
        throw std::runtime_error("could not determine the current directory");
    return normalizePath(joinPaths(*cwd, path));
}

void TypeChecker::setSource(const std::string& path, std::optional<std::string> source)
{
    const std::string name = moduleName(path);
    if (source)
        fileResolver.sourceOverrides[name] = std::move(*source);
    else
        fileResolver.sourceOverrides.erase(name);
    invalidate(name);
}

void TypeChecker::invalidate(const std::string& path)
{
    const std::string name = moduleName(path);
    // A newly created/deleted file can change require resolution (including
    // ambiguity), even for modules that did not previously depend on it.
    if (!frontend.getSourceModule(name) || !fileResolver.sourceOverrides.count(name))
        frontend.clear();
    else
        frontend.markDirty(name);
    fileResolver.sourceCache.clear();
    configResolver.configCache.clear();
    configResolver.configErrors.clear();
    configResolver.definitionConfigs.clear();
}

std::optional<std::string> TypeChecker::source(const std::string& path)
{
    auto result = fileResolver.readSource(moduleName(path));
    return result ? std::optional<std::string>{result->source} : std::nullopt;
}

Luau::ModulePtr TypeChecker::checkedModule(const std::string& name)
{
    reporter.errors.clear();
    try
    {
        frontend.check(name);
    }
    catch (...)
    {
        frontend.clear();
        throw;
    }
    return frontend.moduleResolver.getModule(name);
}

std::vector<AnalysisDiagnostic> TypeChecker::check(const std::string& path)
{
    const std::string name = moduleName(path);
    std::vector<AnalysisDiagnostic> diagnostics;
    auto module = checkedModule(name);
    if (!module)
    {
        diagnostics.push_back({{name, {}}, "Could not read module", "FileError"});
        return diagnostics;
    }
    for (const auto& error : module->errors)
    {
        diagnostics.push_back(
            {{name, error.location},
             Luau::toString(error, Luau::TypeErrorToStringOptions{&fileResolver}),
             Luau::get_if<Luau::SyntaxError>(&error.data) ? "SyntaxError" : "TypeError"}
        );
    }
    // The frontend folds parse errors into the CheckResult, not Module::errors.
    if (auto result = frontend.getCheckResult(name, false))
    {
        diagnostics.clear();
        for (const auto& error : result->errors)
            if (error.moduleName == name)
                diagnostics.push_back(
                    {{name, error.location},
                     Luau::toString(error, Luau::TypeErrorToStringOptions{&fileResolver}),
                     Luau::get_if<Luau::SyntaxError>(&error.data) ? "SyntaxError" : "TypeError"}
                );
        for (const auto& warning : result->lintResult.errors)
            diagnostics.push_back({{name, warning.location}, warning.text, Luau::LintWarning::getName(warning.code)});
        for (const auto& warning : result->lintResult.warnings)
            diagnostics.push_back({{name, warning.location}, warning.text, Luau::LintWarning::getName(warning.code), true});
    }
    for (const auto& [config, error] : configResolver.configErrors)
        diagnostics.push_back({{config, {}}, error, "ConfigError"});
    return diagnostics;
}

std::optional<AnalysisHover> TypeChecker::hover(const std::string& path, Luau::Position position)
{
    const std::string name = moduleName(path);
    auto module = checkedModule(name);
    auto source = frontend.getSourceModule(name);
    if (!module || !source || Luau::isWithinComment(*source, position))
        return std::nullopt;

    auto target = Luau::findExprOrLocalAtPosition(*source, position);
    std::optional<Luau::TypeId> type;
    auto range = target.getLocation();
    if (auto local = target.getLocal())
        type = localType(*module, local);
    else if (auto expr = target.getExpr())
    {
        if (auto found = module->astTypes.find(expr))
            type = *found;
        if (auto index = expr->as<Luau::AstExprIndexName>())
            range = index->indexLocation;
    }

    auto ancestry = Luau::findAstAncestryOfPosition(*source, position, true);
    if (!ancestry.empty())
        if (auto node = ancestry.back()->asType())
            if (auto found = module->astResolvedTypes.find(node))
            {
                type = *found;
                range = node->location;
            }
    if (type && range)
        return AnalysisHover{displayType(*type), *range};
    return std::nullopt;
}

std::vector<AnalysisLocation> TypeChecker::definition(const std::string& path, Luau::Position position)
{
    const std::string name = moduleName(path);
    auto module = checkedModule(name);
    auto source = frontend.getSourceModule(name);
    if (!module || !source || Luau::isWithinComment(*source, position))
        return {};

    if (auto local = localAt(*source, position))
        return {{name, local->location}};

    auto ancestry = Luau::findAstAncestryOfPosition(*source, position, true);
    for (auto it = ancestry.rbegin(); it != ancestry.rend(); ++it)
    {
        if (auto ref = (*it)->as<Luau::AstTypeReference>())
        {
            auto scope = Luau::findScopeAtPosition(*module, position);
            if (ref->prefix)
            {
                for (; scope; scope = scope->parent)
                {
                    auto imported = scope->importedModules.find(ref->prefix->value);
                    if (imported == scope->importedModules.end())
                        continue;
                    auto target = frontend.moduleResolver.getModule(imported->second);
                    if (target && target->hasModuleScope())
                    {
                        auto& locations = target->getModuleScope()->typeAliasNameLocations;
                        if (auto location = locations.find(ref->name.value); location != locations.end())
                            return {{imported->second, location->second}};
                    }
                    break;
                }
            }
            else
            {
                for (; scope; scope = scope->parent)
                    if (auto location = scope->typeAliasNameLocations.find(ref->name.value); location != scope->typeAliasNameLocations.end())
                        return {{name, location->second}};
            }
            return {};
        }

        if (auto call = (*it)->as<Luau::AstExprCall>(); call && call->args.size == 1 && call->args.data[0]->location.contains(position))
        {
            auto global = call->func->as<Luau::AstExprGlobal>();
            if (global && std::strcmp(global->name.value, "require") == 0)
            {
                Luau::ModuleInfo context{name};
                if (auto target = fileResolver.resolveModule(&context, call->args.data[0], {}))
                    return {{target->name, {}}};
            }
        }

        Luau::AstExpr* object = nullptr;
        Luau::AstExpr* propertyExpr = nullptr;
        std::string propertyName;
        if (auto index = (*it)->as<Luau::AstExprIndexName>(); index && index->indexLocation.contains(position))
        {
            object = index->expr;
            propertyExpr = index;
            propertyName = index->index.value;
        }
        else if (auto index = (*it)->as<Luau::AstExprIndexExpr>(); index && index->index->location.contains(position))
        {
            if (auto key = index->index->as<Luau::AstExprConstantString>())
            {
                object = index->expr;
                propertyExpr = index;
                propertyName.assign(key->value.data, key->value.size);
            }
        }
        if (object)
        {
            if (auto type = module->astTypes.find(object))
            {
                std::unordered_set<Luau::TypeId> visited;
                if (auto target = propertyDefinition(*type, propertyName, name, visited))
                    return {*target};
            }
            if (auto type = module->astTypes.find(propertyExpr))
                if (auto target = functionDefinition(*type))
                    return {*target};
            return {};
        }

        if (auto global = (*it)->as<Luau::AstExprGlobal>())
        {
            if (auto type = module->astTypes.find(global))
                if (auto target = functionDefinition(*type))
                    return {*target};
            if (auto binding = Luau::tryGetGlobalBinding(frontend.globals, global->name.value); binding && binding->documentationSymbol)
            {
                const std::string& symbol = *binding->documentationSymbol;
                auto separator = symbol.rfind("/global/");
                if (separator != std::string::npos)
                {
                    const std::string definitionModule = symbol.substr(0, separator);
                    if (fileResolver.readSource(definitionModule))
                    {
                        frontend.parse(definitionModule);
                        if (auto declarations = frontend.getSourceModule(definitionModule))
                            for (auto stat : declarations->root->body)
                                if (auto declaration = stat->as<Luau::AstStatDeclareGlobal>(); declaration && declaration->name == global->name.value)
                                    return {{definitionModule, declaration->nameLocation}};
                    }
                }
            }
            return {};
        }
    }
    return {};
}

std::vector<AnalysisCompletion> TypeChecker::complete(const std::string& path, Luau::Position position)
{
    const std::string name = moduleName(path);
    if (!checkedModule(name))
        return {};
    auto result = Luau::autocomplete(frontend, name, position, {});
    std::vector<AnalysisCompletion> completions;
    for (const auto& [label, entry] : result.entryMap)
    {
        std::string kind;
        switch (entry.kind)
        {
        case Luau::AutocompleteEntryKind::Keyword:
            kind = "keyword";
            break;
        case Luau::AutocompleteEntryKind::Type:
            kind = "type";
            break;
        case Luau::AutocompleteEntryKind::Module:
            kind = "module";
            break;
        case Luau::AutocompleteEntryKind::String:
            kind = "string";
            break;
        case Luau::AutocompleteEntryKind::Property:
            kind = "property";
            break;
        case Luau::AutocompleteEntryKind::GeneratedFunction:
            continue;
        default:
            kind = "variable";
            break;
        }
        if (entry.type && Luau::get<Luau::FunctionType>(Luau::follow(*entry.type)))
            kind = "function";
        completions.push_back({label, kind, entry.type ? displayType(*entry.type) : "", entry.deprecated});
    }
    std::sort(
        completions.begin(),
        completions.end(),
        [](const auto& a, const auto& b)
        {
            return a.label < b.label;
        }
    );
    return completions;
}

std::vector<AnalysisLocation> TypeChecker::references(const std::string& path, Luau::Position position, bool includeDeclaration)
{
    const std::string name = moduleName(path);
    auto module = checkedModule(name);
    auto source = frontend.getSourceModule(name);
    if (!module || !source)
        return {};
    auto local = localAt(*source, position);
    if (!local)
        return {};
    LocalReferences visitor(local);
    source->root->visit(&visitor);
    if (includeDeclaration)
        visitor.locations.push_back(local->location);
    std::sort(
        visitor.locations.begin(),
        visitor.locations.end(),
        [](auto a, auto b)
        {
            return a.begin < b.begin;
        }
    );
    std::vector<AnalysisLocation> result;
    for (auto location : visitor.locations)
        result.push_back({name, location});
    return result;
}

std::optional<AnalysisBinding> TypeChecker::localBinding(const std::string& path, Luau::Position position)
{
    const std::string name = moduleName(path);
    if (!checkedModule(name))
        return std::nullopt;
    auto source = frontend.getSourceModule(name);
    auto local = source ? localAt(*source, position) : nullptr;
    if (!local || local->isExported)
        return std::nullopt;
    auto contents = fileResolver.readSource(name);
    if (!contents)
        return std::nullopt;
    size_t start = sourceOffset(contents->source, local->location.begin);
    size_t end = sourceOffset(contents->source, local->location.end);
    // Implicit method self has a synthetic declaration location. There is no
    // identifier to edit there, unlike an explicitly declared local named self.
    if (contents->source.substr(start, end - start) != local->name.value)
        return std::nullopt;
    auto target = Luau::findExprOrLocalAtPosition(*source, position);
    auto range = target.getLocation().value_or(local->location);
    auto ancestry = Luau::findAstAncestryOfPosition(*source, position, true);
    if (!ancestry.empty())
        if (auto ref = ancestry.back()->as<Luau::AstTypeReference>(); ref && ref->prefixLocation)
            range = *ref->prefixLocation;
    return AnalysisBinding{local->name.value, range};
}

std::vector<AnalysisLocation> TypeChecker::rename(const std::string& path, Luau::Position position, const std::string& newName)
{
    if (!isIdentifier(newName))
        throw std::invalid_argument("newName must be a Luau identifier, not a keyword");
    if (!localBinding(path, position))
        throw std::invalid_argument("only local bindings can be renamed");
    const std::string name = moduleName(path);
    auto module = frontend.moduleResolver.getModule(name);
    auto source = frontend.getSourceModule(name);
    auto target = localAt(*source, position);
    // Be conservative about capture: reject an existing name anywhere in the
    // file, including globals. This also covers nested scopes and annotations.
    struct Names : Luau::AstVisitor
    {
        const std::string& name;
        Luau::AstLocal* target;
        bool conflict = false;
        Names(const std::string& name, Luau::AstLocal* target)
            : name(name)
            , target(target)
        {
        }
        bool visit(Luau::AstType* type) override
        {
            return true;
        }
        bool visit(Luau::AstExprGlobal* expr) override
        {
            conflict |= name == expr->name.value;
            return true;
        }
        bool visit(Luau::AstExprLocal* expr) override
        {
            conflict |= expr->local != target && name == expr->local->name.value;
            return true;
        }
    } names(newName, target);
    source->root->visit(&names);
    for (const auto& [_, scope] : module->scopes)
        for (const auto& [symbol, binding] : scope->bindings)
            if (symbol.local != target && symbol.c_str() == newName)
                names.conflict = true;
    if (names.conflict)
        throw std::invalid_argument("newName conflicts with an existing binding");
    return references(name, position, true);
}

std::vector<AnalysisSymbol> TypeChecker::symbols(const std::string& path)
{
    const std::string name = moduleName(path);
    checkedModule(name);
    auto source = frontend.getSourceModule(name);
    if (!source)
        return {};
    SymbolVisitor visitor;
    source->root->visit(&visitor);
    return std::move(visitor.result);
}

std::vector<AnalysisSignature> TypeChecker::signatures(const std::string& path, Luau::Position position)
{
    const std::string name = moduleName(path);
    auto module = checkedModule(name);
    auto source = frontend.getSourceModule(name);
    if (!module || !source || Luau::isWithinComment(*source, position))
        return {};
    auto ancestry = Luau::findAncestryAtPositionForAutocomplete(*source, position);
    Luau::AstExprCall* call = nullptr;
    for (auto it = ancestry.rbegin(); it != ancestry.rend(); ++it)
        if (auto candidate = (*it)->as<Luau::AstExprCall>(); candidate && candidate->argLocation.containsClosed(position))
        {
            call = candidate;
            break;
        }
    if (!call)
        return {};
    auto type = module->astOriginalCallTypes.find(call);
    if (!type)
        type = module->astTypes.find(call->func);
    if (!type)
        return {};
    std::vector<Luau::TypeId> overloads{Luau::follow(*type)};
    if (auto intersection = Luau::get<Luau::IntersectionType>(overloads.front()))
        overloads = intersection->parts;
    auto contents = fileResolver.readSource(name);
    unsigned argument = contents ? activeArgument(*call, position, contents->source) : 0;
    std::vector<AnalysisSignature> result;
    for (auto overload : overloads)
    {
        auto function = Luau::get<Luau::FunctionType>(Luau::follow(overload));
        if (!function)
            continue;
        AnalysisSignature signature;
        Luau::ToStringOptions options;
        options.functionTypeArguments = true;
        options.hideFunctionSelfArgument = call->self;
        signature.label = Luau::toString(overload, options);
        auto [head, tail] = Luau::flatten(function->argTypes);
        size_t first = call->self && !head.empty() ? 1 : 0;
        for (size_t i = first; i < head.size(); ++i)
        {
            std::string label = displayType(head[i]);
            if (i < function->argNames.size() && function->argNames[i])
                label = function->argNames[i]->name + ": " + label;
            signature.parameters.push_back(std::move(label));
        }
        if (tail && Luau::isVariadic(function->argTypes))
            signature.parameters.push_back(Luau::toString(*tail));
        signature.activeParameter = signature.parameters.empty() ? 0 : std::min(argument, unsigned(signature.parameters.size() - 1));
        result.push_back(std::move(signature));
    }
    return result;
}

} // namespace Lute
