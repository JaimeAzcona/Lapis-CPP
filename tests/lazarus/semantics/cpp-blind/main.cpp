#include "kit.h"

struct Apple { int @[m.Apple.cost]cost() const { return 10; } };
struct Pear { int @[m.Pear.cost]cost() const { return 20; } };

struct Money {
    int cents;
    explicit @[m.Money.ctor]Money(int c) : cents(c) {}
    @[m.Money.ctor.two]Money(int a, int b) : @[m1]Money(a * 100 + b) {}
    bool @[m.Money.equal]operator==(const Money &o) const { return cents == o.cents; }
    int @[m.Money.index]operator[](int i) const { return cents + i; }
    int @[m.Money.read]read() { return 1; }
    int @[m.Money.read.const]read() const { return 2; }
};

struct Guard { @[m.Guard.dtor]~Guard() { @[m68]unit(); } };

int @[m.overloads]overloads(long big)
{
    return @[m2]show(1) + @[m3]show(big) + @[m4]show("show(1)") + @[m5]show(1, 2) + @[m6]show('a');
}

int @[m.defaults]defaults() { return @[m7]measure(1) + @[m8]measure(1, 2); }

int @[m.spaces]spaces()
{
    using blue::tick;
    return @[m9]tick(1) + red::@[m10]tick(1) + ::red::@[m11]only();
}

int @[m.directive]directive()
{
    using namespace red;
    return @[m12]tick(1);
}

int @[m.adl]adl(const blue::Token &token) { return @[m13]weigh(token); }

int @[m.templates]templates()
{
    return @[m14]largest(1, 2) + @[m15]largest('a', 'b') + @[m16]largest<int>('a', 2) + @[m17]visit(Apple{}) + @[m18]visit(Pear{});
}

int @[m.argument]argument() { return @[m19]through<red::@[m20]tick>(1); }

int @[m.members]members(const Base &base, const Derived &derived)
{
    return base.@[m21]cost() + derived.@[m22]fixed() + base.@[m23]fixed() + derived.@[m24]take("x")
        + derived.Base::@[m25]take(1) + derived.@[m26]total() + Derived::@[m27]make();
}

int @[m.fruit]fruit(const Apple &apple, const Pear &pear) { return apple.@[m28]cost() + pear.@[m29]cost(); }

int @[m.money]money()
{
    Money @[m30]a(1);
    const Money @[m31]b(1, 2);
    return (a @[m32]== b) + a@[m33][3] + a.@[m34]read() + b.@[m35]read();
}

int @[m.shadows]shadows(int unit)
{
    int show = unit;
    auto measure = [](int v) { return v; };
    return @[x1]show + @[x2]unit + @[m36]measure(3);
}

int @[m.local]local()
{
    struct Pear { int @[m.local.cost]cost() const { return 30; } };
    return Pear{}.@[m38]cost();
}

int @[m.closures]closures()
{
    auto twice = [](int v) { return @[m39]show(v) + @[m40]unit(); };
    return @[m41]twice(1);
}

int @[m.pointers]pointers(const Apple &apple)
{
    int (*f)(long) = @[m42]show;
    int (Apple::*g)() const = &Apple::@[m43]cost;
    return @[m44]f(1) + (apple.*@[m45]g)();
}

int @[m.unevaluated]unevaluated()
{
    decltype(@[m46]unit()) v = 1;
    return v + noexcept(@[m47]unit()) + static_cast<int>(sizeof(@[m48]show(1)));
}

template <class T> int @[m.branches]branches(T v)
{
    if constexpr (sizeof(T) == 1) return @[m49]unit();
    else return red::@[m50]tick(static_cast<int>(v));
}

int @[m.main]main()
{
    Guard guard;
    Derived d;
    return @[m51]overloads(1) + @[m52]defaults() + @[m53]spaces() + @[m54]directive() + @[m55]adl({1}) + @[m56]templates()
        + @[m57]argument() + @[m58]members(d, d) + @[m59]fruit({}, {}) + @[m60]money() + @[m61]shadows(1) + @[m62]local()
        + @[m63]closures() + @[m64]pointers({}) + @[m65]unevaluated() + @[m66]branches('a') + @[m67]branches(1);
}
