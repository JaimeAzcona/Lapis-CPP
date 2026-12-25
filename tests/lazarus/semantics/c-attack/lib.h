#ifndef LIB_H
#define LIB_H

int @[h.helper]helper(int value);
int @[h.other]other(int value);
int @[h.third]third(int value);
int @[h.report]report(void); /* a macro defines it, once in each program */

#define CALL(f) f(1)
#define TAKE(f) ((void)&f)
#define DOUBLE(x) ((x) + (x))
#define SIZE_AND(x) ((int)sizeof(x) + (x))
#define DEFINE(name, number) int name(void) { return number; }
#define @[h.renamed]renamed helper
#define @[h.wrapped]wrapped(v) other(v)

#endif
