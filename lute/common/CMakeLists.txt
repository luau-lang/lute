add_library(Lute.Common STATIC)

target_sources(Lute.Common PRIVATE
    include/lute/common.h
    include/lute/fileutils.h
    include/lute/json.h
    include/lute/reporter.h
    include/lute/result.h
    include/lute/runtimesharedstate.h

    src/fileutils.cpp
    src/json.cpp
    src/runtimesharedstate.cpp
)

target_compile_features(Lute.Common PUBLIC cxx_std_17)
target_include_directories(Lute.Common PUBLIC include)
target_link_libraries(Lute.Common PRIVATE Luau.CLI.lib Luau.Common)
target_compile_options(Lute.Common PRIVATE ${LUTE_OPTIONS})

if(LUTE_EXTERN_C)
    target_compile_definitions(Lute.Common PUBLIC "LUTE_API=extern \"C\"")
endif()
