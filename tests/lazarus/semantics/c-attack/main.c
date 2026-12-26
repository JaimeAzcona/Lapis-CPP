#include "lib.h"

typedef int (*function)(int);

static int @[a.callee]callee(int n) {
    return (@[c1]helper)(n) + (*@[c2]helper)(n) + (&@[c3]helper)(n) + (**@[c4]other)(n) +
        @[c5]helper /* a comment */ (n) + @[c6]helper
        (n);
}

static int @[a.chosen]chosen(int n) {
    return (n ? @[u1]helper : @[u2]other)(n) + ((function)@[c7]other)(n) + (@[u3]helper, @[c8]other)(n);
}

static int @[a.compared]compared(int n) {
    function p = 0;
    if (@[u4]helper != @[u5]other) p = @[u6]helper;
    return p == @[u7]helper && n;
}

static int @[a.arguments]arguments(int n) { return @[c9]helper(@[c10]other(@[c11]helper(n))); }

static int @[a.given]given(function f, int n) { return @[o1x]f(n); }

static int @[a.passed]passed(int n) { return @[c12]given(@[u8]helper, @[c13]helper(n)) + @[c14]given(&@[u9]other, n); }

static int @[a.macros]macros(int n) {
    @[u10]TAKE(@[u11]helper);
    return CALL(@[c15]helper) + DOUBLE(@[c16]helper(n)) + SIZE_AND(@[c17]other(n)) + @[c18]renamed(n) + @[c19]wrapped(n);
}

static int @[a.generic]generic(int n) { return _Generic(n, int: @[c20]helper(1), long: @[u12]other(2)); }

static int @[a.sizes]sizes(int n) {
    __typeof__(@[u13]helper) *p = &@[u14]helper;
    return (int)sizeof(int[@[c21]helper(n)]) + (int)sizeof(@[u15]other(n)) + (int)_Alignof(__typeof__(@[u16]other(n))) + @[o2]p(n);
}

static int @[a.block]block(int n) { return ({ int x = @[c22]helper(n); x + @[c23]other(x); }); }

static int @[a.branches]branches(int n) {
    int sum = 0;
    for (int i = @[c24]helper(n); i < @[c25]other(n); i += @[c26]helper(1)) sum += i;
    while (@[c27]helper(sum) > 9) sum--;
    do { sum++; } while (@[c28]other(sum) < 3);
    switch (@[c29]helper(sum)) {
        case 1: return @[c30]other(1);
        default: sum = n && @[c31]helper(2) ? @[c32]other(3) : -@[c33]helper(4);
    }
    return sum;
}

static void @[a.tidy]tidy(int *value) { *value = 0; }

static int @[a.cleaned]cleaned(void) { int x __attribute__((cleanup(@[u17]tidy))) = 1; return x; }

static int @[a.included]included(void) {
#include "part.h"
}

static int @[a.long_sum]long_sum(int n) {
    return @[c34]helper(n) + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 +
        1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 +
        1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1 + 1;
}

/* A member and a variable with the name of a function. */
struct table { int (*helper)(int); int other; };

static int @[a.members]members(struct table *t) { int other = 1; return t->@[o3]helper(1) + (*t).@[n1]other + @[n2]other; }

function @[a.table]table[] = { @[u18]helper };

static function @[a.pick]pick(int n) { return n ? @[u20]helper : @[u21]other; }

/* Nothing here says by name what is called. */
static int @[a.values]values(struct table *t, int n) {
    function many[2] = { @[u22]helper, @[u23]other };
    return @[o4]many[n](1) + @[d15]pick(n)@[o5=](2) + (@[o6]n ? @[u24]helper : @[u25]other)(3) + (*t->@[o7]helper)(4) + @[o8]table[@[c35]helper(0)](5);
}

int @[a.main]main(void) {
    struct table t = { @[u19]helper, 1 };
    return @[d1]callee(1) + @[d2]chosen(1) + @[d3]compared(1) + @[d4]arguments(1) + @[d5]passed(1) + @[d6]macros(1) + @[d7]generic(1) +
        @[d8]sizes(1) + @[d9]block(1) + @[d10]branches(1) + @[d11]cleaned() + @[d12]included() + @[d13]long_sum(1) + @[d14]members(&t) + @[d16]values(&t, 0);
}
