#include "shapes.h"
#include "text.h"

/* note */

static int plus_one(int value) { return value + 1; } // @def plus_one

static int pick(int a, int b) { return a > b ? a : b; } // @def pick

static long factorial(int n) // @def factorial
{
    long all = 1;
    while (n > 1) all *= n--;
    return all;
}

static struct pair make_pair(int a, int b) // @def make_pair
{
    struct pair p = { a, b };
    return p;
}

int use_area(int v) { return area(v, 2); } // @use area
int use_edge(int v)
{
    return edge(v, 3); // @use edge
}
int use_corners(void) { return corner_count(); } // @use corner_count
const char *use_name(int v) { return shape_name(v); } // @use shape_name
int use_sum(int v) { return sum_of(3, v, v, 1); } // @use sum_of
int use_largest(void)
{
    int list[3] = { 1, 3, 2 };
    return *largest(list, 3); // @use largest
}
void use_reset(void) { reset_shapes(); } // @use reset_shapes
int use_twice(int v)
{
    return apply_twice(plus_one, v); // @use apply_twice
}
int use_half(int v) { return half(v); } // @use half
int use_clamp(int v) { return clamp_low(v); } // @use clamp_low
int use_plus(int v) { return plus_one(v); } // @use plus_one
int use_pick(int v) { return pick(v, 7); } // @use pick
long use_factorial(int v) { return factorial(v); } // @use factorial
int use_pair(int v)
{
    struct pair p = make_pair(v, 1); // @use make_pair
    return p.first;
}
int use_length(const char *s) { return text_length(s); } // @use text_length
void use_copy(const char *s)
{
    char room[80];
    text_copy(room, s); // @use text_copy
}
int use_equal(const char *s) { return text_equal(s, "x"); } // @use text_equal
char use_upper(char c) { return text_upper(c); } // @use text_upper
int use_find(const char *s) { return text_find(s, 'x'); } // @use text_find
unsigned use_hash(const char *s)
{
    unsigned (*hash)(const char *) = text_hash; // @use text_hash
    return hash(s);
}

int main(void) { return use_area(1) + use_pick(2); }
