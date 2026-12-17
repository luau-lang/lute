#pragma once

#include <string>

typedef void CURL;

namespace net
{

struct SystemCA
{
    std::string caFile;
    std::string caPath;
    bool useNativeCA = false;
};

// Resolves the CA trust store configuration from environment variables or platform defaults.
SystemCA resolveSystemCA();

// Configures `curl` to use the resolved CA trust store.
void applySystemCA(CURL* curl);

} // namespace net
