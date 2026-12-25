import functools


def @[l.hub]hub(value=1):
    return value


def @[l.other]other(value=1):
    return value


def @[l.wrap]wrap(function):
    @functools.@[l1]wraps(function)
    def @[l.wrapper]wrapper(*args):
        return @[l2]function(*args)
    return wrapper


@@[l3]wrap
def @[l.decorated]decorated():
    return 5


@functools.lru_cache
def @[l.cached]cached():
    return 6


def @[l.replaced]replaced(value=1):
    return 1


@[l.replaced.after]replaced = other


if __name__ == "lib":
    def @[l.either.first]either():
        return 1
else:
    def @[l.either.last]either():
        return 2


def @[l.target]target():
    return 1


@[l.alias]alias = target
partial = functools.partial(@[l4]hub, 3)


def @[l.patched]patched(value=1):
    return 1


def @[l.third]third():
    return 3


def @[l.single]single():
    return 4


class @[l.Base]Base:
    @staticmethod
    def @[l.Base.fixed]fixed():
        return 1

    def @[l.Base.run]run(self):
        return 2

    @property
    def @[l.Base.size]size(self):
        return 3

    @size.setter
    def @[l.Base.size.set]size(self, value):
        self.stored = value

    @property
    def @[l.Base.width]width(self):
        return 4

    def @[l.Base.call]__call__(self):
        return 5


class @[l.Child]Child(Base):
    def @[l.Child.run]run(self):
        return @[l5]super().@[l6]run()


class @[l.Mixed]Mixed(Base):
    def @[l.Mixed.run]run(self):
        return 6


# Here the super() in Child gives the method of Mixed.
class @[l.Both]Both(Child, Mixed):
    pass


class @[l.Meta]Meta(type):
    def @[l.Meta.call]__call__(cls):
        return 7


class @[l.Odd]Odd(metaclass=Meta):
    pass


class @[l.Twice]Twice:
    def @[l.Twice.run]run(self):
        return 1

    run = @[l7]hub
