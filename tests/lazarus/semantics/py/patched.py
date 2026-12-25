import provider


def @[x.replacement]replacement():
    return 9


provider.other = replacement


def @[x.use_patched]use_patched():
    return provider.@[x1]other()
