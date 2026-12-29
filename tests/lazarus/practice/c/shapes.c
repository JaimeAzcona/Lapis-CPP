#include "shapes.h"
#include <stdarg.h>

/* note */

static int resets;

int area(int w, int h) { return w * h; } // @def area

int edge(int w, int h) // @def edge
{
    return 2 * (w + h);
}

int corner_count(void) { return 4 + resets; } // @def corner_count

const char *shape_name(int kind) // @def shape_name
{
    return kind ? "box" : "none";
}

int sum_of(int count, ...) // @def sum_of
{
    va_list list;
    int sum = 0;
    va_start(list, count);
    while (count-- > 0) sum += va_arg(list, int);
    va_end(list);
    return sum;
}

int *largest(int *list, int count) // @def largest
{
    int *best = list;
    for (int i = 1; i < count; i++) if (list[i] > *best) best = list + i;
    return best;
}

void reset_shapes(void) { resets++; } // @def reset_shapes

int apply_twice(int (*step)(int), int value) // @def apply_twice
{
    return step(step(value));
}
