import provider
import provider as short
from pack import deep, exported
from pack import inner
from provider import Alpha, Beta, Child, decorated
from provider import hub as local


def @[m.plain]plain():
    return provider.@[m1]hub() + short.@[m2]hub(2) + @[m3]local() + inner.@[m4]hub()


def @[m.exports]exports():
    return @[m5]deep() + @[m6]exported()


def @[m.classes]classes():
    alpha = @[m7]Alpha(1)
    beta = @[m8]Beta()
    child = @[m9]Child(2)
    return alpha.@[m10]run() + beta.@[m11]run() + child.@[m12]run() + child.@[m13]size


def @[m.parameter]parameter(item: Alpha):
    return item.@[m14]run() + item.@[m15]size


def @[m.untyped]untyped(item):
    return item.@[m16]run()


def @[m.statics]statics():
    return Alpha.@[m17]fixed() + Alpha.@[m18]make().@[m19]run()


def @[m.use_decorated]use_decorated():
    return @[m20]decorated()


def @[m.outer]outer():
    def @[m.nested]nested():
        return @[m21]local(3)
    pick = lambda: @[m22]local(4)
    return @[m23]nested() + @[m24]pick()


def @[m.shadow]shadow(local):
    provider = Beta
    return @[m25]local() + provider.@[n1]hub


def @[m.passed]passed():
    return @[m26]call_it(@[m27]local)


def @[m.call_it]call_it(function):
    return @[m28]function()


def @[m.dynamic]dynamic(name):
    found = @[m40]getattr(provider, "@[n2]hub")
    return @[m41]found() + @[m42]getattr(provider, name)() + @[m43]globals()["plain"]()


def @[m.strings]strings():
    # local() in a comment: @[n3]local()
    return "@[n4]local()"


def @[m.again]again():
    return 1


def @[m.again.last]again():
    return 2


def @[m.use_again]use_again():
    return @[m29]again()


if provider.@[m30]hub():
    def @[m.either.first]either():
        return 1
else:
    def @[m.either.second]either():
        return 2


def @[m.use_either]use_either():
    return @[m31]either()


@[m.renamed]renamed = @[m32]local


def @[m.use_renamed]use_renamed():
    return @[m33]renamed()


class @[m.Body]Body:
    value = @[m34]local(5)

    def @[m.Body.method]method(self, given=@[m35]local()):
        return self.value


def @[m.no_calls]no_calls():
    return 0


@[m36]plain()
