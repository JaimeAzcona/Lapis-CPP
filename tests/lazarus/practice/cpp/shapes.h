/* note */
#pragma once

namespace geo {

int scale(int value); // @decl scale.geo

class Box {
public:
    explicit Box(int side) : side_(side) {}
    virtual ~Box() {}
    int side() const { return side_; } // @def side
    int volume() const; // @decl volume
    virtual int weight() const; // @decl weight.Box
    static Box unit(); // @decl unit
private:
    int side_;
};

class Crate : public Box {
public:
    explicit Crate(int side) : Box(side) {}
    int weight() const override; // @decl weight.Crate
    int lid() const; // @decl lid
};

} // namespace geo

int area(int side); // @decl area.int
int area(double side); // @decl area.double
int area(const geo::Box &box); // @decl area.Box

template <typename T>
T biggest(T a, T b) { return a > b ? a : b; } // @def biggest

template <typename T>
class Stack {
public:
    void push(T value) { if (count_ < 8) items_[count_++] = value; } // @def push
    T top() const { return items_[count_ - 1]; } // @def top
private:
    T items_[8] = {};
    int count_ = 0;
};
