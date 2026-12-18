add_library(Lute.Mounts STATIC)

target_sources(Lute.Mounts PRIVATE
    include/lute/mountsfile.h
    include/lute/mounttable.h

    src/mountsfile.cpp
    src/mounttable.cpp
)

target_compile_features(Lute.Mounts PUBLIC cxx_std_17)
target_include_directories(Lute.Mounts PUBLIC include)
target_link_libraries(Lute.Mounts PUBLIC Luau.Common Lute.Common PRIVATE Luau.CLI.lib Luau.Config Luau.VM)
target_compile_options(Lute.Mounts PRIVATE ${LUTE_OPTIONS})
