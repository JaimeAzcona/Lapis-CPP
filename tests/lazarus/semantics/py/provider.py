def @[p.hub]hub(value=1):
    return value


def @[p.other]other():
    return @[p1]hub()


class @[p.Alpha]Alpha:
    def @[p.Alpha.init]__init__(self, size):
        self._size = size

    def @[p.Alpha.run]run(self):
        return 1

    @property
    def @[p.Alpha.size]size(self):
        return @[p8]hub(self._size)

    @staticmethod
    def @[p.Alpha.fixed]fixed():
        return 2

    @classmethod
    def @[p.Alpha.make]make(cls):
        return @[p2]cls(3)


class @[p.Beta]Beta:
    def @[p.Beta.run]run(self):
        return 2


class @[p.Child]Child(Alpha):
    def @[p.Child.run]run(self):
        return @[p9]super().@[p3]run() + self.@[p4]helper()

    def @[p.Child.helper]helper(self):
        return self.@[p5]run()


def @[p.wrap]wrap(function):
    def @[p.wrapper]wrapper():
        return @[p6]function()
    return wrapper


@@[p7]wrap
def @[p.decorated]decorated():
    return 5
