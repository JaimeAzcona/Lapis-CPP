#pragma once

int @[k.h.unit]unit();
inline int @[k.measure]measure(int v, int step = @[k1]unit()) { return v * step; }

namespace red { int @[k.h.red.tick]tick(int v); inline int @[k.red.only]only() { return 1; } }
namespace blue { int @[k.h.blue.tick]tick(int v); struct Token { int n; }; int @[k.h.adl]weigh(const Token &t); }

int @[k.h.show.int]show(int v);
int @[k.h.show.long]show(long v);
int @[k.h.show.text]show(const char *v);
int @[k.h.show.two]show(int a, int b);

template <class T> T @[k.largest]largest(T a, T b) { return a < b ? b : a; }
template <> inline char @[k.largest.char]largest<char>(char a, char) { return a; }

template <class T> int @[k.visit]visit(const T &item) { return item.@[k2]cost() + @[k3]unit(); }

template <int (*F)(int)> int @[k.through]through(int v) { return @[k4]F(v); }

class Base {
public:
    virtual int @[k.h.Base.cost]cost() const;
    int @[k.Base.total]total() const { return @[k5]cost() + @[k6]fixed(); }
    int @[k.Base.fixed]fixed() const { return 5; }
    int @[k.Base.take.int]take(int v) const { return v; }
    static int @[k.Base.make]make() { return @[k7]unit(); }
};

class Derived : public Base {
public:
    int @[k.h.Derived.cost]cost() const override;
    int @[k.Derived.fixed]fixed() const { return Base::@[k8]fixed() + 1; }
    int @[k.Derived.take.text]take(const char *) const { return this->@[k9]fixed(); }
};
