#include "text.h"

/* note */

int text_length(const char *s) // @def text_length
{
    int n = 0;
    while (s[n]) n++;
    return n;
}

void text_copy(char *to, const char *from) { while ((*to++ = *from++)) { } } // @def text_copy

int text_equal(const char *a, const char *b) // @def text_equal
{
    while (*a && *a == *b) { a++; b++; }
    return *a == *b;
}

char text_upper(char c) { return c >= 'a' && c <= 'z' ? c - 32 : c; } // @def text_upper

int text_find(const char *s, char c) // @def text_find
{
    for (int i = 0; s[i]; i++) if (s[i] == c) return i;
    return -1;
}

unsigned text_hash(const char *s) // @def text_hash
{
    unsigned h = 5381;
    while (*s) h = h * 33 + (unsigned char)*s++;
    return h;
}
