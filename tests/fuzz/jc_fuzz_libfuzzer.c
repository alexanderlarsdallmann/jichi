/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_fuzz_libfuzzer.c - libFuzzer entry point (FUZZ=1). See jc_fuzz.h.
 *
 * The deterministic in-tree driver (jc_fuzz_main.c) is what `make ci` runs: it
 * is hermetic, seeded, and needs no toolchain beyond the project's own. It is
 * also a blind mutator -- it cannot see which branches an input reached, so on a
 * structured input (JSON, SSE framing, YAML frontmatter, LSP headers) it spends
 * most of its budget on bytes that die at the first parse check. Coverage
 * feedback is what gets past that wall, and it is the whole reason to have this.
 *
 * What it is NOT, stated because the tempting claim is wrong: it would not have
 * caught M269's broken path-fence boundary check. That break survived 20,000
 * blind iterations because the ASSERTION could not reach it -- mutating a
 * relative seed never synthesizes the absolute root prefix -- and coverage
 * guidance would not have synthesized that prefix either. The fix was rewriting
 * the property to glue the fuzz bytes onto the root itself. No fuzzer, however
 * guided, finds a bug the target never asks about.
 *
 * So this is the opt-in depth pass, never part of ci: one binary, the target
 * chosen by JC_FUZZ_TARGET, reusing the SAME registry the deterministic driver
 * walks -- a target written once is fuzzed both ways, and a find from either can
 * be committed to tests/fuzz/corpus/<target>/ where the deterministic runner
 * replays it forever.
 *
 * Why one env-selected binary rather than one binary per target: libFuzzer's own
 * CLI already owns the corpus directory, iteration count and timeout knobs, so
 * the only thing left to choose is the target -- and N link rules for N targets
 * would be Makefile churn for nothing.
 *
 *   make libfuzz TARGET=prop_pathfence
 *
 * TIME IS AN ORACLE HERE TOO. The deterministic driver fails an input that
 * needs more processor time than JC_FUZZ_SLOW_MS (one second by default, 0
 * turns the check off; jc_fuzz_main.c says why and how). This entry point had
 * no such check: libFuzzer's own -timeout is wall time, 1200 s by default, and
 * its slow-unit report starts at ten seconds. So the same input was a failure
 * in the gate and a pass in the deep search. Now the rule is one: the input
 * runs to its end, is timed with clock(), and over the bound this process
 * says what it measured and calls abort(). libFuzzer then keeps the input as
 * a crash file, which is how a slow input gets a name and a place.
 */
#include "jc_fuzz.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* libFuzzer's contract. Declared here (not in jc_fuzz.h) because nothing in the
 * project calls them -- the fuzzer runtime does. */
int LLVMFuzzerInitialize(int *argc, char ***argv);
int LLVMFuzzerTestOneInput(const unsigned char *data, size_t len);

static jc_fuzz_fn g_fn = NULL;
static const char *g_name = "";
static unsigned long g_slow_ms = 1000UL;

/* JC_FUZZ_SLOW_MS: a number as strtoul reads it (decimal, 0x.., 0..), 0 is
 * "off". Anything that is not wholly a number is a usage error: a typo must
 * not quietly become "off". */
static void resolve_slow_ms(void)
{
    const char *v = getenv("JC_FUZZ_SLOW_MS");
    char *end = NULL;
    unsigned long n;

    if (v == NULL || v[0] == '\0') {
        return;
    }
    n = strtoul(v, &end, 0);
    if (end == v || *end != '\0') {
        fprintf(stderr, "jc_fuzz_lf: JC_FUZZ_SLOW_MS must be a number of "
                        "milliseconds (0 turns the check off), not '%s'\n", v);
        exit(2);
    }
    g_slow_ms = n;
}

static void resolve_target(void)
{
    const char *want = getenv("JC_FUZZ_TARGET");
    int i;

    if (want != NULL && want[0] != '\0') {
        for (i = 0; i < JC_FUZZ_N_TARGETS; i++) {
            if (strcmp(want, JC_FUZZ_TARGETS[i].name) == 0) {
                g_fn = JC_FUZZ_TARGETS[i].fn;
                g_name = JC_FUZZ_TARGETS[i].name;
                resolve_slow_ms();
                return;
            }
        }
    }
    /* Unset or unknown: name the valid set and stop. Failing loudly beats
     * silently fuzzing an arbitrary target for an hour. */
    fprintf(stderr, "jc_fuzz_lf: set JC_FUZZ_TARGET to one of:\n");
    for (i = 0; i < JC_FUZZ_N_TARGETS; i++) {
        fprintf(stderr, "  %s\n", JC_FUZZ_TARGETS[i].name);
    }
    exit(2);
}

/* The target is chosen HERE, before libFuzzer runs anything. It used to be
 * chosen on the first input, and a missing or misspelt JC_FUZZ_TARGET then
 * called exit(2) from inside the fuzz callback. libFuzzer reads an exit there
 * as a defect of the target: it printed "fuzz target exited" with a stack,
 * wrote crash-da39a3ee... (the empty input) into the working directory, which
 * is the tree, and ended with its own exit 77 after several seconds. A typo in
 * a variable was reported as a crash of jichi. From here an exit is an exit. */
int LLVMFuzzerInitialize(int *argc, char ***argv)
{
    (void)argc;
    (void)argv;
    resolve_target();
    return 0;
}

int LLVMFuzzerTestOneInput(const unsigned char *data, size_t len)
{
    if (g_fn == NULL) {
        resolve_target();
    }
    {
        clock_t t0 = clock();
        double ms;
        g_fn(data, len);
        ms = (double)(clock() - t0) * 1000.0 / (double)CLOCKS_PER_SEC;
        if (g_slow_ms != 0UL && ms > (double)g_slow_ms) {
            fprintf(stderr,
                    "FUZZ: %s: one input of %lu byte(s) took %.0f ms of processor "
                    "time; the bound is %lu ms (JC_FUZZ_SLOW_MS; 0 turns the check "
                    "off). The input ran to its end: this is a measurement, not a "
                    "deadline.\n",
                    g_name, (unsigned long)len, ms, g_slow_ms);
            abort();
        }
    }
    return 0; /* libFuzzer: non-zero is reserved for future use */
}
