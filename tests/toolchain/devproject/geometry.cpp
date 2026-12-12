#include "geometry.h"

double area(const Rect& r) { return r.w * r.h; }
double perimeter(const Rect& r) { return 2.0 * (r.w + r.h); }
