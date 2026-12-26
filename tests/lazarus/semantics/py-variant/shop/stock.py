__all__ = ["price", "total"]


def @[k.price]price():
    return 2


def @[k.total]total():
    return @[k1]price()


def @[k.private]private():
    return 0
