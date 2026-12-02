#pragma once

#include <string_view>
#include <vector>

enum class StdLibModuleType
{
    Module,
    Directory,
    NotFound,
};

struct StdLibModuleResult
{
    StdLibModuleType type;
    std::string_view contents;
};

struct StdLibFile
{
    std::string_view path;
    std::string_view contents;
};

StdLibModuleResult getStdLibModule(std::string_view path);
std::vector<StdLibFile> getStdLibFiles();
