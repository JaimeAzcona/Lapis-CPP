#include "util.h"

static int @[u.finish]finish(int v) { return v + 100; }

int @[u.scale]scale(int value, int factor) { return @[u1]finish(value * factor); }

int @[u.grow]grow(int value)
{
    /* scale(value, 3) would be @[x1]scale(value, 3) */
    return value + 1;
}

int @[u.each]each(const int *items, int count, int (*visit)(int))
{
    int sum = 0;
    for (int i = 0; i < count; i++)
        sum += @[u2]visit(items[i]);
    return sum;
}

int (*@[u.choose]choose(int which))(int)
{
    if (which)
        return @[u3]grow;
    return &@[u4]finish;
}
