#include "shapes.h"
#include "text.h"

/* note */

namespace {
int local_only(int value) { return value - 1; } // @def local_only
}

static int total(int a, int b) // @def total
{
    return a + b;
}

int use_geo_scale(int v) { return geo::scale(v); } // @use scale.geo
int use_text_scale(int v) { return text::scale(v); } // @use scale.text
int use_side(const geo::Box &b) { return b.side(); } // @use side
int use_volume(const geo::Box &b)
{
    return b.volume(); // @use volume
}
int use_weight(const geo::Box &b) { return b.weight(); } // @use weight.Box or weight.Crate
int use_crate(const geo::Crate &c) { return c.weight(); } // @use weight.Crate
int use_unit()
{
    geo::Box one = geo::Box::unit(); // @use unit
    return one.side();
}
int use_lid(const geo::Crate *c) { return c->lid(); } // @use lid
int use_area_int(int v) { return area(v); } // @use area.int
int use_area_double(double v) { return area(v); } // @use area.double
int use_area_box(const geo::Box &b) { return area(b); } // @use area.Box
int use_biggest(int v) { return biggest(v, 3); } // @use biggest
void use_push(Stack<int> &s) { s.push(4); } // @use push
int use_top(const Stack<int> &s)
{
    return s.top(); // @use top
}
int use_trim(const char *s) { return text::trim(s); } // @use trim
int use_pad(int v) { return text::pad(v); } // @use pad
int use_join(const char *s) { return text::join(s, "x"); } // @use join.two
int use_join_three(const char *s) { return text::join(s, "x", "y"); } // @use join.three
int use_local(int v) { return local_only(v); } // @use local_only
int use_total(int v) { return total(v, 1); } // @use total

int main() { return use_total(1) + use_pad(2); }
