#pragma once

namespace geo {

struct @[h.Point]Point {
    int x;
    explicit @[h.Point.ctor]Point(int value);
    @[h.Point.dtor]~Point();
    Point @[h.Point.plus]operator+(const Point &other) const;
    int @[h.Point.call]operator()(int value) const;
};

int @[h.scale]scale(const Point &point);

struct Shape {
    virtual @[h.Shape.dtor]~Shape() = default;
    virtual int @[h.Shape.area]area() const;
    int @[h.Shape.name]name() const;
};

struct Square : Shape {
    int @[h.Square.area]area() const override;
    int @[h.Square.name]name() const;
};

struct Tall : Square {
    int @[h.Tall.area]area() const override;
};

struct Left { int @[h.Left.id]id() const { return 1; } };
struct Right { int @[h.Right.id]id() const { return 2; } };
struct Both : Left, Right { int @[h.Both.sum]sum() const { return Left::@[h1]id() + Right::@[h2]id(); } };

struct Common { int @[h.Common.tag]tag() const { return 3; } };
struct First : virtual Common {};
struct Second : virtual Common {};
struct Diamond : First, Second { int @[h.Diamond.twice]twice() const { return @[h3]tag() * 2; } };

}

int @[h.pick.int]pick(int value);
int @[h.pick.double]pick(double value);
int @[h.pick.text]pick(const char *value);

template <class T> T @[h.same]same(T value) { return value; }
template <> inline int @[h.same.int]same<int>(int value) { return @[h4]pick(value); }

template <class T> struct Box {
    T value;
    T @[h.Box.get]get() const { return value; }
    T @[h.Box.again]again() const { return @[h5]get(); }
};

template <> struct Box<char> {
    char value;
    int @[h.Box.char.get]get() const { return value; }
};

template <class T> int @[h.run]run(const T &thing) { return thing.@[h6]speak() + @[h7]weigh(thing); }
