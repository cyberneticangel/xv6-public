// uptime.c - print after entering the kernel

#include "types.h"
#include "user.h"

int main(void) {
    printf(1, "%d ticks\n", uptime());
    exit();
}