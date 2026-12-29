/* note */
#pragma once
int text_length(const char *s); // @decl text_length
void text_copy(char *to, const char *from); // @decl text_copy
int text_equal(const char *a, const char *b); // @decl text_equal
char text_upper(char c); // @decl text_upper
int text_find(const char *s, char c); // @decl text_find
unsigned text_hash(const char *s); // @decl text_hash
