#include "lib.h"

namespace std { class type_info { public: const char *@[a.type_info.name]name() const; virtual @[a.type_info.dtor]~type_info(); }; }

int @[a.local]local() {
    struct L { int @[a.local.go]go() const { return @[a1]helper(1); } };
    return L().@[a2]go() + @[a3]other(2);
}

int @[a.lambdas]lambdas() {
    auto never = [] { return @[a4]helper(1); };
    auto generic = [](auto value) { return @[a5]other(value); };
    return [] { return @[a6]other(2); }() + @[a7]generic(3) + @[a8]never();
}

// Neither of these is in the body, and the first two never run.
int @[a.quiet]quiet() noexcept(noexcept(@[b1]helper(1))) { return 0; }
auto @[a.trailing]trailing() -> decltype(@[b2]other(1)) { return 0; }
int (@[a.defaults]defaults)(int a = @[b3]helper(1), int b = @[b4]other(2)) { return a + b; }

int @[a.virtuals]virtuals(const Base &base, const Middle &middle, const Last &last) {
    Middle known;
    return base.@[v1]run() + middle.@[v2]run() + middle.Middle::@[v3]run() + base.@[v4]plain() + middle.@[v5]plain() +
        base.@[v6]pure() + last.@[v7]run() + known.@[v8]run() + @[v9=operator~]~base;
}

int @[a.numbers]numbers() {
    Number @[k1]first(1);
    Number @[k2]second{2};
    Number third = @[k3=]3;
    @[k4]++first;
    int plain = @[k5]second;
    return first@[k6][1] + first@[k7]->value + @[k8]take(first) + Number::@[k9]make(1) + second.@[k10]make(2) + first.@[k11]as<int>() +
        @[k12]take(12@[k13=operator""_n]_n) + @[k14]take(@[k15=]3) + third.value + plain;
}

int @[a.compiled]compiled() {
    static_assert(@[e1]constant(1) == 1);
    int room[@[e2]constant(2)] = {};
    constexpr int fixed = @[e3]constant(3);
    if constexpr (@[e4]constant(0)) return @[e5]helper(1);
    else return @[e6]other(room[0]) + fixed;
}

template <class T> int @[a.dependent]dependent(T value) { return @[t1]helper(value) + @[t2]other(1) + value.@[t3]run(); }
struct Runs : deep::Thing { int @[a.Runs.run]run() const { return 1; } };
int @[a.instance]instance() { return @[t4]dependent(Runs()); }

int @[a.typed]typed() { return typeid(@[y1]helper(1)).@[y2]name() != nullptr; }

int @[a.aliases]aliases() {
    int (&reference)(int) = @[s1]helper;
    constexpr auto same = @[s2]other;
    using N = Number;
    typedef Number M;
    using namespace deep;
    return @[s3]reference(1) + @[s4]same(2) + @[s5=]N(1).value + @[s6=]M(2).value + deep::@[s7]far(1) + near::@[s8]far(2) + @[s9]far(3);
}

template <class F> int @[a.apply]apply(F function) { return @[p1]function(1); }
int @[a.passing]passing() { return @[p2]apply(@[p3]helper) + @[p4]apply(&@[p5]other); }

struct Holder {
    int value = @[i1]helper(1);
    @[a.Holder.ctor]Holder() {}
    explicit @[a.Holder.ctor.int]Holder(int start) : value(@[i2]other(start)) {}
};

using Function = int (*)(int);
struct Held { Function go; };
Function @[a.pick]pick() { return @[q1]helper; }

// Nothing here says by name what is called.
int @[a.values]values(Held &held, int n) {
    Function table[2] = { @[q2]helper, @[q3]other };
    int (Base::*part)() const = &Base::@[q4]plain;
    Last last;
    return @[q5]table[n](1) + @[q6]pick()@[q13=](2) + held.@[q7]go(3) + (last.*@[q8]part)() + (@[q9]n ? @[q10]helper : @[q11]other)(4);
}

int @[a.main]main() {
    Last last;
    Held held { @[q12]other };
    delete new @[m1]Number(1);
    return @[m2]local() + @[m3]lambdas() + @[m4]quiet() + @[m5]trailing() + @[m6]defaults() + @[m7]virtuals(last, last, last) + @[m8]numbers() +
        @[m9]compiled() + @[m10]instance() + @[m11]typed() + @[m12]aliases() + @[m13]passing() + @[m14=]Holder().value + @[m15=]Holder(1).value +
        @[m16]values(held, 0);
}
