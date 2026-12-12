#include <iostream>
#include "geometry.h"

extern "C" int util_square(int x);

int main() {
    Rect r{3.0, 4.0};
    std::cout << "multifile area=" << area(r) << " perimeter=" << perimeter(r)
              << " square=" << util_square(5) << '\n';
    return 0;
}
