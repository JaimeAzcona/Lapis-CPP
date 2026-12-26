from tools import count


class @[s.Shape]Shape:
    sides = 0

    def @[s.Shape.init]__init__(self, size):
        self.size = @[s1]count(size)

    def @[s.Shape.area]area(self):
        return self.size

    def @[s.Shape.describe]describe(self):
        return self.@[s2]area() + self.@[s3]half

    @property
    def @[s.Shape.half]half(self):
        return self.size // 2

    @classmethod
    def @[s.Shape.small]small(cls):
        return @[s4]cls(1)

    @staticmethod
    def @[s.Shape.unit]unit():
        return @[s5]count(0)


class @[s.Square]Square(Shape):
    def @[s.Square.init]__init__(self, size):
        super().@[s6]__init__(size)
        self.count = 3

    def @[s.Square.area]area(self):
        return super().@[s7]area() * self.@[x1]count

    def @[s.Square.unit]unit(self):
        return Shape.@[s8]unit()


class @[s.Circle]Circle:
    def @[s.Circle.area]area(self):
        return 3

    def @[s.Circle.call]__call__(self, value):
        return value

    twin = area
