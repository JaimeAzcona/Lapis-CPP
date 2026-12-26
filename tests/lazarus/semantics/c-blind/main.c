#include "util.h"

struct grow { int grow; };
enum kind { small, large };

static int @[m.finish]finish(int v) { return v - 100; }

static int @[m.opener]opener(int v) { return v; }
static int @[m.closer]closer(int v) { return @[m1]finish(v); }

static const struct ops file_ops = { .open = @[m2]opener, .close = @[m3]closer };

static int @[m.plain]plain(int v)
{
    return @[m4]scale(@[m5]grow(v), @[m6]clamp(v))
        + @[m7]finish
            (v);
}

static int @[m.local_name]local_name(int v)
{
    int grow = v * 2;
    {
        struct grow scale = { @[x2]grow };
        grow += @[x3]scale.@[x4]grow;
    }
    return grow;
}

static int @[m.taken]taken(int (*scale)(int, int), int v) { return @[m8]scale(v, 3); }

static int @[m.gives]gives(int v) { return @[m9]taken(@[m10]scale, v); }

static int @[m.table]table(const struct ops *o, int v) { return o->@[m11]open(v) + o->@[m12]close(v); }

static int @[m.uses_table]uses_table(int v) { return @[m13]table(&file_ops, v); }

static int @[m.variable]variable(int v)
{
    int (*f)(int) = @[m14]grow;
    if (v > 3)
        f = @[m15]opener;
    return @[m16]f(v);
}

static int @[m.macros]macros(int v)
{
    const char *name = NAME_OF(@[x5]grow);
    return @[m17]LIMIT(v) + @[m18]BOTH(v) + @[m19]JOIN(op, ener)(v) + @[m20]ENLARGE(v) + name[0];
}

static int @[m.conditional]conditional(int v)
{
#if 0
    v = @[x6]grow(v);
#elif defined(UTIL_H)
    v = @[m21]closer(v);
#else
    v = @[x7]opener(v);
#endif
    return v;
}

static int @[m.selected]selected(int v) { return (v ? @[m22]grow : @[m23]opener)(v); }

static int @[m.sizes]sizes(int v) { return (int)sizeof(@[m24]grow(v)) + (int)sizeof @[m25]closer(v); }

static int @[m.declares]declares(int v)
{
    extern int @[m.grow.local]grow(int);
    return @[m26]grow(v);
}

static int @[m.pong]pong(int v);
static int @[m.ping]ping(int v) { return v <= 0 ? 0 : @[m27]pong(v - 1); }
static int @[m.pong.body]pong(int v) { return v <= 0 ? 1 : @[m28]ping(v - 1); }

static int @[m.jumps]jumps(int v)
{
grow:
    v = v - 1;
    if (v > 0)
        goto @[x8]grow;
    return v;
}

static int @[m.brackets]brackets(int v)
{
    return (&@[m29]grow)(v) + (**@[m30]opener)(v) + ((int (*)(int))@[m31]closer)(v);
}

static int @[m.generic]generic(int v) { return _Generic(v, int: @[m32]grow, char *: @[m33]opener)(v); }

static int @[m.returned]returned(int v) { return @[m34]choose(1)(v); }

static int @[m.loops]loops(int v)
{
    int items[3] = { @[m35]grow(1), @[m36]grow(2), v };
    for (int i = @[m37]opener(0); i < @[m38]grow(1); i = @[m39]grow(i))
        v += @[m40]each(items, 3, @[m41]clamp);
    switch (@[m42]closer(v)) {
    case large: return @[m43]finish(1);
    default: return (@[m44]opener(1), @[m45]finish(2));
    }
}

static int @[m.quoted]quoted(void)
{
    const char *s = "@[x9]grow(1)"; // @[x10]opener(2)
    return s[0];
}

int @[m.main]main(void)
{
    return @[m46]plain(1) + @[m47]local_name(1) + @[m48]gives(1) + @[m49]uses_table(1) + @[m50]variable(1) + @[m51]macros(1)
        + @[m52]conditional(1) + @[m53]selected(1) + @[m54]sizes(1) + @[m55]declares(1) + @[m56]ping(2) + @[m57]jumps(1)
        + @[m58]brackets(1) + @[m59]generic(1) + @[m60]returned(1) + @[m61]loops(1) + @[m62]quoted();
}
