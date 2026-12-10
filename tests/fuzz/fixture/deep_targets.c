/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* deep_targets.c - a registry of three PLANTED targets, for the tools around
 * the fuzzers and never for jichi itself. tests/smoke/fuzz_deep_lint.sh links
 * it in place of jc_fuzz_targets.c, so that the deep pass (scripts/
 * fuzz-deep.sh), the keeper (tests/fuzz/keep.sh) and the two drivers' time
 * oracle can be shown to REPORT something: a tool that prints "nothing found"
 * has to be seen finding first.
 *
 *   planted_crash  aborts on an input that begins with the three bytes F U Z.
 *                  A coverage-guided search finds that in well under a
 *                  second; a blind one almost never does. Compiled with
 *                  -DJC_FUZZ_FIXTURE_FIXED it does not abort: the "fixed"
 *                  build, against which a kept input must turn green.
 *   planted_slow   burns processor time on an input of two bytes or more:
 *                  about forty times as long as on a shorter one. The time
 *                  oracle must fail it when the bound stands between the
 *                  two. A search starts from one byte and reaches two within
 *                  its first inputs, so this finding does not depend on luck.
 *   planted_clean  has a few branches and no defect: a search grows its
 *                  corpus and reports no finding.
 */
#include "../jc_fuzz.h"

#include <stdlib.h>
#include <time.h>

static volatile unsigned long g_sink;

static void planted_crash(const unsigned char *data, size_t len)
{
    if (len >= 3 && data[0] == 'F') {
        if (data[1] == 'U') {
            if (data[2] == 'Z') {
#ifndef JC_FUZZ_FIXTURE_FIXED
                abort();
#else
                g_sink++;
#endif
            }
        }
    }
}

/* Spin until the process has used MS milliseconds of processor time. */
static void burn(unsigned long ms)
{
    clock_t t0 = clock();
    while ((double)(clock() - t0) * 1000.0 / (double)CLOCKS_PER_SEC < (double)ms) {
        g_sink++;
    }
}

static void planted_slow(const unsigned char *data, size_t len)
{
    (void)data;
    if (len >= 2) {
        burn(200UL);
    } else {
        burn(5UL);
    }
}

static void planted_clean(const unsigned char *data, size_t len)
{
    size_t i;
    unsigned long n = 0UL;
    for (i = 0; i < len && i < 8; i++) {
        if (data[i] == 'a') n += 1UL;
        else if (data[i] == 'b') n += 2UL;
        else if (data[i] == 'c') n += 4UL;
    }
    g_sink += n;
}

const struct jc_fuzz_target JC_FUZZ_TARGETS[] = {
    { "planted_crash", planted_crash, "x" },
    { "planted_slow", planted_slow, "x" },
    { "planted_clean", planted_clean, "x" }
};
const int JC_FUZZ_N_TARGETS = 3;

char *jc_fuzz_dup0(const unsigned char *data, size_t len)
{
    char *s = (char *)malloc(len + 1);
    size_t i;
    if (s == NULL) return NULL;
    for (i = 0; i < len; i++) s[i] = (char)data[i];
    s[len] = '\0';
    return s;
}

void jc_fuzz_pathfence(const unsigned char *data, size_t len)
{
    (void)data;
    (void)len;
}
