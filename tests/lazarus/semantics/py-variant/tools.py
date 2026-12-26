def @[t.clean]clean(value):
    return value


def @[t.count]count(value, start=1):
    return value + start


def @[t.logged]logged(function):
    def @[t.wrapper]wrapper(*items):
        return @[t1]function(*items)
    return wrapper


def @[t.tagged]tagged(name):
    def @[t.dress]dress(function):
        return function
    return dress


@@[t2]logged
def @[t.wrapped]wrapped(value):
    return @[t3]clean(value)


@@[t4]tagged("clean")
def @[t.labelled]labelled(value):
    return @[t5]count(value)


def @[t.replaced]replaced():
    return @[t6]count(1)


try:
    from missing_module import fancy
except ImportError:
    def @[t.fancy]fancy():
        return 5
