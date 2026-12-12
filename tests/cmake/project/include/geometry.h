#pragma once

#ifdef __cplusplus
#include <string>

namespace geometry {
struct Rect {
    int width;
    int height;
};

int area(const Rect &r);
std::string describe(const Rect &r);
} // namespace geometry

extern "C" {
#endif

unsigned checksum(const char *text);

#ifdef __cplusplus
}
#endif
