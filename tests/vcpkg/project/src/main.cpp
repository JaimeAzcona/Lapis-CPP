// Lapis++ test fixture: prints a line formatted by fmt (from vcpkg).
#include <fmt/format.h>

int main() {
    fmt::print("{} + {} = {:>4}\n", 19, 23, 19 + 23);
    return 0;
}
