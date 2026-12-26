import functools

import shop
import tools as t
from shapes import Circle, Shape, Square
from shop import stock_total
from shop.stock import price, total
from tools import clean, count, fancy, labelled, replaced, wrapped


def @[m.imports]imports():
    return @[m1]clean(1) + t.@[m2]clean(2) + shop.@[m3]total() + @[m4]stock_total() + @[m5]total() + @[m6]price()


def @[m.objects]objects():
    square = @[m7]Square(2)
    circle = @[m8]Circle()
    return square.@[m9]area() + circle.@[m10]area() + @[m59]Shape(2).@[m11]describe() + square.@[m12]half + @[m13]circle(4)


def @[m.classes]classes():
    return Shape.@[m14]unit() + Shape.@[m15]small().@[m16]area() + Shape.sides


def @[m.typed]typed(shape: Shape):
    return shape.@[m17]area()


def @[m.unknown]unknown(shape):
    return shape.@[m18]area()


def @[m.shadowed]shadowed(clean):
    count = clean
    return @[m19]clean(1) + @[m20]count(2)


def @[m.comprehended]comprehended():
    first = [count for count in range(3)]
    second = [@[m21]count(item) for item in first]
    third = [@[m22]clean(clean) for clean in [abs, len][:0]]
    return second + third + list(map(@[m23]count, first))


def @[m.closure]closure():
    held = 0

    def @[m.step]step():
        nonlocal held
        held = @[m24]count(held)
        return held

    def @[m.clean]clean(value):
        return value + 10

    return @[m25]step() + @[m26]clean(1) + t.@[m27]clean(1)


def @[m.dressed]dressed():
    return @[m28]wrapped(1) + @[m29]labelled(1) + @[m30]fancy()


def @[m.sorted_out]sorted_out():
    key = lambda value: @[m31]count(value)
    return sorted([3, 1], key=key) + [@[m32]key(1)]


def @[m.partly]partly():
    later = functools.partial(@[m33]count, 1)
    return @[m34]later()


def @[m.by_name]by_name(name):
    # @[x2]clean(1)
    return "@[x3]clean(1)" + str(getattr(t, name)(1)) + f"{@[m35]clean(2)}"


def @[m.table]table(which):
    actions = {"clean": @[m36]clean, "count": @[m37]count}
    return @[m38]actions[which](1)


def @[m.defaults]defaults(value=@[m39]count(1), action=@[m40]clean):
    return @[m41]action(value)


def @[m.generated]generated():
    yield @[m42]clean(1)
    if (count := @[m43]clean(2)) > 1:
        yield @[x4]count


class @[m.Body]Body:
    start = @[m44]count(3)

    def @[m.Body.count]count(self):
        return @[m45]count(1) + self.@[m46]price()

    def @[m.Body.price]price(self):
        return 0

    class @[m.Inner]Inner:
        def @[m.Inner.price]price(self):
            return @[m47]price()


def @[m.bodies]bodies():
    return @[m48]Body().@[m49]count() + Body.@[m50]Inner().@[m51]price()


def @[m.patched]patched():
    keep = t.replaced
    t.@[x5]replaced = clean_none
    result = t.@[m52]replaced()
    t.replaced = keep
    return result + @[m53]replaced()


def @[m.clean_none]clean_none():
    return 0


def @[m.late]late():
    return 1


@[m54]late()


def @[m.late.last]late():
    return 2


def @[m.uses_late]uses_late():
    return @[m55]late()


if len(__name__) > 100:
    def @[m.either.one]either():
        return 1
else:
    def @[m.either.two]either():
        return 2


def @[m.uses_either]uses_either():
    return @[m56]either()


def @[m.twins]twins():
    return @[m57]Circle().@[m58]twin()
