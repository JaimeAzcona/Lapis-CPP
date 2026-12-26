import lib
import lib as library
import pack
from typing import TYPE_CHECKING
from chain import onward, plain
from lib import Base, Both, Child, Odd, Twice, alias, cached, decorated, either, hub, other, partial, replaced, third, wrap
from pack import a as letters
from pack import public, swapped, tried
from pack.stars import starred

if TYPE_CHECKING:
    from pack.a import first as chosen
else:
    from pack.b import starred as chosen

setattr(lib, "patched", other)


def @[a.outer]outer():
    def @[a.inner.first]inner():
        return @[c1]hub(1)
    kept = @[c2]inner()

    def @[a.inner]inner():
        return @[c3]other(1)
    return kept + @[c4]inner()


def @[a.local_class]local_class():
    class @[a.Local]Local:
        value = @[c5]hub()

        def @[a.Local.method.first]method(self):
            return @[c6]other(2)
        kept = method

        def @[a.Local.method]method(self):
            return @[c7]hub(2)
    return @[c8]Local().@[c9]method() + @[c11]Local().@[c10]kept()


def @[a.aliases]aliases():
    return @[d1]public() + @[d2]starred() + pack.@[d3]public() + @[d4]alias() + @[d5]partial() + @[d6]onward() + @[d7]plain() + \
        library.@[d8]hub() + letters.@[d9]first() + lib.@[d10]single()


def @[a.branches]branches():
    return @[e1]swapped() + @[e2]chosen() + @[e3]tried() + pack.@[e4]swapped() + @[e5]either() + @[e6]replaced() + lib.@[e7]replaced()


def @[a.objects]objects(base: Base):
    base.@[f1]size = 4
    return base.@[f2]width + @[f3]base() + Base.@[f4]fixed() + @[f5]Child().@[f6]run() + @[f7]Odd() + (@[f8]Twice().@[f9]run() is not None) + @[f10]Both().@[f11]run()


def @[a.dressed]dressed():
    return @[g1]decorated() + @[g2]cached() + @[g3=hub](hub)(1) + (@[g4]hub or @[g5]other)(1) + lib.@[g6]patched()


def @[a.rebound]rebound():
    call = @[h1]hub

    def @[a.change]change():
        nonlocal call
        call = @[h2]other
        return @[h3]call()
    return @[h4]change() + @[h5]call()


def @[a.set_third]set_third():
    global third
    third = @[h6]hub


def @[a.use_third]use_third():
    return @[h7]third()


def @[a.shadowed]shadowed():
    from lib import other as hub
    return @[h8]hub(1)


def @[a.annotated]annotated():
    first: @[i1]hub(1) = 3
    second: "@[i2]hub(2)" = 4
    third: int = @[i3]hub(3)
    return first + second + third


def @[a.typed]typed(first=@[i4]hub(4), second: @[i5]other(5) = 1) -> @[i6]other(6):
    def @[a.typed.deep]deep(third=@[i7]hub(7)):
        return third

    @@[i8]wrap
    def @[a.typed.dressed]dressed_too():
        return @[i9]other(8)
    return @[i10]deep() + @[i11]dressed_too()


def @[a.collected]collected():
    return [@[j1]hub(x) for x in (1, 2)] + [hub for hub in [@[j2]other]] + [(lambda: @[j3]hub(1))()] + [f"{@[j4]hub(1)}"]


async def @[a.waited]waited():
    return @[j5]hub(7)


async def @[a.waiting]waiting():
    return await @[j6]waited()


def @[a.yielded]yielded():
    yield @[j7]hub(8)


def @[a.compound]compound(value):
    if @[j8]hub(value): pass
    while @[j9]other(0): pass
    match value:
        case _ if @[j10]hub(1): value = {"a: b": 1, "key": @[j11]other(2)}
    note = "(", @[j12]hub(3)
    return value["key"] if (size := @[j13]hub(4)) else note


class @[a.Caller]Caller:
    hub = 1

    def @[a.Caller.go]go(self):
        return @[k1]hub(1) + self.@[k2]stop()

    def @[a.Caller.stop]stop(self):
        return 1


def @[a.chooser]chooser():
    return @[q1]hub


def @[a.values]values(which):
    table = {"hub": @[q2]hub, "other": @[q3]other}
    first = @[q4]table["hub"](1) + @[q5]chooser()@[q11=](2) + @[q6=](table.get(which) or @[q7]other)(3)
    second = @[q8]getattr(lib, "hub")@[q12=](4) + @[q9]table[  # not called (here)
        "other"](5)
    return first + second, f"{@[q10]table['hub'](6)} and {{table[0](7)}}", "table[0](8)"
