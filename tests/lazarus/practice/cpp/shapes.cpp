#include "shapes.h"

/* note */

namespace geo {

int scale(int value) { return value * 10; } // @def scale.geo

int Box::volume() const { return side_ * side_ * side_; } // @def volume

int Box::weight() const // @def weight.Box
{
    return volume() * 2;
}

Box Box::unit() { return Box(1); } // @def unit

int Crate::weight() const { return volume() * 3; } // @def weight.Crate

int Crate::lid() const { return side(); } // @def lid

} // namespace geo

int area(int side) { return side * side; } // @def area.int

int area(double side) { return static_cast<int>(side * side); } // @def area.double

int area(const geo::Box &box) // @def area.Box
{
    return 6 * box.side() * box.side();
}
