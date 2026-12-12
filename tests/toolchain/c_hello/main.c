#include <stdio.h>
#include <stdlib.h>

int main(void) {
    int values[] = {3, 1, 2};
    int sum = 0;
    for (size_t i = 0; i < sizeof values / sizeof values[0]; ++i)
        sum += values[i];
    printf("c-hello sum=%d\n", sum);
    return EXIT_SUCCESS;
}
