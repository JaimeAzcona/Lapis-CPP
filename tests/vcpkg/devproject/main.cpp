// Lapis++ test fixture: a .dev project using three vcpkg packages (fmt, nlohmann-json, OpenSSL).
#include <fmt/format.h>
#include <nlohmann/json.hpp>
#include <openssl/evp.h>
#include <openssl/opensslv.h>

#include <string>

// SHA-256 of a text, as lowercase hex
static std::string Sha256(const std::string &Text) {
    unsigned char Digest[EVP_MAX_MD_SIZE];
    unsigned int Length = 0;
    EVP_Digest(Text.data(), Text.size(), Digest, &Length, EVP_sha256(), nullptr);
    std::string Hex;
    for (unsigned int I = 0; I < Length; I++)
        Hex += fmt::format("{:02x}", Digest[I]);
    return Hex;
}

int main() {
    nlohmann::json Doc = nlohmann::json::parse(R"({"name": "lapis", "values": [19, 23]})");
    int Sum = Doc["values"][0].get<int>() + Doc["values"][1].get<int>();
    fmt::print("{}: {} + {} = {}\n", Doc["name"].get<std::string>(), 19, 23, Sum);
    fmt::print("sha256(abc) = {}\n", Sha256("abc"));
    fmt::print("openssl major = {}\n", OPENSSL_VERSION_MAJOR);
    return 0;
}
