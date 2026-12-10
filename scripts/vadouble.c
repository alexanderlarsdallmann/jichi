/* vadouble.c -- does this compiler pass the FIRST variadic double correctly?
 *
 * A toolchain probe for scripts/tier-v-arch.sh, like envprobe.c beside it. No jichi
 * code. Prints one line and exits 0 ("ok") or 1 ("WRONG").
 *
 * WHY IT EXISTS. zig 0.17.1 (clang 22) for big-endian ARM with the hard-float ABI,
 * at -O0, moves the first variadic double into the register pair r2:r3 with its two
 * 32-bit words in the wrong order. printf("%g", 0.5) then prints 5.29463e-315, and
 * every such call in jichi's unit suite fails (measured 2026-11-27). At -O2 the same
 * compiler is right; soft-float is right; little-endian is right. It is the
 * compiler's fault, and the rig must be able to tell that from jichi's.
 *
 * The probe does not call printf for the test itself: it reads the argument back
 * with va_arg in a function of its own, so it tests the calling convention and
 * nothing else. Build it at -O0. C89. */
#include <stdarg.h>
#include <stdio.h>

static int first_is(double want, int n, ...)
{
    va_list ap;
    double got;

    va_start(ap, n);
    got = va_arg(ap, double);
    va_end(ap);
    return got == want;
}

int main(void)
{
    double a = 0.5;
    double b = 50.5871234;

    /* `n` takes the first core register, so the double is the first variadic
     * argument and lands where printf's first one does. */
    if (first_is(a, 1, a) && first_is(b, 1, b)) {
        printf("first-variadic-double ok\n");
        return 0;
    }
    printf("first-variadic-double WRONG\n");
    return 1;
}
