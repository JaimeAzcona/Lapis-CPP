#include "shapes.h"

namespace { int @[s.hidden]hidden() { return 1; } }

namespace geo {

Point::@[s.Point.ctor]Point(int value) : x(value) {}
Point::@[s.Point.dtor]~Point() {}
Point Point::@[s.Point.plus]operator+(const Point &other) const { return @[s1]Point(x + other.x); }
int Point::@[s.Point.call]operator()(int value) const { return x + value; }

int @[s.scale]scale(const Point &point) { return point.x * @[s2]hidden(); }

int Shape::@[s.Shape.area]area() const { return 0; }
int Shape::@[s.Shape.name]name() const { return @[s3]area(); }
int Square::@[s.Square.area]area() const { return Shape::@[s4]area() + 1; }
int Square::@[s.Square.name]name() const { return Shape::@[s5]name(); }
int Tall::@[s.Tall.area]area() const { return 2; }

}

int @[s.pick.int]pick(int value) { return value; }
int @[s.pick.double]pick(double value) { return @[s6]pick(static_cast<int>(value)); }
int @[s.pick.text]pick(const char *) { return 0; }
