#ifndef API_H
#define API_H

int @[api.h.twice]twice(int value);
int @[api.h.apply]apply(int (*step)(int), int value);
int @[api.h.missing]missing(int value); /* never defined */
int @[api.h.report]report(void); /* defined once in each program */

static inline int @[api.h.half]half(int value) { return value / 2; }

#define @[api.h.TWICE]TWICE(v) twice(v)
#define ADD(a, b) ((a) + (b))
#define DROP(x) ((void)0)
#define SIZE_OF(x) sizeof(x)
#define @[api.h.GETTER]GETTER(field) static int get_##field(void) { return twice(1); }
#define @[api.h.RENAMED]RENAMED twice

#endif
