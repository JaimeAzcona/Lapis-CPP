#include "kit.h"

int @[c.unit]unit() { return 7; }

namespace red { int @[c.red.tick]tick(int v) { return v + @[c1]only(); } }
namespace blue {
int @[c.blue.tick]tick(int v) { return v + 2; }
int @[c.adl]weigh(const Token &t) { return @[c2]tick(t.n); }
}

int @[c.show.int]show(int v) { return v; }
int @[c.show.long]show(long v) { return @[c3]show(static_cast<int>(v)); }
int @[c.show.text]show(const char *v) { return v[0]; }
int @[c.show.two]show(int a, int b) { return @[c4]show(a) + @[c5]show(b); }

int Base::@[c.Base.cost]cost() const { return 1; }
int Derived::@[c.Derived.cost]cost() const { return Base::@[c6]cost() + @[c7]unit(); }
