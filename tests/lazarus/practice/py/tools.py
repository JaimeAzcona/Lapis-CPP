"""Tools."""

# note


def trim(text):  # @def trim
    return text.strip()


def pad(text, width=8):  # @def pad
    return text.ljust(width)


def join(first, *rest):  # @def join
    return "".join((first,) + rest)


def total(values):  # @def total
    result = 0
    for value in values:
        result += value
    return result


class Counter:  # @def Counter
    def __init__(self):
        self.items = []

    def add(self, item):  # @def add
        self.items.append(item)

    def last(self):  # @def last
        return self.items[-1]
