#pragma once

typedef void CURL;

namespace net
{

// Configures `curl` to use the CA bundle named by CURL_CA_BUNDLE, SSL_CERT_FILE,
// or SSL_CERT_DIR if set, otherwise the operating system's trusted CA store.
void applySystemCA(CURL* curl);

} // namespace net
