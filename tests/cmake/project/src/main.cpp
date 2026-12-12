#include "geometry.h"

#include <cstdio>

int main() {
    geometry::Rect r{3, 4};
    std::printf("%s area=%d checksum=%u\n", geometry::describe(r).c_str(), geometry::area(r), checksum("lapis"));
    return 0;
}
