#include "api.h"

static int @[api.helper]helper(int value) { return value + 1; }

int @[api.twice]twice(int value) { return @[a1]helper(value) * 2; }

int @[api.apply]apply(int (*step)(int), int value) { return @[a2]step(value); }
