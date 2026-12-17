#include "lute/manifestfile.h"

#include <chrono>
#include <filesystem>
#include <fstream>

#include "doctest.h"

TEST_CASE("manifest_file_reads_the_opened_file")
{
    namespace fs = std::filesystem;
    auto nonce = std::chrono::steady_clock::now().time_since_epoch().count();
    auto directory = Lute::manifestDiskPath(fs::canonical(fs::temp_directory_path())) / ("lute-manifest-file-" + std::to_string(nonce));
    REQUIRE(fs::create_directory(directory));
    struct Cleanup
    {
        fs::path directory;
        ~Cleanup()
        {
            std::error_code error;
            fs::remove_all(directory, error);
        }
    } cleanup{directory};

    auto path = directory / "pkg.luau";
    std::ofstream(path) << "original";
    Lute::ManifestFile opened(path);
    CHECK(opened.path() == path);
    fs::rename(path, directory / "previous");
    std::ofstream(path) << "replacement";
    CHECK(opened.read(8) == "original");
    CHECK(Lute::ManifestFile(path).read(11) == "replacement");
}
