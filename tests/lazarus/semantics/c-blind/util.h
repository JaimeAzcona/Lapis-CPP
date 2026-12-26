#ifndef UTIL_H
#define UTIL_H

struct ops { int (*open)(int); int (*close)(int); };

int @[u.h.scale]scale(int value, int factor);
int @[u.h.grow]grow(int value);
int @[u.h.each]each(const int *items, int count, int (*visit)(int));
int (*@[u.h.choose]choose(int which))(int);

static inline int @[u.clamp]clamp(int v) { return v < 0 ? 0 : v; }

#define LIMIT(v) clamp(v)
#define BOTH(v) (scale(v, 2) + grow(v))
#define JOIN(a, b) a##b
#define NAME_OF(f) #f
#define ENLARGE grow

#endif
