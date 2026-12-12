#ifndef GEOMETRY_H
#define GEOMETRY_H

struct Rect {
    double w;
    double h;
};

double area(const Rect& r);
double perimeter(const Rect& r);

#endif
