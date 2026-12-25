#include "lib.h"

int @[l.helper]helper(int value) { return value; }
int @[l.other]other(int value) { return value + 1; }
int Base::@[l.Base.run]run() const { return 1; }
int Base::@[l.Base.plain]plain() const { return @[l1]run() + this->@[l2]pure() + Base::@[l3]run(); }
int Middle::@[l.Middle.run]run() const { return 2; }
int Middle::@[l.Middle.pure]pure() const { return 3; }
int Middle::@[l.Middle.plain]plain() const { return Base::@[l4]plain(); }
int Last::@[l.Last.run]run() const { return 4; }
Number::@[l.Number.ctor]Number(int value) : value(@[l5]helper(value)) {}
Number::@[l.Number.dtor]~Number() {}
Number::@[l.Number.convert]operator int() const { return value; }
Number &Number::@[l.Number.step]operator++() { return *this; }
int Number::@[l.Number.index]operator[](int at) const { return at; }
Number *Number::@[l.Number.arrow]operator->() { return this; }
int Number::@[l.Number.make]make(int value) { return value; }
Number @[l.literal]operator""_n(unsigned long long value) { return @[l6]Number(static_cast<int>(value)); }
int @[l.take]take(const Number &number) { return number.value; }
namespace deep { namespace inside { int @[l.far]far(int value) { return value; } } }
int deep::@[l.deep.helper]helper(const Thing &) { return 5; }
