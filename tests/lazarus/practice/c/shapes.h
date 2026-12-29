/* note */
#pragma once
struct pair { int first, second; };
int area(int w, int h); // @decl area
int edge(int w, int h); // @decl edge
int corner_count(void); // @decl corner_count
const char *shape_name(int kind); // @decl shape_name
int sum_of(int count, ...); // @decl sum_of
int *largest(int *list, int count); // @decl largest
void reset_shapes(void); // @decl reset_shapes
int apply_twice(int (*step)(int), int value); // @decl apply_twice
static inline int half(int value) { return value / 2; } // @def half
static inline int clamp_low(int value) { return value < 0 ? 0 : value; } // @def clamp_low
