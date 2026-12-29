from shapes import Box, Crate, corners, edge, area as surface  # @decl area surface
from tools import Counter
import tools
import tools as kit

# note


def local_sum(a, b):  # @def local_sum
    return a + b


def use_box(v):
    return Box(v)  # @use Box


def use_crate(v):
    return Crate(v)  # @use Crate


def use_volume(box: Box):
    return box.volume()  # @use volume


def use_weight(box: Box):
    return box.weight()  # @use weight.Box


def use_crate_weight(crate: Crate):
    return crate.weight()  # @use weight.Crate


def use_unit():
    return Box.unit()  # @use unit


def use_check(v):
    return Box.check(v)  # @use check


def use_lid(crate: Crate):
    return crate.lid()  # @use lid


def use_surface(v):
    return surface(v)  # @use area surface


def use_edge(v):
    return edge(v, count=3)  # @use edge


def use_corners():
    return corners()  # @use corners


def use_trim(text):
    return tools.trim(text)  # @use trim


def use_pad(text):
    return kit.pad(text)  # @use pad


def use_join(text):
    return kit.join(text, "x")  # @use join


def use_total():
    return tools.total([1, 2])  # @use total


def use_counter():
    return Counter()  # @use Counter


def use_add(counter: Counter):
    counter.add(1)  # @use add


def use_last(counter: Counter):
    return counter.last()  # @use last


def use_local(v):
    return local_sum(v, 1)  # @use local_sum


def use_nested(v):
    def inner(x):  # @def inner
        return x + 1
    return inner(v)  # @use inner
