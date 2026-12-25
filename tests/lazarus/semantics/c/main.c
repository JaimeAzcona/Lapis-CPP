#include "api.h"

struct box { int (*helper)(int); int twice; };

static int @[main.helper]helper(int value) { return value - 1; }

/* helper(1) in a comment, twice(2) too: @[n1]helper(3) */
static int @[main.direct]direct(int v) { return @[m1]helper(v) + @[m2]twice(v) + @[m3]half(v); }

static int @[main.repeated]repeated(int v) { return @[m4]helper(@[m5]helper(v)) + @[m6]helper(1); }

static int @[main.fact]fact(int n) { return n < 2 ? 1 : n * @[m7]fact(n - 1); }

static int @[main.odd]odd(int n);
static int @[main.even]even(int n) { return n == 0 ? 1 : @[m8]odd(n - 1); }
static int @[main.odd.body]odd(int n) { return n == 0 ? 0 : @[m9]even(n - 1); }

static int @[main.pointer]pointer(void) {
    int (*p)(int) = @[m10]helper;
    int (*q)(int) = &@[m11]twice;
    return @[m12]p(1) + (*q)(2);
}

static int @[main.passed]passed(void) { return @[m13]apply(@[m14]helper, 1); }

static int (*@[main.table]table[])(int) = { @[m15]helper, @[m16]twice };
static int @[main.through_table]through_table(int i) { return @[m17]table[i](1); }

static int @[main.brackets]brackets(void) { return (@[m18]helper)(1) + (*@[m19]twice)(2); }

static int @[main.shadow]shadow(int (*helper)(int), struct box *b) {
    int twice = b->@[n2]twice;
    return @[n3]helper(2) + b->@[n4]helper(3) + twice;
}

static int @[main.macros]macros(void) {
    DROP(@[n5]helper(1));
    return @[m20]TWICE(1) + ADD(@[m21]helper(1), @[m22]twice(2)) + @[m23]RENAMED(3);
}

static int @[main.unevaluated]unevaluated(void) {
    return (int)(sizeof(@[m24]helper(1)) + sizeof @[m25]twice(2) + SIZE_OF(@[m26]half(3)));
}

@[main.get_size=get_size]GETTER(size)
static int @[main.generated]generated(void) { return @[m27]get_size(); }

#if 0
static int inactive(void) { return @[n6]helper(1); }
#endif

static const char *@[main.text]text(void) { return "@[n7]helper(1) twice(2)"; }

static int @[main.undefined]undefined(void) { return @[m28]missing(1); }

static int @[main.local_declaration]local_declaration(void) {
    extern int @[main.twice.local]twice(int);
    return @[m29]twice(4);
}

static int @[main.no_calls]no_calls(void) { return 0; }

int @[main.main]main(void) {
    struct box b = { @[m30]helper, 0 };
    return @[m31]direct(1) + @[m32]repeated(1) + @[m33]fact(3) + @[m34]even(4) + @[m35]pointer() + @[m36]passed() +
        @[m37]through_table(0) + @[m38]brackets() + @[m39]shadow(@[m40]twice, &b) + @[m41]macros() + @[m42]unevaluated() +
        @[m43]generated() + (@[m44]text() != 0) + @[m45]undefined() + @[m46]local_declaration() + @[m47]no_calls();
}
