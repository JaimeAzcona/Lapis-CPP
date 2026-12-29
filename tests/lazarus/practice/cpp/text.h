/* note */
#pragma once
namespace text {
int scale(int value); // @decl scale.text
int trim(const char *s); // @decl trim
int pad(int width, char with = ' '); // @decl pad
int join(const char *a, const char *b); // @decl join.two
int join(const char *a, const char *b, const char *c); // @decl join.three
}
