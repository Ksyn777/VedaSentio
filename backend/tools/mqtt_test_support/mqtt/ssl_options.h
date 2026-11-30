#pragma once
namespace mqtt {
class ssl_options_builder {
public:
    ssl_options_builder& trust_store(const std::string&) { return *this; }
    ssl_options_builder& enable_server_cert_auth(bool) { return *this; }
    ssl_options_builder& verify(bool) { return *this; }
    int finalize() const { return 0; }
};
}
