#include "lute/system_ca.h"

#include "lute/uvutils.h"

#include "curl/curl.h"

#include <string>
#include <utility>

#if defined(__linux__)
#include <iterator>

#include <sys/stat.h>
#endif

namespace net
{

namespace
{

// libcurl does not read these environment variables itself; the curl CLI does,
// in this order: CURL_CA_BUNDLE replaces the CA file and skips the other two;
// otherwise SSL_CERT_FILE is the CA file and SSL_CERT_DIR is the CA directory.
// Match that so enterprise and custom bundles replace the platform defaults.
std::pair<std::string, std::string> caFromEnv()
{
    std::string bundle = uvutils::getEnvVar("CURL_CA_BUNDLE").value_or("");
    if (!bundle.empty())
        return {std::move(bundle), {}};

    return {uvutils::getEnvVar("SSL_CERT_FILE").value_or(""), uvutils::getEnvVar("SSL_CERT_DIR").value_or("")};
}

#if defined(__linux__)

// Mirrors the lists in Go's crypto/x509/root_linux.go.
constexpr const char* kCAFiles[] = {
    "/etc/ssl/certs/ca-certificates.crt",                // Debian/Ubuntu/Gentoo etc.
    "/etc/pki/tls/certs/ca-bundle.crt",                  // Fedora/RHEL 6
    "/etc/ssl/ca-bundle.pem",                            // OpenSUSE
    "/etc/pki/tls/cacert.pem",                           // OpenELEC
    "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem", // CentOS/RHEL 7
    "/etc/ssl/cert.pem",                                 // Alpine Linux
};

constexpr const char* kCADirs[] = {
    "/etc/ssl/certs",     // SLES10/SLES11
    "/etc/pki/tls/certs", // Fedora/RHEL
};

const char* findPath(const char* const* paths, size_t count, bool wantDir)
{
    struct stat st;
    for (size_t i = 0; i < count; ++i)
    {
        if (::stat(paths[i], &st) != 0)
            continue;
        if (wantDir ? S_ISDIR(st.st_mode) : S_ISREG(st.st_mode))
            return paths[i];
    }
    return nullptr;
}

#endif

} // namespace

SystemCA resolveSystemCA()
{
    auto [caFile, caPath] = caFromEnv();
    if (!caFile.empty() || !caPath.empty())
        return {std::move(caFile), std::move(caPath), false};

#if defined(_WIN32)
    return {{}, {}, true};
#elif defined(__APPLE__)
    // macOS 12+ always ships /etc/ssl/cert.pem.
    return {"/etc/ssl/cert.pem", {}, false};
#elif defined(__linux__)
    static const char* defaultCaFile = findPath(kCAFiles, std::size(kCAFiles), false);
    static const char* defaultCaPath = findPath(kCADirs, std::size(kCADirs), true);
    return {defaultCaFile ? defaultCaFile : "", defaultCaPath ? defaultCaPath : "", false};
#else
    return {};
#endif
}

void applySystemCA(CURL* curl)
{
    const SystemCA ca = resolveSystemCA();
    if (ca.useNativeCA)
    {
        curl_easy_setopt(curl, CURLOPT_SSL_OPTIONS, CURLSSLOPT_NATIVE_CA);
        return;
    }

    if (!ca.caFile.empty())
        curl_easy_setopt(curl, CURLOPT_CAINFO, ca.caFile.c_str());
    if (!ca.caPath.empty())
        curl_easy_setopt(curl, CURLOPT_CAPATH, ca.caPath.c_str());
}

} // namespace net
