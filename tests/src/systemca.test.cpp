#include "lute/system_ca.h"

#include "uv.h"

#include <optional>
#include <string>

#include "doctest.h"

namespace
{

struct ScopedEnvVar
{
    std::string name;
    std::optional<std::string> previous;

    explicit ScopedEnvVar(const char* varName)
        : name(varName)
    {
        std::string buf(256, '\0');
        size_t size = buf.size();
        int err = uv_os_getenv(varName, buf.data(), &size);
        if (err == UV_ENOBUFS)
        {
            buf.resize(size);
            err = uv_os_getenv(varName, buf.data(), &size);
        }
        if (err == 0)
        {
            buf.resize(size);
            previous = std::move(buf);
        }
    }

    ~ScopedEnvVar()
    {
        if (previous)
            uv_os_setenv(name.c_str(), previous->c_str());
        else
            uv_os_unsetenv(name.c_str());
    }
};

struct CAEnvGuard
{
    ScopedEnvVar curlCaBundle{"CURL_CA_BUNDLE"};
    ScopedEnvVar sslCertFile{"SSL_CERT_FILE"};
    ScopedEnvVar sslCertDir{"SSL_CERT_DIR"};

    CAEnvGuard()
    {
        uv_os_unsetenv("CURL_CA_BUNDLE");
        uv_os_unsetenv("SSL_CERT_FILE");
        uv_os_unsetenv("SSL_CERT_DIR");
    }
};

} // namespace

TEST_CASE("system_ca_curl_ca_bundle_overrides_ssl_cert_vars")
{
    CAEnvGuard guard;
    REQUIRE(uv_os_setenv("CURL_CA_BUNDLE", "/custom/bundle.pem") == 0);
    REQUIRE(uv_os_setenv("SSL_CERT_FILE", "/other/file.pem") == 0);
    REQUIRE(uv_os_setenv("SSL_CERT_DIR", "/other/certs") == 0);

    net::SystemCA ca = net::resolveSystemCA();
    CHECK(ca.caFile == "/custom/bundle.pem");
    CHECK(ca.caPath.empty());
    CHECK_FALSE(ca.useNativeCA);
}

TEST_CASE("system_ca_ssl_cert_file_replaces_platform_store")
{
    CAEnvGuard guard;
    REQUIRE(uv_os_setenv("SSL_CERT_FILE", "/custom/ca.pem") == 0);

    net::SystemCA ca = net::resolveSystemCA();
    CHECK(ca.caFile == "/custom/ca.pem");
    CHECK(ca.caPath.empty());
    CHECK_FALSE(ca.useNativeCA);
}

TEST_CASE("system_ca_ssl_cert_dir_replaces_platform_store")
{
    CAEnvGuard guard;
    REQUIRE(uv_os_setenv("SSL_CERT_DIR", "/custom/certs") == 0);

    net::SystemCA ca = net::resolveSystemCA();
    CHECK(ca.caFile.empty());
    CHECK(ca.caPath == "/custom/certs");
    CHECK_FALSE(ca.useNativeCA);
}

TEST_CASE("system_ca_ssl_cert_file_and_dir_both_honored")
{
    CAEnvGuard guard;
    REQUIRE(uv_os_setenv("SSL_CERT_FILE", "/custom/ca.pem") == 0);
    REQUIRE(uv_os_setenv("SSL_CERT_DIR", "/custom/certs") == 0);

    net::SystemCA ca = net::resolveSystemCA();
    CHECK(ca.caFile == "/custom/ca.pem");
    CHECK(ca.caPath == "/custom/certs");
    CHECK_FALSE(ca.useNativeCA);
}

TEST_CASE("system_ca_empty_env_vars_are_ignored")
{
    CAEnvGuard guard;
    uv_os_setenv("CURL_CA_BUNDLE", "");
    REQUIRE(uv_os_setenv("SSL_CERT_FILE", "/custom/ca.pem") == 0);

    net::SystemCA ca = net::resolveSystemCA();
    CHECK(ca.caFile == "/custom/ca.pem");
    CHECK(ca.caPath.empty());
    CHECK_FALSE(ca.useNativeCA);
}

TEST_CASE("system_ca_handles_long_env_value")
{
    CAEnvGuard guard;
    std::string longPath = "/" + std::string(400, 'a') + "/ca.pem";
    REQUIRE(uv_os_setenv("SSL_CERT_FILE", longPath.c_str()) == 0);

    net::SystemCA ca = net::resolveSystemCA();
    CHECK(ca.caFile == longPath);
    CHECK(ca.caPath.empty());
    CHECK_FALSE(ca.useNativeCA);
}

TEST_CASE("system_ca_unset_uses_platform_defaults")
{
    CAEnvGuard guard;

    net::SystemCA ca = net::resolveSystemCA();
#if defined(_WIN32)
    CHECK(ca.useNativeCA);
    CHECK(ca.caFile.empty());
    CHECK(ca.caPath.empty());
#elif defined(__APPLE__)
    CHECK_FALSE(ca.useNativeCA);
    CHECK(ca.caFile == "/etc/ssl/cert.pem");
    CHECK(ca.caPath.empty());
#elif defined(__linux__)
    CHECK_FALSE(ca.useNativeCA);
    CHECK((!ca.caFile.empty() || !ca.caPath.empty()));
#endif
}
