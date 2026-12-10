/* blind.c -- the smallest useful fuzzer: mutate a seed at random, call the
 * target, repeat. No feedback from the program: that is what "blind" means.
 *
 *   usage: blind SEED-TEXT ITERATIONS [PRNG-SEED]
 *
 * Build it with a sanitizer, or it only finds what crashes outright. C89. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "kv.h"

#define MAXLEN 256

static unsigned long state;

static unsigned long next(void)          /* xorshift32: small, and repeatable */
{
    unsigned long x = state;
    x ^= (x << 13) & 0xFFFFFFFFUL;
    x ^= (x >> 17);
    x ^= (x << 5) & 0xFFFFFFFFUL;
    state = x & 0xFFFFFFFFUL;
    return state;
}

static size_t mutate(const char *seed, unsigned char *buf)
{
    size_t len = strlen(seed);
    int k, ops = 1 + (int)(next() % 6);
    memcpy(buf, seed, len);
    for (k = 0; k < ops; k++) {
        unsigned long what = next() % 4;
        size_t pos = len > 0 ? (size_t)(next() % len) : 0;
        if (what == 0 && len > 0) {                      /* change a byte */
            buf[pos] = (unsigned char)(next() % 256);
        } else if (what == 1 && len < MAXLEN) {          /* insert a byte */
            memmove(buf + pos + 1, buf + pos, len - pos);
            buf[pos] = (unsigned char)(next() % 256);
            len++;
        } else if (what == 2 && len > 0) {               /* delete a byte */
            memmove(buf + pos, buf + pos + 1, len - pos - 1);
            len--;
        } else if (what == 3 && len > 0 && len < MAXLEN / 2) { /* repeat a piece */
            size_t n = 1 + (size_t)(next() % len);
            if (pos + n > len) n = len - pos;
            memmove(buf + pos + n, buf + pos, len - pos);
            len += n;
        }
    }
    return len;
}

int main(int argc, char **argv)
{
    unsigned char buf[MAXLEN * 2];
    unsigned long i, n;
    if (argc < 3) {
        fprintf(stderr, "usage: blind SEED-TEXT ITERATIONS [PRNG-SEED]\n");
        return 2;
    }
    n = strtoul(argv[2], NULL, 10);
    state = argc > 3 ? strtoul(argv[3], NULL, 0) : 0x9E3779B9UL;
    if (state == 0) state = 1;
    for (i = 0; i < n; i++) {
        size_t len = mutate(argv[1], buf);
        (void)kv_run((const char *)buf, len);
    }
    printf("blind: %lu inputs, no fault\n", n);
    return 0;
}
