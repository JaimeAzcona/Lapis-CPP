#include "text.h"

/* note */

namespace text {

int scale(int value) { return value / 10; } // @def scale.text

int trim(const char *s) // @def trim
{
    int n = 0;
    while (s[n] == ' ') n++;
    return n;
}

int pad(int width, char with) { return width + with; } // @def pad

int join(const char *a, const char *b) { return trim(a) + trim(b); } // @def join.two

int join(const char *a, const char *b, const char *c) // @def join.three
{
    return join(a, b) + trim(c);
}

}
