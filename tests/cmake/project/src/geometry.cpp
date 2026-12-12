#include "geometry.h"

#include <format>

namespace geometry {
int area(const Rect &r) { return r.width * r.height; }

std::string describe(const Rect &r) { return std::format("{}x{}", r.width, r.height); }
} // namespace geometry
