#include "shapes.h"

namespace { int @[m.hidden]hidden() { return 2; } }

struct Cat { int @[m.Cat.speak]speak() const { return 1; } };
struct Dog { int @[m.Dog.speak]speak() const { return 2; } };
int @[m.weigh.cat]weigh(const Cat &) { return 3; }
int @[m.weigh.dog]weigh(const Dog &) { return 4; }

int @[m.overloads]overloads() { return @[m1]pick(1) + @[m2]pick(1.5) + @[m3]pick("pick(1)"); }

int @[m.templates]templates() {
    Box<int> number{1};
    Box<char> letter{'a'};
    return @[m4]same(1) + static_cast<int>(@[m5]same(1.5)) + number.@[m6]get() + letter.@[m7]get() + number.@[m8]again();
}

int @[m.dependent]dependent() { return @[m9]run(Cat{}) + @[m10]run(Dog{}); }

int @[m.classes]classes(const Cat &cat, const Dog &dog) { return cat.@[m11]speak() + dog.@[m12]speak(); }

int @[m.objects]objects() {
    geo::Point @[m13]first(1);
    geo::Point *second = new @[m.qualified]geo::@[m14]Point(2);
    int result = (first @[m15]+ *second).x + first@[m16](3);
    second->@[m17]~Point();
    return result;
}

int @[m.lookup]lookup(const geo::Point &point) { return @[m18]scale(point); }

namespace alias = geo;
using geo::@[m.using]scale;
int @[m.named]named(const geo::Point &point) { return alias::@[m19]scale(point) + @[m20]scale(point); }

int @[m.dispatch]dispatch(const geo::Shape &shape, const geo::Square &square) {
    return shape.@[m21]area() + square.@[m22]area() + square.geo::Shape::@[m23]area() + square.@[m24]name();
}

int @[m.inherited]inherited(const geo::Both &both, const geo::Diamond &diamond, const geo::Tall &tall) {
    return both.Left::@[m25]id() + both.@[m26]sum() + diamond.@[m27]tag() + diamond.@[m28]twice() + tall.@[m29]name();
}

int @[m.lambdas]lambdas() {
    auto add = [](int value) { return @[m30]pick(value) + @[m31]hidden(); };
    return @[m32]add(1);
}

int @[m.addresses]addresses() {
    int (*text)(const char *) = @[m33]pick;
    int (Cat::*speak)() const = &Cat::@[m34]speak;
    return @[m35]text("x") + (Cat{}.*speak)();
}

int @[m.unevaluated]unevaluated() { decltype(@[m36]pick(1)) value = 0; return value + noexcept(@[m37]pick(1.5)); }

int @[m.defaulted]defaulted(int value = @[m38]pick(4)) { return value; }

int @[m.shadow]shadow() {
    // pick(1) in a comment: @[n1]pick(2)
    int pick = 5;
    return @[n2]pick + @[m39]defaulted();
}

int @[m.main]main() {
    return @[m40]overloads() + @[m41]templates() + @[m42]dependent() + @[m43]objects() + @[m44]lambdas() + @[m45]addresses() +
        @[m46]unevaluated() + @[m47]shadow();
}
