/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_fuzz_main.c - in-tree deterministic fuzzer (M123).
 *
 * No dependencies: a seeded PRNG + a mutation loop. Runs a bounded number of
 * iterations per target so it fits `make ci` (hermetic + reproducible), while
 * `make fuzz ITERS=<big>` / a specific TARGET drive longer hunts. Pair with
 * SAN=1 (ASan+UBSan) -- that is what actually catches the bugs.
 *
 * Reproducing a find: rerun with the SAME `JC_FUZZ_SEED` and `TARGET`; the mutation
 * sequence is deterministic, so it recreates the exact crashing input.
 *
 * WHERE A MUTATION STARTS (the review of 2026-11-24). Until then every input
 * started from the target's one seed string, and the files of the corpus were
 * replayed and never mutated: a past find was checked for ever and its
 * neighbourhood never searched. Measured on that tree: a thousand times more
 * inputs reached 9 % more lines, and a known defect was not found from the
 * shipped seed in two million inputs but was found, in two of three random
 * sequences, from a seed of the right shape. The starting point is the lever,
 * so:
 *   - a mutated input starts from a BASE: the seed string, or any corpus file
 *     of the target that fits the mutation buffer;
 *   - corpus files are read in SORTED order of their names. readdir's order
 *     differs between file systems, and it now decides which inputs run; one
 *     commit must give one verdict on every machine;
 *   - a SPLICE edit copies a run of bytes from another base;
 *   - a DICTIONARY edit inserts a token from tests/fuzz/dict/<target>, the
 *     format's own words: one per line; '#' starts a comment line; in a token
 *     \n, \r, \t, \\, \# and \xHH stand for the byte they name, because the
 *     words that matter most are often a line end ("\n\n" ends an SSE event);
 *   - each target has its OWN random sequence (the run's seed mixed with the
 *     target's name), where all targets used to share one;
 *   - README* and dot-files in a corpus directory are documentation, and are
 *     neither replayed nor used as a base.
 * The last line prints a checksum over every input that ran, so "the same
 * inputs on another machine" is a number to compare, not a belief.
 * A WORD LIST MUST NOT CONTAIN THE ANSWER: a token that is itself the trigger
 * of a known defect makes the fuzzer "find" what its author already knew.
 *
 * TIME IS AN ORACLE TOO (the review of 2026-11-24, finding F27). Every input is
 * timed, and a target FAILS when one input needs more processor time than a
 * bound: one second by default, `JC_FUZZ_SLOW_MS=<ms>` to change it, 0 to turn
 * the check off. Until this, an input that took four minutes was a pass, and
 * that is how a glob matcher with exponential cost stood in a fuzzed function:
 * fourteen stars against forty letters ran for 213 s and reported "ok".
 *   - It is a MEASUREMENT, not a cap: the input runs to its end and is judged
 *     afterwards. Nothing is killed, so a failure is a time that was measured,
 *     never a deadline that fired. The price is that a slow input costs its
 *     full time once before the run fails.
 *   - PROCESSOR time (clock()), not wall time: the gate runs beside other work,
 *     and a loaded host must not manufacture findings.
 *   - The offending input is written under ${TMPDIR:-/tmp}, never into the
 *     tree, and its path is printed.
 *   - Each target's line reports its slowest input, so the margin to the bound
 *     is a number that anyone can read off a green run.
 */
#include "jc_fuzz.h"

#include "jc_snprintf.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <dirent.h>

#define FUZZ_MAX 4096

/* A committed crash input may exceed the mutation cap, so replay reads up to
 * this much per file. */
#define CORPUS_MAX 1048576L

static unsigned long g_state;

/* The time oracle's state: the bound in milliseconds (0 = off) and, per
 * target, the slowest input seen so far. */
static unsigned long g_slow_ms = 1000UL;
static double g_slowest_ms;

/* What a mutation may start from, and the words it may insert (per target). */
struct fuzz_base {
    unsigned char *data;
    size_t len;
};
static struct fuzz_base *g_bases;
static int g_nbases;
static char **g_dict;
static int g_ndict;

/* FNV-1a over every input that runs (bytes, then the length): two runs that
 * print the same value ran the same inputs in the same order. */
static unsigned long g_sum = 2166136261UL;

static void sum_input(const unsigned char *data, size_t len)
{
    size_t i;
    for (i = 0; i < len; i++) {
        g_sum ^= (unsigned long)data[i];
        g_sum = (g_sum * 16777619UL) & 0xFFFFFFFFUL;
    }
    g_sum ^= (unsigned long)(len & 0xFFFFFFFFUL);
    g_sum = (g_sum * 16777619UL) & 0xFFFFFFFFUL;
}

/* Run one input through a target and time it. On an input over the bound:
 * save it outside the tree, say what was measured, and fail the run. */
static void run_one(const struct jc_fuzz_target *t, const unsigned char *data,
                    size_t len)
{
    clock_t t0;
    double ms;

    sum_input(data, len);
    t0 = clock();
    t->fn(data, len);
    ms = (double)(clock() - t0) * 1000.0 / (double)CLOCKS_PER_SEC;
    if (ms > g_slowest_ms) g_slowest_ms = ms;
    if (g_slow_ms != 0UL && ms > (double)g_slow_ms) {
        char path[1024];
        const char *dir = getenv("TMPDIR");
        FILE *f;
        if (dir == NULL || dir[0] == '\0') dir = "/tmp";
        path[0] = '\0';
        if (jc_snprintf(path, sizeof(path), "%s/jichi_fuzz_slow_%s.bin", dir,
                        t->name) >= 0) {
            f = fopen(path, "wb");
            if (f != NULL) {
                if (len > 0) (void)fwrite(data, 1, len, f);
                fclose(f);
            } else {
                path[0] = '\0';
            }
        }
        printf("SLOW\n");
        fflush(stdout);
        fprintf(stderr,
                "FUZZ: %s: one input of %lu byte(s) took %.0f ms of processor "
                "time; the bound is %lu ms (JC_FUZZ_SLOW_MS; 0 turns the check "
                "off). The input ran to its end: this is a measurement, not a "
                "deadline.\n",
                t->name, (unsigned long)len, ms, g_slow_ms);
        if (path[0] != '\0') {
            fprintf(stderr, "FUZZ: the input was saved as %s\n", path);
        }
        exit(1);
    }
}

static unsigned long xorshift(void)
{
    /* xorshift32 (deterministic; seeded). */
    unsigned long x = g_state;
    x ^= (x << 13) & 0xFFFFFFFFUL;
    x ^= (x >> 17);
    x ^= (x << 5) & 0xFFFFFFFFUL;
    g_state = x & 0xFFFFFFFFUL;
    return g_state;
}

static unsigned rnd(unsigned n)
{
    return (n == 0) ? 0 : (unsigned)(xorshift() % n);
}

/* Insert `n` bytes at a random position of buf[0..*len), as far as the buffer
 * allows. */
static void insert_bytes(unsigned char *buf, size_t *len,
                         const unsigned char *src, size_t n)
{
    size_t pos;
    if (*len >= FUZZ_MAX) return;
    if (n > FUZZ_MAX - *len) n = FUZZ_MAX - *len;
    if (n == 0) return;
    pos = rnd((unsigned)(*len + 1));
    memmove(buf + pos + n, buf + pos, *len - pos);
    memcpy(buf + pos, src, n);
    *len += n;
}

/* Build a mutated buffer in `buf` (cap FUZZ_MAX) from one of the target's
 * bases; return its length. One to six edits, as before; the edits now include
 * a splice from another base and a dictionary token, where the target has
 * them. */
static size_t mutate(unsigned char *buf)
{
    const struct fuzz_base *b = &g_bases[rnd((unsigned)g_nbases)];
    size_t len = b->len;
    unsigned nkinds = 6;
    unsigned k_splice = 0, k_dict = 0;
    int ops, k;

    if (len > 0) memcpy(buf, b->data, len);
    if (g_nbases > 1) k_splice = nkinds++;
    if (g_ndict > 0) k_dict = nkinds++;

    ops = 1 + (int)rnd(6);
    for (k = 0; k < ops; k++) {
        unsigned choice = rnd(nkinds);
        size_t pos;
        if (choice == 0 && len > 0) {            /* bit flip */
            pos = rnd((unsigned)len);
            buf[pos] ^= (unsigned char)(1u << rnd(8));
        } else if (choice == 1 && len > 0) {     /* set byte */
            pos = rnd((unsigned)len);
            buf[pos] = (unsigned char)rnd(256);
        } else if (choice == 2 && len < FUZZ_MAX) { /* insert */
            pos = rnd((unsigned)(len + 1));
            memmove(buf + pos + 1, buf + pos, len - pos);
            buf[pos] = (unsigned char)rnd(256);
            len++;
        } else if (choice == 3 && len > 0) {     /* delete */
            pos = rnd((unsigned)len);
            memmove(buf + pos, buf + pos + 1, len - pos - 1);
            len--;
        } else if (choice == 4 && len > 0) {     /* truncate */
            len = rnd((unsigned)len);
        } else if (choice == 5 && len > 0 && len < FUZZ_MAX / 2) { /* dup region */
            size_t n = 1 + rnd((unsigned)len);
            if (len + n > FUZZ_MAX) n = FUZZ_MAX - len;
            memcpy(buf + len, buf, n);
            len += n;
        } else if (k_splice != 0 && choice == k_splice) { /* splice from a base */
            const struct fuzz_base *o = &g_bases[rnd((unsigned)g_nbases)];
            if (o->len > 0) {
                size_t n = 1 + rnd((unsigned)o->len);
                size_t off = rnd((unsigned)(o->len - n + 1));
                insert_bytes(buf, &len, o->data + off, n);
            }
        } else if (k_dict != 0 && choice == k_dict) {     /* a word of the format */
            const char *w = g_dict[rnd((unsigned)g_ndict)];
            insert_bytes(buf, &len, (const unsigned char *)w, strlen(w));
        }
    }
    return len;
}

static int cmp_names(const void *a, const void *b)
{
    return strcmp(*(char *const *)a, *(char *const *)b);
}

static char *dup_str(const char *s)
{
    size_t n = strlen(s) + 1;
    char *d = (char *)malloc(n);
    if (d != NULL) memcpy(d, s, n);
    return d;
}

/* Add buf[0..len) to the bases (a copy). Inputs over the mutation cap are
 * replayed by the caller and not used as a base. Out of memory: the base is
 * simply not added. */
static void add_base(const unsigned char *data, size_t len)
{
    struct fuzz_base *nb;
    unsigned char *copy;
    if (len > FUZZ_MAX) return;
    nb = (struct fuzz_base *)realloc(g_bases,
                                     (size_t)(g_nbases + 1) * sizeof(*nb));
    if (nb == NULL) return;
    g_bases = nb;
    copy = (unsigned char *)malloc(len > 0 ? len : 1);
    if (copy == NULL) return;
    if (len > 0) memcpy(copy, data, len);
    g_bases[g_nbases].data = copy;
    g_bases[g_nbases].len = len;
    g_nbases++;
}

static void free_bases_and_dict(void)
{
    int i;
    for (i = 0; i < g_nbases; i++) free(g_bases[i].data);
    free(g_bases);
    g_bases = NULL;
    g_nbases = 0;
    for (i = 0; i < g_ndict; i++) free(g_dict[i]);
    free(g_dict);
    g_dict = NULL;
    g_ndict = 0;
}

static int hex_val(int c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

/* Replace the escapes of a dictionary line in place: \n \r \t \\ \# and \xHH.
 * \x00 is refused (a token is a C string here), and so is any other escape:
 * returns 0 for a line that cannot be read, so that a typo is seen and not
 * inserted as two odd bytes. */
static int unescape_token(char *t)
{
    char *r = t, *w = t;
    while (*r != '\0') {
        if (*r != '\\') { *w++ = *r++; continue; }
        r++;
        if (*r == 'n') { *w++ = '\n'; r++; }
        else if (*r == 'r') { *w++ = '\r'; r++; }
        else if (*r == 't') { *w++ = '\t'; r++; }
        else if (*r == '\\') { *w++ = '\\'; r++; }
        else if (*r == '#') { *w++ = '#'; r++; }
        else if (*r == 'x' && hex_val(r[1]) >= 0 && hex_val(r[2]) >= 0) {
            int v = hex_val(r[1]) * 16 + hex_val(r[2]);
            if (v == 0) return 0;
            *w++ = (char)v;
            r += 3;
        } else {
            return 0;
        }
    }
    *w = '\0';
    return w != t;
}

/* Read <root>/<target>: one token per line; an empty line or one that starts
 * with '#' is skipped. No file: no dictionary, which is the common case. A
 * line that cannot be read stops the run: a word list with a typo in it would
 * otherwise search with fewer words than its author wrote, in silence. */
static void load_dict(const struct jc_fuzz_target *t, const char *root)
{
    char path[1024];
    char line[512];
    FILE *f;

    if (jc_snprintf(path, sizeof(path), "%s/%s", root, t->name) < 0) return;
    f = fopen(path, "rb");
    if (f == NULL) return;
    while (fgets(line, (int)sizeof(line), f) != NULL) {
        size_t n = strlen(line);
        char **nd;
        while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = '\0';
        if (n == 0 || line[0] == '#') continue;
        if (!unescape_token(line)) {
            fprintf(stderr, "fuzz: %s: a line of the word list cannot be read "
                    "(escapes are \\n \\r \\t \\\\ \\# \\xHH, and not \\x00)\n", path);
            fclose(f);
            exit(2);
        }
        nd = (char **)realloc(g_dict, (size_t)(g_ndict + 1) * sizeof(*nd));
        if (nd == NULL) break;
        g_dict = nd;
        g_dict[g_ndict] = dup_str(line);
        if (g_dict[g_ndict] == NULL) break;
        g_ndict++;
    }
    fclose(f);
}

/* Replay every file in tests/fuzz/corpus/<target>/ through the target before
 * mutating, in sorted order of the names, and keep each one that fits the
 * mutation buffer as a base. Replaying is what turns a past find into a
 * permanent regression: commit the crashing bytes as corpus/<target>/crash-<desc>
 * and every future run re-executes them, no seed/PRNG archaeology needed.
 * Returns the number of files replayed. */
static unsigned long replay_corpus(const struct jc_fuzz_target *t,
                                   const char *root)
{
    char path[1024];
    DIR *d;
    struct dirent *e;
    unsigned char *buf;
    char **names = NULL;
    int nnames = 0;
    int i;
    unsigned long n = 0;

    if (jc_snprintf(path, sizeof(path), "%s/%s", root, t->name) < 0) return 0;
    d = opendir(path);
    if (d == NULL) return 0; /* no corpus for this target: fine */

    while ((e = readdir(d)) != NULL) {
        char **nn;
        if (e->d_name[0] == '.') continue;
        /* documentation beside the inputs, not an input */
        if (strncmp(e->d_name, "README", 6) == 0) continue;
        nn = (char **)realloc(names, (size_t)(nnames + 1) * sizeof(*nn));
        if (nn == NULL) break;
        names = nn;
        names[nnames] = dup_str(e->d_name);
        if (names[nnames] == NULL) break;
        nnames++;
    }
    closedir(d);
    if (nnames > 1) qsort(names, (size_t)nnames, sizeof(*names), cmp_names);

    /* One buffer for the whole directory, not one per file: the read buffer is
     * 1 MB and the contents are consumed before the next iteration. */
    buf = (unsigned char *)malloc((size_t)CORPUS_MAX);
    for (i = 0; buf != NULL && i < nnames; i++) {
        FILE *f;
        size_t got;
        if (jc_snprintf(path, sizeof(path), "%s/%s/%s", root, t->name,
                        names[i]) < 0) continue;
        f = fopen(path, "rb");
        if (f == NULL) continue;
        got = fread(buf, 1, (size_t)CORPUS_MAX, f);
        fclose(f);
        run_one(t, buf, got);
        add_base(buf, got);
        n++;
    }
    free(buf);
    for (i = 0; i < nnames; i++) free(names[i]);
    free(names);
    return n;
}

/* The run's seed mixed with the target's name (FNV-1a), so that each target
 * has a random sequence of its own. Never 0: xorshift must not start there. */
static unsigned long target_state(unsigned long seed, const char *name)
{
    unsigned long h = 2166136261UL;
    const unsigned char *p = (const unsigned char *)name;
    while (*p != '\0') {
        h ^= (unsigned long)*p++;
        h = (h * 16777619UL) & 0xFFFFFFFFUL;
    }
    h = (h ^ seed) & 0xFFFFFFFFUL;
    return (h == 0UL) ? 1UL : h;
}

/* A number from the environment, read WHOLE or refused. strtoul stops at the
 * first character it cannot use and returns what it had: "1e7" was 1, and
 * `make fuzz TARGET=json ITERS=1e7`, the command this file's own Makefile
 * comment gave for hunting one target hard, ran ONE mutation and printed ok
 * (measured 2026-12-04: the same input checksum as ITERS=1, in 0.005 s).
 * "fast" was 0, and for JC_FUZZ_SLOW_MS 0 means "do not time the inputs". A
 * number that is half read is a different run than the one that was asked
 * for, with nothing to show it. Decimal, 0x.. and 0.. are read as before. */
static unsigned long env_ulong(const char *name, unsigned long def)
{
    const char *v = getenv(name);
    char *end = NULL;
    unsigned long n;

    if (v == NULL || v[0] == '\0') return def;
    n = strtoul(v, &end, 0);
    if (end == v || *end != '\0') {
        fprintf(stderr,
                "fuzz: %s must be a whole number, not '%s' (decimal, or 0x.. "
                "for hexadecimal; an exponent such as 1e7 is not read: write "
                "10000000)\n", name, v);
        exit(2);
    }
    return n;
}

int main(int argc, char **argv)
{
    const char *only = (argc > 1 && argv[1][0] != '\0') ? argv[1] : NULL;
    unsigned long seed = env_ulong("JC_FUZZ_SEED", 0x9E3779B9UL);
    unsigned long iters = env_ulong("JC_FUZZ_ITERS", 3000UL);
    unsigned char buf[FUZZ_MAX];
    const char *corpus = getenv("JC_FUZZ_CORPUS");
    const char *dict = getenv("JC_FUZZ_DICT");
    int i;
    int ran = 0;

    if (corpus == NULL || corpus[0] == '\0') corpus = "tests/fuzz/corpus";
    if (dict == NULL || dict[0] == '\0') dict = "tests/fuzz/dict";
    g_slow_ms = env_ulong("JC_FUZZ_SLOW_MS", 1000UL);

    if (seed == 0) seed = 1; /* xorshift must not start at 0 */
    printf("fuzz: seed=0x%lx iters=%lu/target%s%s\n", seed, iters,
           only ? " target=" : "", only ? only : "");
    if (g_slow_ms != 0UL) {
        printf("fuzz: an input over %lu ms of processor time fails its target\n",
               g_slow_ms);
    } else {
        printf("fuzz: inputs are not timed (JC_FUZZ_SLOW_MS=0)\n");
    }

    for (i = 0; i < JC_FUZZ_N_TARGETS; i++) {
        const struct jc_fuzz_target *t = &JC_FUZZ_TARGETS[i];
        unsigned long n;
        unsigned long ncorpus;
        int nbases, ndict;
        if (only != NULL && strcmp(only, t->name) != 0) continue;
        printf("  fuzz: %-14s ", t->name);
        fflush(stdout); /* so a sanitizer abort shows which target */
        g_state = target_state(seed, t->name);
        g_slowest_ms = 0.0;
        /* the seed string is always a base, also when it is empty */
        add_base((const unsigned char *)(t->seed != NULL ? t->seed : ""),
                 t->seed != NULL ? strlen(t->seed) : 0);
        if (g_nbases == 0) {
            fprintf(stderr, "fuzz: out of memory\n");
            return 2;
        }
        load_dict(t, dict);
        /* the committed corpus first: a past find must fail fast, and before
         * any mutation can mask it */
        ncorpus = replay_corpus(t, corpus);
        /* the seed itself, unmutated */
        if (t->seed != NULL) {
            run_one(t, (const unsigned char *)t->seed, strlen(t->seed));
        }
        /* the empty input */
        run_one(t, (const unsigned char *)"", 0);
        for (n = 0; n < iters; n++) {
            size_t len = mutate(buf);
            run_one(t, buf, len);
        }
        /* Report the corpus denominator: a replay count is the difference
         * between "the committed finds passed" and "there were none to run". */
        nbases = g_nbases;
        ndict = g_ndict;
        free_bases_and_dict();
        if (ncorpus > 0 || ndict > 0) {
            printf("ok (corpus:%lu; bases:%d; words:%d; slowest input %.1f ms)\n",
                   ncorpus, nbases, ndict, g_slowest_ms);
        } else {
            printf("ok (slowest input %.1f ms)\n", g_slowest_ms);
        }
        ran++;
    }

    if (only != NULL && ran == 0) {
        fprintf(stderr, "fuzz: no target named '%s'\n", only);
        return 2;
    }
    printf("fuzz: %d target(s) ok; inputs checksum 0x%08lx\n", ran, g_sum);
    return 0;
}
