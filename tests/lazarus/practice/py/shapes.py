"""Shapes."""

# note


class Box:  # @def Box
    def __init__(self, side):
        self.side = side

    def volume(self):  # @def volume
        return self.side ** 3

    def weight(self):  # @def weight.Box
        return self.volume() * 2

    @classmethod
    def unit(cls):  # @def unit
        return cls(1)

    @staticmethod
    def check(side):  # @def check
        return side > 0


class Crate(Box):  # @def Crate
    def weight(self):  # @def weight.Crate
        return self.volume() * 3

    def lid(self):  # @def lid
        return self.side


def area(side):  # @def area
    return side * side


def edge(side, count=4):  # @def edge
    return side * count


def corners():  # @def corners
    return 4
