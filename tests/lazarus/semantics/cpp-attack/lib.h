#pragma once

int @[h.helper]helper(int value = 0);
int @[h.other]other(int value);
constexpr int @[h.constant]constant(int value) { return value; }

struct Base {
    virtual int @[h.Base.run]run() const;
    virtual int @[h.Base.pure]pure() const = 0;
    int @[h.Base.plain]plain() const;
    virtual int @[h.Base.flip]operator~() const { return 1; }
    virtual @[h.Base.dtor]~Base() = default;
};
// The word virtual is not repeated, but the functions are.
struct Middle : Base {
    int @[h.Middle.run]run() const;
    int @[h.Middle.pure]pure() const;
    int @[h.Middle.plain]plain() const;
};
struct Last final : Middle {
    int @[h.Last.run]run() const;
};

struct @[h.Number]Number {
    int value;
    @[h.Number.ctor]Number(int value);
    @[h.Number.dtor]~Number();
    @[h.Number.convert]operator int() const;
    Number &@[h.Number.step]operator++();
    int @[h.Number.index]operator[](int at) const;
    Number *@[h.Number.arrow]operator->();
    static int @[h.Number.make]make(int value);
    template <class T> T @[h.Number.as]as() const { return T(@[h1]make(value)); }
};
Number @[h.literal]operator""_n(unsigned long long value);
int @[h.take]take(const Number &number);

namespace deep {
    namespace inside { int @[h.far]far(int value); }
    using inside::@[h.using.far]far;
    struct Thing {};
    int @[h.deep.helper]helper(const Thing &);
}
namespace near = deep::inside;
