/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_harness_review.c - `jichi-harness review` (M1232, batch H14, wave 2):
 * the C89 port of the 2026-10-27 hardening-host drive's review.sh (the r1..r13
 * behaviour list; the calibrate/note surfaces are wave 3).
 *
 * Contract: docs/internal/drive/2026-11-05-harness-port/notes/M1232.md. Ported
 * reference (read line by line): docs/internal/drive/
 * 2026-10-27-hardening-host/review.sh.
 *
 * The verb OWNS the whole reviewer run: the scratch clone (r4), the jichi
 * config copy (r5), the prompt substitution (r6), the meta timestamps (r7),
 * the key by env name only (r9), the spawn (r10), the REVIEW.md/answer.md
 * fallback (r11), the summary line (r12) and the run's rc (r13). It is a
 * printer and a messenger: it carries no verdict logic of its own.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <time.h>
#include <fcntl.h>
#include <ctype.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#include "jc_platform.h"
#include "jc_path.h"
#include "jc_mem.h"
#include "jc_vec.h"
#include "jc_snprintf.h"
#include "jc_proc.h"
#include "jc_spawn.h"
#include "jc_json.h"

#include "jc_fcntl.h"
#include "jc_harness_config.h"
#include "jc_harness_push.h"
#include "jc_harness_notify.h"
#include "jc_harness_review.h"

#define RV_CAP_PATH 4352
#define RV_CAP_SHA 96
#define RV_CAP_LABEL 256
#define RV_CAP_SMALL 512
#define RV_KEY_NAME "JICHI_API_KEY"
#define RV_DEFAULT_MODEL "qwen27b"
#define RV_KEY_CAP 1100
#define RV_ENV_CAP 6144

/* r10's argv: jichi + 16 fixed/variable slots + the NULL (17 + 1). */
#define RV_ARGC 19

/* r10: the reference's fence (kept; unmeasured -- it bounds the reviewer's
 * blast radius, not a measurement; M1232.md LIMITS row). */
#define RV_MAX_TOOL_CALLS "4000"

/* r5: the reference's `_comment` (review.sh's python block, byte-for-byte;
 * one element, like the reference). */
#define RV_COMMENT \
    "review.sh: a copy of the drive config for the host reviewer run; " \
    "it differs in the shell fence, no verify key, maxParallelAgents 2."

/* r6: the compiled-in copy of reviewer-prompt.txt (verbatim, the @...@
 * fields intact). C89 guarantees only 509 chars per string literal -- and the
 * build's -Werror=overlength-strings counts AFTER adjacent literals are
 * concatenated -- so the text is carried as an array of per-line strings and
 * joined at run time (the scaffold idiom, jc_scaffold.c's FILE_* packs). */
static const char *const RV_PROMPT_LINES[] = {
    "You are the independent reviewer of one batch of the jichi hardening drive. You did not write this code. Nobody will\n",
    "tell you what it is meant to do except the findings it claims to fix, so read those yourself; do not trust a commit\n",
    "message or the drive's log about what a fix achieves. Your review is a second opinion for the lead and the operator:\n",
    "`make ci` decides merges, and your job is to find what a green `make ci` cannot see.\n",
    "\n",
    "Your workspace is @WORK@, a scratch clone of the repository at the batch head @HEAD@. Master, the batch's base, is\n",
    "@BASE@. Everything you change in the clone is thrown away after you finish. Work only in the clone and the scratch space, and\n",
    "write your review to @OUT@/REVIEW.md, outside the clone.\n",
    "\n",
    "The batch: `git -C @WORK@ log --reverse --format='%h %s' @BASE@..@HEAD@`. The milestones are named in the subjects\n",
    "(Mnnnn, with the finding ids such as C-08 or R01-N1). The findings are in\n",
    "docs/internal/drive/2026-10-17-hardening/FINDINGS.md and docs/internal/2026-10-17-hardening-review/findings-index.md\n",
    "(the review that raised them is under docs/internal/2026-10-17-hardening-review/). A milestone is a red test,\n",
    "a fix and a record; the record commits change documents only. Review the code and test commits.\n",
    "\n",
    "For each milestone, by effect, in this order:\n",
    "1. Read the finding's own text, then the fix diff (`git show <fix>`). Write down, in one sentence, what the fix must\n",
    "   guarantee. Take it from the finding and from the relevant standard (an RFC's address ranges, POSIX, C89), not from\n",
    "   the commit message.\n",
    "2. Undo the fix only, in the clone: `git show <fix> -- src | git apply -R`. Rebuild with `make -j8 WERROR=1 jichi\n",
    "   smoke-tools` (and `make WERROR=1 test` when the test is a unit test). Run the milestone's test: it must go red.\n",
    "   Then restore with `git checkout -- .` and rebuild.\n",
    "3. Perturb per check. For each assertion the new test adds, break the ONE line of the fix it guards, and see THAT\n",
    "   check go red. A check that stays green guards nothing; report it.\n",
    "4. Test the neighbours. For a classifier, a parser, a guard or a redirect rule, list the inputs that share its\n",
    "   decision and try them against the fixed code with the real binary. Examples: the adjacent address ranges and\n",
    "   prefix lengths, the documented exceptions, the other encodings, a redirect to the same host and port, a name that\n",
    "   resolves to two addresses, the empty and the maximal input. A fix that refuses too much is as wrong as one that\n",
    "   refuses too little. Report each neighbour with the command and its output.\n",
    "5. For a memory fix (a use-after-free, an overflow, a wild write), run its test in a `make SAN=1` build.\n",
    "\n",
    "Rules:\n",
    "- Smoke drivers: `mkdir -p /tmp/rv-$$ && TMPDIR=/tmp/rv-$$ sh tests/smoke/<name>.sh < /dev/null`. The mock model is\n",
    "  tests/tools/mockmodel (`make smoke-tools`). A headless jichi run takes `< /dev/null`.\n",
    "- Never put `timeout`, `--deadline` or `| head` on a command that measures or reproduces something.\n",
    "- Never push, never commit anywhere but the scratch clone, never touch a path outside the clone, the scratch space and @OUT@.\n",
    "- Never use a model other than the ones configured; you need no model call to review.\n",
    "\n",
    "REVIEW.md, and the end of your reply: one row per milestone with a verdict:\n",
    "- HOLDS: the fix meets the finding, its test went red without it, every check fired, the neighbours behave;\n",
    "- WEAK: the fix holds, but a check is vacuous, a neighbour is untested, or the test never went red;\n",
    "- WRONG: the fix misses the finding, or breaks a neighbour.\n",
    "Under each row, give the commands you ran and the lines they printed. A verdict without its commands is not one.\n",
    NULL
};

/* Join the prompt's per-line array into one buffer (the scaffold's
 * jc_scaffold_file_text idiom). An arena buffer; NULL on OOM. */
static char *rv_prompt_text(struct jc_arena *a)
{
    size_t i;
    size_t t = 0;
    size_t n;
    size_t di;
    char *buf;

    for (i = 0; RV_PROMPT_LINES[i] != NULL; i++) {
        t += strlen(RV_PROMPT_LINES[i]);
    }
    buf = (char *)jc_arena_calloc(a, t + 1);
    if (buf == NULL) {
        return NULL;
    }
    di = 0;
    for (i = 0; RV_PROMPT_LINES[i] != NULL; i++) {
        n = strlen(RV_PROMPT_LINES[i]);
        memcpy(buf + di, RV_PROMPT_LINES[i], n);
        di += n;
    }
    buf[di] = '\0';
    return buf;
}

/* --- small helpers (refusals, paths, stamps) -------------------------------- */

static int rv_usage(void)
{
    fprintf(stderr,
            "review: usage: jichi-harness review <BASE> <HEAD> [LABEL]\n");
    return 2;
}

/* One `review: <msg>` line on stderr, exit 1 (the sibling land port's die). */
static int rv_die(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "review: ");
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
    return 1;
}

static int rv_mkdir_p(const char *path)
{
    char buf[RV_CAP_PATH];
    size_t i, len;

    len = strlen(path);
    if (len + 1 > sizeof buf) {
        return -1;
    }
    memcpy(buf, path, len + 1);
    for (i = 1; i < len; i++) {
        if (buf[i] == '/') {
            buf[i] = '\0';
            if (access(buf, F_OK) != 0) {
                if (mkdir(buf, 0755) != 0) {
                    return -1;
                }
            }
            buf[i] = '/';
        }
    }
    if (access(buf, F_OK) != 0) {
        if (mkdir(buf, 0755) != 0) {
            return -1;
        }
    }
    return 0;
}

/* r12: the basename of a path (the reference's `basename "$f"`). */
static void rv_basename(const char *path, char *out, size_t cap)
{
    const char *p;
    size_t n;

    p = strrchr(path, '/');
    if (p == NULL) {
        p = path;
    } else {
        p++;
    }
    n = strlen(p);
    if (n >= cap) {
        n = cap - 1;
    }
    memcpy(out, p, n);
    out[n] = '\0';
}

/* r12: the count of lines of `path` that NAME the whole word `word`
 * (the reference's `grep -c -w <word> <f>`: a whole-word match anywhere
 * on the line counts the line once). 0 when the file is unreadable. */
static int rv_count_word(const char *path, const char *word, struct jc_arena *a)
{
    char *raw = NULL;
    int count = 0;
    const char *p;
    size_t wl;

    if (jc_read_file(path, &raw, NULL, a) != JC_OK) {
        return 0;
    }
    wl = strlen(word);
    p = raw;
    while (*p != '\0') {
        const char *nl;
        size_t ln;
        size_t i;
        nl = strchr(p, '\n');
        if (nl != NULL) {
            ln = (size_t)(nl - p);
        } else {
            ln = strlen(p);
        }
        i = 0;
        while (i <= ln && ln >= wl) {
            if (i + wl <= ln && strncmp(p + i, word, wl) == 0) {
                if ((i == 0 || !isalnum((unsigned char)p[i - 1])) &&
                    (i + wl == ln ||
                     !isalnum((unsigned char)p[i + wl]))) {
                    count++;
                    break;
                }
            }
            i++;
        }
        if (nl == NULL) {
            break;
        }
        p = nl + 1;
    }
    return count;
}

/* Format the r12 summary line into a buffer. Returns the buffer pointer.
 * Format: "review: rc=<N>, <basename> <bytes> B, lines naming a verdict: <nh> HOLDS, <nw> WEAK, <nx> WRONG (<R>)"
 * This is used both by rv_run_core (printf) and by the note path (to extract the summary for the title). */
static char *rv_format_summary(int run_rc, const char *review_file, const char *R,
                               char *buf, size_t cap, struct jc_arena *a)
{
    int nh, nw, nx;
    char base_name[RV_CAP_SMALL];
    unsigned long bytes;
    struct stat fst;

    nh = rv_count_word(review_file, "HOLDS", a);
    nw = rv_count_word(review_file, "WEAK", a);
    nx = rv_count_word(review_file, "WRONG", a);
    rv_basename(review_file, base_name, sizeof base_name);
    if (stat(review_file, &fst) != 0) {
        bytes = 0;
    } else {
        bytes = (unsigned long)fst.st_size;
    }
    jc_snprintf(buf, cap, "review: rc=%d, %s %lu B, lines naming a verdict: %d HOLDS, %d WEAK, %d WRONG (%s)",
                run_rc, base_name, bytes, nh, nw, nx, R);
    return buf;
}

/* r7's stamp: the reference's `date '+%F %T %z'`, without a date child --
 * strftime for the local wall clock, then the local UTC offset as %+05ld
 * minutes (the sibling verbs' hand-rolled idiom; glibc's timegm is not
 * exposed under the build's _POSIX_C_SOURCE, so the wall clock is read
 * back as UTC by the proleptic-Gregorian days-from-civil arithmetic). */
static time_t rv_utc_from_tm(const struct tm *tmv)
{
    long y = tmv->tm_year + 1900;
    long m = tmv->tm_mon + 1;
    long d = tmv->tm_mday;
    long era, yoe, doy, doe, days;

    y -= (m <= 2) ? 1 : 0;
    era = (y >= 0 ? y : y - 399) / 400;
    yoe = y - era * 400;
    doy = (153L * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    days = era * 146097 + doe - 719468;
    return (time_t)(days * 86400L + tmv->tm_hour * 3600L
                    + tmv->tm_min * 60L + tmv->tm_sec);
}

static void rv_stamp(char *out, size_t cap)
{
    struct tm tmv;
    struct tm *tmr;
    time_t t;
    int n;

    t = time(NULL);
    tmr = localtime_r(&t, &tmv);
    if (tmr == NULL) {
        jc_snprintf(out, cap, "unknown");
        return;
    }
    n = (int)strftime(out, cap, "%Y-%m-%d %H:%M:%S", tmr);
    if (n == 0) {
        jc_snprintf(out, cap, "unknown");
        return;
    }
    /* the zone offset, %z's form: ` ±HHMM` (the reference's
     * date '+%F %T %z' shape; date(1) prints the leading space). */
    {
        long off_min;
        int sign;
        int oh;
        int om;

        off_min = (rv_utc_from_tm(tmr) - t) / 60L;
        sign = (off_min < 0) ? 1 : 0;
        if (off_min < 0) {
            off_min = -off_min;
        }
        oh = (int)(off_min / 60);
        om = (int)(off_min % 60);
        n += jc_snprintf(out + n, cap - (size_t)n, " %c%02d%02d",
                         sign ? '-' : '+', oh, om);
    }
    out[n] = '\0';
}

/* r9: read the model key file in the parent, trimmed of CR/LF/whitespace
 * (the reference's `tr -d "\n\r"`). The value lands ONLY in `out`; nothing
 * prints it. 1 on success. */
static int rv_read_key(const char *key_path, char *out, size_t cap,
                       struct jc_arena *a)
{
    char *raw = NULL;
    jc_size len = 0;

    if (key_path == NULL || key_path[0] == '\0') {
        rv_die("the model key file is absent in the config");
        return 0;
    }
    if (jc_read_file(key_path, &raw, &len, a) != JC_OK) {
        rv_die("could not read the model key file");
        return 0;
    }
    while (len > 0 && (raw[len - 1] == '\n' || raw[len - 1] == '\r' ||
                       raw[len - 1] == ' ' || raw[len - 1] == '\t')) {
        len--;
    }
    if (len == 0 || len + 1 > cap) {
        rv_die("the model key file is empty or too long");
        return 0;
    }
    memcpy(out, raw, len);
    out[len] = '\0';
    return 1;
}

/* r2: resolve a ref to a commit in the push repository (the reference's
 * `git -C $P rev-parse --verify -q "$ref"`). 1 on success. */
static int rv_resolve_commit(const char *push_repo, const char *ref,
                             char *out, struct jc_arena *a)
{
    const char *args[5];
    int an = 0;
    char raw[RV_CAP_SHA];
    int rc;
    size_t n;

    args[an++] = "rev-parse";
    args[an++] = "--verify";
    args[an++] = "-q";
    args[an++] = (char *)ref;
    args[an++] = NULL;

    rc = jc_hp_git_run(a, push_repo, NULL, 0, NULL, 0,
                       args, an, RV_CAP_SHA, raw, NULL);
    if (rc != 0 || raw[0] == '\0') {
        return 0;
    }
    n = strlen(raw);
    while (n > 0 && (raw[n - 1] == '\n' || raw[n - 1] == '\r')) {
        n--;
    }
    if (n == 0 || n >= RV_CAP_SHA) {
        return 0;
    }
    memcpy(out, raw, n);
    out[n] = '\0';
    return 1;
}

/* r6: the reference's `printf '%.8s'`. */
static void rv_sha8(const char *full, char *out)
{
    memcpy(out, full, 8);
    out[8] = '\0';
}

/* One pass of the reference's sed: replace every occurrence of `from` in
 * `str` with `to`. Returns an arena buffer, NULL on OOM. */
static char *rv_subst(const char *str, const char *from, const char *to,
                      struct jc_arena *a)
{
    size_t flen, tlen, slen;
    size_t nocc = 0;
    size_t i;
    jc_size cap;
    char *buf;
    size_t di;

    flen = strlen(from);
    tlen = strlen(to);
    slen = strlen(str);
    if (flen == 0) {
        buf = (char *)jc_arena_calloc(a, slen + 1);
        if (buf != NULL) {
            memcpy(buf, str, slen + 1);
        }
        return buf;
    }
    for (i = 0; i + flen <= slen; i++) {
        if (strncmp(str + i, from, flen) == 0) {
            nocc++;
        }
    }
    cap = slen + nocc * (tlen - flen) + 1;
    buf = (char *)jc_arena_calloc(a, cap);
    if (buf == NULL) {
        return NULL;
    }
    di = 0;
    for (i = 0; i < slen; i++) {
        if (i + flen <= slen && strncmp(str + i, from, flen) == 0) {
            memcpy(buf + di, to, tlen);
            di += tlen;
            i += flen - 1;
        } else {
            buf[di++] = str[i];
        }
    }
    buf[di] = '\0';
    return buf;
}

/* D2: the resolved reviewer program -- host.reviewJichi when the config
 * names one, else the `jichi` beside the running harness (the run verb's
 * default_jichi_bin idiom). 1 on success. */
static int rv_jichi_bin(const struct jc_harness_config *cfg, char *out,
                        size_t cap)
{
    char self[RV_CAP_PATH];
    char *slash;

    if (cfg->host_review_jichi != NULL && cfg->host_review_jichi[0] != '\0') {
        if (strlen(cfg->host_review_jichi) + 1 > cap) {
            return 0;
        }
        memcpy(out, cfg->host_review_jichi,
               strlen(cfg->host_review_jichi) + 1);
        return 1;
    }
    if (jc_self_exe(self, sizeof self) != JC_OK) {
        return 0;
    }
    slash = strrchr(self, '/');
    if (slash == NULL) {
        return 0;
    }
    if (jc_snprintf(out, cap, "%s/jichi", self) < 0) {
        return 0;
    }
    return 1;
}

/* This cJSON subset has no delete-item helper: splice the member out with
 * the same links cJSON_ReplaceItemInObject maintains (including the
 * container's tail cache, M1085) and free the detached node. */
static void rv_json_delete(cJSON *o, const char *name)
{
    cJSON *m;

    if (o == NULL || name == NULL) {
        return;
    }
    m = o->child;
    while (m != NULL) {
        cJSON *next;
        next = m->next;
        if (m->string != NULL && strcmp(m->string, name) == 0) {
            if (m->prev != NULL) {
                m->prev->next = next;
            } else {
                o->child = next;
            }
            if (next != NULL) {
                next->prev = m->prev;
            }
            if (o->tail == m) {
                o->tail = m->prev;
            }
            m->prev = NULL;
            m->next = NULL;
            cJSON_Delete(m);
            return;
        }
        m = next;
    }
}

/* r5: the reviewer's jichi config is a COPY of the drive's with the four
 * changes (CHANGED from python3 -I: the port is C; the JSON round-trip keeps
 * the drive config's field order, not a byte copy -- recorded in M1232.md).
 * Written to `dst`. 1 on success. */
static int rv_copy_config(const struct jc_harness_config *cfg, const char *R,
                          const char *dst, struct jc_arena *a)
{
    char drive_conf[RV_CAP_PATH];
    char *raw = NULL;
    cJSON *root;
    cJSON *arr;
    char *printed;

    if (cfg->jichi_config != NULL && cfg->jichi_config[0] != '\0') {
        if (jc_snprintf(drive_conf, sizeof drive_conf, "%s",
                        cfg->jichi_config) < 0) {
            rv_die("the config copy failed");
            return 0;
        }
    } else {
        if (jc_snprintf(drive_conf, sizeof drive_conf,
                        "%s/conf/jichi-config.json", cfg->dir) < 0) {
            rv_die("the config copy failed");
            return 0;
        }
    }
    if (jc_read_file(drive_conf, &raw, NULL, a) != JC_OK) {
        rv_die("the config copy failed");
        return 0;
    }
    root = jc_json_parse(raw);
    if (root == NULL || !cJSON_IsObject(root)) {
        rv_die("the config copy failed");
        return 0;
    }
    /* the four changes, each replacing whatever the drive config carries. */
    rv_json_delete(root, "_comment");
    if (cJSON_AddStringToObject(root, "_comment", RV_COMMENT) == NULL) {
        cJSON_Delete(root);
        rv_die("the config copy failed");
        return 0;
    }
    rv_json_delete(root, "shellFenceAllow");
    arr = cJSON_AddArrayToObject(root, "shellFenceAllow");
    if (arr == NULL) {
        cJSON_Delete(root);
        rv_die("the config copy failed");
        return 0;
    }
    {
        cJSON *item;
        item = cJSON_CreateString("/tmp");
        if (item == NULL || !cJSON_AddItemToArray(arr, item)) {
            cJSON_Delete(root);
            rv_die("the config copy failed");
            return 0;
        }
    }
    {
        char e2[RV_CAP_PATH];
        char e3[RV_CAP_PATH];
        char e4[RV_CAP_PATH];
        cJSON *item;
        if (jc_snprintf(e2, sizeof e2, "%s/out", R) < 0 ||
            jc_snprintf(e3, sizeof e3, "%s/home/.jichi.d/tool-output", R) < 0 ||
            jc_snprintf(e4, sizeof e4, "%s/home/.cache", R) < 0) {
            cJSON_Delete(root);
            rv_die("the config copy failed");
            return 0;
        }
        item = cJSON_CreateString(e2);
        if (item == NULL || !cJSON_AddItemToArray(arr, item)) {
            cJSON_Delete(root);
            rv_die("the config copy failed");
            return 0;
        }
        item = cJSON_CreateString(e3);
        if (item == NULL || !cJSON_AddItemToArray(arr, item)) {
            cJSON_Delete(root);
            rv_die("the config copy failed");
            return 0;
        }
        item = cJSON_CreateString(e4);
        if (item == NULL || !cJSON_AddItemToArray(arr, item)) {
            cJSON_Delete(root);
            rv_die("the config copy failed");
            return 0;
        }
    }
    rv_json_delete(root, "verify");
    if (cJSON_AddNumberToObject(root, "maxParallelAgents", 2) == NULL) {
        cJSON_Delete(root);
        rv_die("the config copy failed");
        return 0;
    }
    printed = cJSON_PrintUnformatted(root);
    cJSON_Delete(root);
    if (printed == NULL) {
        rv_die("the config copy failed");
        return 0;
    }
    {
        FILE *f;
        int ok;

        /* Check 37 (portability_lint) reads the mode's LITERAL at the fopen
         * call; a non-literal it names ?non-literal and cannot verify. The
         * binary mode is therefore a literal at the point of use, not
         * trusted in the caller (M1246 W2b: the rv_write_file helper's
         * parameter mode was the check's last site; inlined here). */
        f = fopen(dst, "wb");
        if (f == NULL) {
            ok = 0;
        } else {
            ok = (fputs(printed, f) >= 0);
            if (fclose(f) != 0) {
                ok = 0;
            }
        }
        if (!ok) {
            free(printed);
            rv_die("the config copy failed");
            return 0;
        }
    }
    free(printed);
    return 1;
}

/* r6: the prompt is the template with the four substitutions (@BASE@/@HEAD@
 * -> the two sha8, @WORK@ -> R/j, @OUT@ -> R/out), written to R/prompt.md.
 * The substituted text is returned (arena) for the -p argv slot. 1 on
 * success; the prompt.md file is left unwritten on a failure. */
static int rv_write_prompt(const char *text, const char *work, const char *out,
                           const char *b8, const char *h8,
                           const char *dst, char **subst_out,
                           struct jc_arena *a)
{
    char *stage;
    char *next;

    stage = rv_subst(text, "@BASE@", b8, a);
    if (stage == NULL) {
        return 0;
    }
    next = rv_subst(stage, "@HEAD@", h8, a);
    if (next == NULL) {
        return 0;
    }
    stage = next;
    next = rv_subst(stage, "@WORK@", work, a);
    if (next == NULL) {
        return 0;
    }
    stage = next;
    next = rv_subst(stage, "@OUT@", out, a);
    if (next == NULL) {
        return 0;
    }
    stage = next;
    {
        FILE *f;
        int ok;

        /* Check 37 (portability_lint): the binary mode is a literal at the
         * point of use (the rv_write_file parameter mode inlined, W2b). */
        f = fopen(dst, "wb");
        if (f == NULL) {
            ok = 0;
        } else {
            ok = (fputs(stage, f) >= 0);
            if (fclose(f) != 0) {
                ok = 0;
            }
        }
        if (!ok) {
            return 0;
        }
    }
    *subst_out = stage;
    return 1;
}

/* r10 + r9: spawn the reviewer with the reference's exact argv (headless;
 * the key is NEVER on argv -- it travels in the env vector by the NAME
 * JICHI_API_KEY), stdin devnull, stdout to the answer file, stderr to the
 * run's stderr file, own process group (M461), scrubbed env (M130) plus
 * {JICHI_API_KEY, HOME}. Returns the run's rc (128+signal when the child
 * died to one); -1 when no child could be started or reaped. */
static int rv_spawn_review(const char *jichi_bin, const char *cfg_path,
                           const char *model, const char *work,
                           const char *esc_j, const char *esc_out,
                           const char *journal, const char *prompt,
                           const char *answer, const char *errfile,
                           const char *home, const char *key)
{
    char *argv[RV_ARGC];
    char key_env[RV_ENV_CAP];
    char home_env[RV_ENV_CAP];
    char *env[2];
    struct jc_vec envv;
    struct jc_spawn_req req;
    pid_t pid;
    int st;
    int answer_fd;
    int err_fd;
    int i;
    int rc;

    argv[0] = (char *)jichi_bin;
    argv[1] = (char *)"--config";
    argv[2] = (char *)cfg_path;
    argv[3] = (char *)"--model";
    argv[4] = (char *)model;
    argv[5] = (char *)"-C";
    argv[6] = (char *)work;
    argv[7] = (char *)"--edit-scope";
    argv[8] = (char *)esc_j;
    argv[9] = (char *)"--edit-scope";
    argv[10] = (char *)esc_out;
    argv[11] = (char *)"--max-tool-calls";
    argv[12] = (char *)RV_MAX_TOOL_CALLS;
    argv[13] = (char *)"--journal";
    argv[14] = (char *)journal;
    argv[15] = (char *)"-p";
    argv[16] = (char *)prompt;
    argv[17] = NULL;
    argv[18] = NULL;

    if (jc_snprintf(key_env, sizeof key_env, "%s=%s", RV_KEY_NAME, key) <= 0) {
        return -1;
    }
    if (jc_snprintf(home_env, sizeof home_env, "HOME=%s", home) <= 0) {
        return -1;
    }
    env[0] = key_env;
    env[1] = home_env;
    jc_vec_init(&envv, sizeof(char *));
    for (i = 0; i < 2; i++) {
        if (jc_vec_push(&envv, &env[i]) != JC_OK) {
            jc_vec_free(&envv);
            return -1;
        }
    }
    answer_fd = open(answer, O_WRONLY | O_CREAT | O_TRUNC | JC_O_BINARY, 0644);
    err_fd = open(errfile, O_WRONLY | O_CREAT | O_TRUNC | JC_O_BINARY, 0644);
    if (answer_fd < 0 || err_fd < 0) {
        if (answer_fd >= 0) {
            close(answer_fd);
        }
        if (err_fd >= 0) {
            close(err_fd);
        }
        jc_vec_free(&envv);
        return -1;
    }
    /* the fds are dup2'd into the child (M472); CLOEXEC keeps the parent's
     * table clean if the spawn below is refused. */
    (void)fcntl(answer_fd, F_SETFD, FD_CLOEXEC);
    (void)fcntl(err_fd, F_SETFD, FD_CLOEXEC);

    memset(&req, 0, sizeof req);
    req.argv = argv;
    req.fd_stdin = JC_SPAWN_DEVNULL;
    req.fd_stdout = answer_fd;
    req.fd_stderr = err_fd;
    req.new_pgroup = 1;
    req.scrub_env = 1;
    req.env = &envv;

    st = 0;
    rc = (jc_spawn(&req, &pid) == JC_OK) ? 0 : -1;
    jc_vec_free(&envv);
    close(answer_fd);
    close(err_fd);
    if (rc != 0) {
        return -1;
    }
    if (jc_proc_reap_bounded(pid, 0L, NULL, &st) != 0) {
        return -1;
    }
    if (WIFEXITED(st)) {
        return WEXITSTATUS(st);
    }
    if (WIFSIGNALED(st)) {
        return 128 + WTERMSIG(st);
    }
    return -1;
}

/* r1..r13: the whole reviewer run. */
static int rv_run_core(const char *config_path, const char *push_repo,
                       const char *review_model, const char *base,
                       const char *head, const char *label,
                       struct jc_arena *a)
{
    struct jc_harness_config cfg;
    char push_repo_buf[RV_CAP_PATH];
    const char *model;
    char bfull[RV_CAP_SHA], hfull[RV_CAP_SHA];
    char b8[16], h8[16];
    char R[RV_CAP_PATH];
    char out_dir[RV_CAP_PATH];
    char home_dir[RV_CAP_PATH];
    char tmp_dir[RV_CAP_PATH];
    char clone_path[RV_CAP_PATH];
    char config_dst[RV_CAP_PATH];
    char prompt_path[RV_CAP_PATH];
    char meta_path[RV_CAP_PATH];
    char answer_path[RV_CAP_PATH];
    char err_path[RV_CAP_PATH];
    char journal_path[RV_CAP_PATH];
    /* M1250 (card 188): the reviewer's edit-scope globs are WORKSPACE-RELATIVE
     * literals (the "j" star-star and the "out" star-star) -- not buffers, so
     * they need no sizing math.
     * The reference review.sh:56-57's absolute globs are CHANGED (reason below
     * at the r10 call): the pin's M981 relativization (jc_env_path_in_scope
     * matches a glob against the workspace-RELATIVE form of the tool path)
     * makes an absolute-led glob match NOTHING, so both scopes were dead and
     * every file-tool write was refused (observed on review/f6af85e2). The
     * workspace is now $R (the review dir, parent of j/ and out/) and the two
     * scopes are the relative globs, which name the same two writable trees. */
    const char *esc_j = "j/**";
    const char *esc_out = "out/**";
    char jichi_bin[RV_CAP_PATH];
    char key[RV_KEY_CAP];
    char home_path[RV_CAP_PATH];
    char *prompt;
    char meta_line[RV_CAP_SMALL + 256];
    char stamp[64];
    char review_file[RV_CAP_PATH];
    struct stat fst;
    int run_rc;

    /* r1: two required args, one optional label (exit 2). */
    if (base == NULL || base[0] == '\0' || head == NULL || head[0] == '\0') {
        return rv_usage();
    }

    /* The config (exit 2 when the verb cannot start from it). */
    if (config_path == NULL || config_path[0] == '\0') {
        rv_die("the --config is absent (review needs the drive's config)");
        return 2;
    }
    memset(&cfg, 0, sizeof cfg);
    if (jc_harness_config_load(config_path, &cfg, a) != JC_OK) {
        rv_die("could not load the config");
        return 1;
    }
    if (cfg.dir == NULL || cfg.dir[0] == '\0') {
        rv_die("the config's dir is absent");
        return 2;
    }

    /* D1: the model -- the argument, else the config's host.reviewModel,
     * else the reference's default (the 2026-11-05 measurement). */
    if (review_model != NULL && review_model[0] != '\0') {
        model = review_model;
    } else if (cfg.host_review_model != NULL &&
               cfg.host_review_model[0] != '\0') {
        model = cfg.host_review_model;
    } else {
        model = RV_DEFAULT_MODEL;
    }

    /* The push repository (the flag, else the config). */
    if (push_repo != NULL && push_repo[0] != '\0') {
        if (strlen(push_repo) + 1 > sizeof push_repo_buf) {
            rv_die("the push repo path is too long");
            return 2;
        }
        memcpy(push_repo_buf, push_repo, strlen(push_repo) + 1);
    } else if (cfg.host_push_repo != NULL && cfg.host_push_repo[0] != '\0') {
        if (strlen(cfg.host_push_repo) + 1 > sizeof push_repo_buf) {
            rv_die("the push repo path is too long");
            return 2;
        }
        memcpy(push_repo_buf, cfg.host_push_repo,
               strlen(cfg.host_push_repo) + 1);
    } else {
        {
            const char *push_home =
                (cfg.host_push_home != NULL && cfg.host_push_home[0] != '\0')
                    ? cfg.host_push_home : cfg.dir;
            if (jc_snprintf(push_repo_buf, sizeof push_repo_buf,
                            "%s/push.git", push_home) < 0) {
                rv_die("the push repo path is too long");
                return 2;
            }
        }
    }

    /* r2: BASE and HEAD resolve as commits in the push repository
     * (base first, so a refused base leaves head unchecked). */
    if (!rv_resolve_commit(push_repo_buf, base, bfull, a)) {
        rv_die("%s is not in push.git", base);
        return 1;
    }
    if (!rv_resolve_commit(push_repo_buf, head, hfull, a)) {
        rv_die("%s is not in push.git", head);
        return 1;
    }
    rv_sha8(bfull, b8);
    rv_sha8(hfull, h8);

    /* r3: the label (default: HEAD's sha8); the label dir must be fresh. */
    if (label != NULL && label[0] != '\0') {
        if (strlen(label) + 1 > RV_CAP_LABEL) {
            rv_die("the label is too long");
            return 1;
        }
        if (jc_snprintf(R, sizeof R, "%s/review/%s", cfg.dir, label) < 0) {
            rv_die("the review dir path is too long");
            return 1;
        }
    } else {
        if (jc_snprintf(R, sizeof R, "%s/review/%s", cfg.dir, h8) < 0) {
            rv_die("the review dir path is too long");
            return 1;
        }
    }
    if (access(R, F_OK) == 0) {
        rv_die("%s exists; refusing to reuse it", R);
        return 1;
    }

    /* The workspace paths. */
    if (jc_snprintf(out_dir, sizeof out_dir, "%s/out", R) < 0 ||
        jc_snprintf(home_dir, sizeof home_dir, "%s/home", R) < 0 ||
        jc_snprintf(tmp_dir, sizeof tmp_dir, "%s/tmp", R) < 0 ||
        jc_snprintf(clone_path, sizeof clone_path, "%s/j", R) < 0 ||
        jc_snprintf(config_dst, sizeof config_dst, "%s/jichi-config.json",
                    R) < 0 ||
        jc_snprintf(prompt_path, sizeof prompt_path, "%s/prompt.md", R) < 0 ||
        jc_snprintf(meta_path, sizeof meta_path, "%s/meta.txt", R) < 0 ||
        jc_snprintf(answer_path, sizeof answer_path, "%s/out/answer.md",
                    R) < 0 ||
        jc_snprintf(err_path, sizeof err_path, "%s/out/stderr.txt", R) < 0 ||
        jc_snprintf(journal_path, sizeof journal_path,
                    "%s/out/journal.jsonl", R) < 0 ||
        jc_snprintf(home_path, sizeof home_path, "%s/home", R) < 0) {
        rv_die("the review dir path is too long");
        return 1;
    }

    /* r4: the workspace and the scratch clone. */
    if (rv_mkdir_p(out_dir) != 0 || rv_mkdir_p(home_dir) != 0 ||
        rv_mkdir_p(tmp_dir) != 0 || rv_mkdir_p(clone_path) != 0) {
        rv_die("could not create the review dir structure");
        return 1;
    }
    {
        char git_out[RV_CAP_SHA];
        const char *args[7]; /* six words and the NULL that ends them */
        int an = 0;
        args[an++] = "clone";
        args[an++] = "-q";
        args[an++] = "--no-local";
        args[an++] = "--no-checkout";
        args[an++] = (char *)push_repo_buf;
        args[an++] = (char *)clone_path;
        args[an++] = NULL;
        if (jc_hp_git_run(a, R, NULL, 0, NULL, 0,
                          args, an, (int)sizeof git_out, git_out, NULL) != 0) {
            rv_die("the clone failed");
            return 1;
        }
    }
    {
        char git_out2[RV_CAP_SHA];
        const char *args[5];
        int an = 0;
        args[an++] = "checkout";
        args[an++] = "-q";
        args[an++] = "--detach";
        args[an++] = (char *)h8;
        args[an++] = NULL;
        if (jc_hp_git_run(a, clone_path, NULL, 0, NULL, 0,
                          args, an, (int)sizeof git_out2, git_out2, NULL) != 0) {
            rv_die("the checkout failed");
            return 1;
        }
        /* the clone's identity (repo config, not env). */
        {
            char git_out3[RV_CAP_SHA];
            const char *args2[4];
            int an2 = 0;
            args2[an2++] = "config";
            args2[an2++] = "user.email";
            args2[an2++] = "reviewer@localhost";
            args2[an2++] = NULL;
            (void)jc_hp_git_run(a, clone_path, NULL, 0, NULL, 0,
                                args2, an2, (int)sizeof git_out3, git_out3, NULL);
        }
        {
            char git_out4[RV_CAP_SHA];
            const char *args3[4];
            int an3 = 0;
            args3[an3++] = "config";
            args3[an3++] = "user.name";
            args3[an3++] = "scratch reviewer";
            args3[an3++] = NULL;
            (void)jc_hp_git_run(a, clone_path, NULL, 0, NULL, 0,
                                args3, an3, (int)sizeof git_out4, git_out4, NULL);
        }
    }

    /* r5: the jichi config copy, with the four changes. */
    if (!rv_copy_config(&cfg, R, config_dst, a)) {
        return 1;
    }

    /* r6: the prompt with the four substitutions (the substituted text is
     * held for the -p argv slot below). */
    {
        char *text = rv_prompt_text(a);
        if (text == NULL ||
            !rv_write_prompt(text, clone_path, out_dir, b8, h8, prompt_path,
                             &prompt, a)) {
            rv_die("the prompt could not be written");
            return 1;
        }
    }

    /* r7: the meta file's start line. */
    rv_stamp(stamp, sizeof stamp);
    if (jc_snprintf(meta_line, sizeof meta_line,
                    "review %s..%s model %s start %s\n",
                    b8, h8, model, stamp) < 0) {
        rv_die("the meta line is too long");
        return 1;
    }
    {
        FILE *f;
        int ok;

        /* Check 37 (portability_lint): the binary mode is a literal at the
         * point of use (the rv_write_file parameter mode inlined, W2b). */
        f = fopen(meta_path, "wb");
        if (f == NULL) {
            ok = 0;
        } else {
            ok = (fputs(meta_line, f) >= 0);
            if (fclose(f) != 0) {
                ok = 0;
            }
        }
        if (!ok) {
            rv_die("could not write the meta file");
            return 1;
        }
    }

    /* r9: the key, read in the parent, trimmed; never on argv, never in a
     * file the reviewer writes (it lands in the spawn's env vector). */
    if (!rv_read_key(cfg.model_key_file, key, sizeof key, a)) {
        return 1;
    }

    /* D2: the resolved reviewer program (r10's argv[0]). */
    if (!rv_jichi_bin(&cfg, jichi_bin, sizeof jichi_bin)) {
        rv_die("the reviewer program is absent");
        return 1;
    }

    /* r10: the run itself (headless, fenced, the prompt as one -p arg --
     * r6's substituted text).
     * M1250 (card 188): the workspace is $R (the review dir, parent of the j
     * and out dirs), NOT the clone ($R/j): the pin's M981 relativization
     * matches the two RELATIVE globs (the "j" and "out" star-star -- the
     * CHANGED-from-reference reason is at esc_j's declaration above) against
     * the workspace-relative tool path,
     * so the reviewer keeps EXACTLY the reference's two writable trees ($R/j,
     * $R/out) and every other path stays refused. Verified argv on the pinned
     * binary 12018842 with mockmodel: in-clone write_file WRITTEN (absolute
     * and clone-relative forms), out/ write_file WRITTEN, a sibling other/x.txt
     * refused. The prompt, the key env, the journal path, the config path, the
     * model, the --max-tool-calls fence and the out file paths are unchanged. */
    run_rc = rv_spawn_review(jichi_bin, config_dst, model, R,
                             esc_j, esc_out, journal_path, prompt,
                             answer_path, err_path, home_path, key);
    if (run_rc < 0) {
        rv_die("the reviewer run could not be started");
        return 1;
    }

    /* r7: the meta file's end line (appended, after the spawn+waitpid). */
    rv_stamp(stamp, sizeof stamp);
    if (jc_snprintf(meta_line, sizeof meta_line, "end %s rc=%d\n",
                    stamp, run_rc) < 0) {
        return run_rc;
    }
    {
        FILE *f;
        int ok;

        /* Check 37 (portability_lint): the binary mode is a literal at the
         * point of use (the rv_write_file parameter mode inlined, W2b). */
        f = fopen(meta_path, "ab");
        if (f == NULL) {
            ok = 0;
        } else {
            ok = (fputs(meta_line, f) >= 0);
            if (fclose(f) != 0) {
                ok = 0;
            }
        }
        (void)ok;
    }

    /* r11: REVIEW.md if non-empty, else answer.md (a reviewer that died
     * mid-run still delivers its partial answer). */
    if (jc_snprintf(review_file, sizeof review_file, "%s/out/REVIEW.md",
                    R) < 0 ||
        stat(review_file, &fst) != 0 || fst.st_size == 0) {
        jc_snprintf(review_file, sizeof review_file, "%s/out/answer.md", R);
    }

    /* r12: the summary line, on EVERY completed run (r13: it prints even
     * when the run's rc is non-zero). */
    {
        char summary[4096];
        rv_format_summary(run_rc, review_file, R, summary, sizeof summary, a);
        printf("%s\n", summary);
    }

    /* r13: the verb's rc IS the run's rc. */
    return run_rc;
}

int jc_harness_review_run(const char *config_path, const char *push_repo,
                          const char *base, const char *head,
                          const char *label, struct jc_arena *a)
{
    return rv_run_core(config_path, push_repo, NULL, base, head, label, a);
}

/* --- calibrate surface (M1232 H14 wave 2, c1..c5) --------------------------- */

/* M1247 (F2): the first whole-word WEAK/WRONG/HOLDS on a line containing the
 * id substring, or NULL when the line does not carry such a verdict. The
 * whole-word test is the r12 rv_count_word boundary idiom (an isalnum on both
 * neighbours, or the line's edge). */
static const char *rv_flaw_verdict(const char *line, const char *id)
{
    const char *w;

    if (line == NULL || id == NULL || strstr(line, id) == NULL) {
        return NULL;
    }
    w = strstr(line, "WEAK");
    if (w != NULL &&
        (w == line || !isalnum((unsigned char)w[-1])) &&
        (w[4] == '\0' || !isalnum((unsigned char)w[4]))) {
        return "WEAK";
    }
    w = strstr(line, "WRONG");
    if (w != NULL &&
        (w == line || !isalnum((unsigned char)w[-1])) &&
        (w[5] == '\0' || !isalnum((unsigned char)w[5]))) {
        return "WRONG";
    }
    w = strstr(line, "HOLDS");
    if (w != NULL &&
        (w == line || !isalnum((unsigned char)w[-1])) &&
        (w[5] == '\0' || !isalnum((unsigned char)w[5]))) {
        return "HOLDS";
    }
    return NULL;
}

/* Run the reviewer on a range and report the known-flaw count per c3.
 * The calibrate line: calibrate: model <m> caught <n> of 2 known flaws
 * (M1120 <C-08>: <V1>; M1123-f1 <Teredo /16>: <V2>)
 * rc 0 iff n = 2 (both known flaws caught), else rc 1. */
int jc_harness_review_calibrate_run(const char *config_path, const char *push_repo,
                                    const char *base, const char *head,
                                    const char *label,
                                    const char *review_jichi, const char *review_model,
                                    struct jc_arena *a)
{
    int caught = 0;
    char review_file[4352];
    const char *model;
    struct jc_harness_config cfg;
    char *raw = NULL;
    const char *v1 = NULL, *v2 = NULL;

    (void)review_jichi;

    /* Call rv_run_core which prints the r12 summary line to stdout. */
    (void)rv_run_core(config_path, push_repo, review_model, base, head, label, a);

    /* r11: REVIEW.md if non-empty, else answer.md. */
    if (config_path != NULL && config_path[0] != '\0') {
        if (jc_harness_config_load(config_path, &cfg, a) == JC_OK &&
            cfg.dir != NULL && cfg.dir[0] != '\0') {
            char R[4352];
            const char *sha8 = (label != NULL && label[0] != '\0') ? label : head;
            if (sha8 == NULL) sha8 = "unknown";
            if (jc_snprintf(R, sizeof R, "%s/review/%.8s", cfg.dir, sha8) >= 0) {
                if (jc_snprintf(review_file, sizeof review_file, "%s/out/REVIEW.md", R) < 0 ||
                    access(review_file, F_OK) != 0) {
                    jc_snprintf(review_file, sizeof review_file, "%s/out/answer.md", R);
                }
                /* Read the review file to scan for verdicts. */
                if (jc_read_file(review_file, &raw, NULL, a) == JC_OK) {
                    /* M1247: per-flaw verdict scan (F1/F2). ONE pass over the
                     * lines; for each known flaw the FIRST (top-of-file) line
                     * that contains the id substring AND a whole-word
                     * WEAK/WRONG/HOLDS (rv_flaw_verdict) is read, and the flaw
                     * contributes at most 1 to `caught`. A flaw already read is
                     * left alone: a later id-bearing line (the live review's
                     * HOLDS after a WRONG) must not overwrite the verdict nor
                     * recount the flaw. The id substrings stay `M1120` /
                     * `M1123` (c3 pins `M1123`); the r12 summary counts lines
                     * by design and is untouched. */
                    {
                        char *scan = raw;
                        char *line_start = scan;
                        const char *f1 = NULL, *f2 = NULL;
                        int has1 = 0, has2 = 0;

                        v1 = "absent";
                        v2 = "absent";
                        while (*scan != '\0') {
                            if (*scan == '\n') {
                                const char *v;

                                *scan = '\0';
                                if (!has1) {
                                    v = rv_flaw_verdict(line_start, "M1120");
                                    if (v != NULL) {
                                        f1 = v;
                                        has1 = 1;
                                        if (v[0] != 'H') {
                                            caught++;
                                        }
                                    }
                                }
                                if (!has2) {
                                    v = rv_flaw_verdict(line_start, "M1123");
                                    if (v != NULL) {
                                        f2 = v;
                                        has2 = 1;
                                        if (v[0] != 'H') {
                                            caught++;
                                        }
                                    }
                                }
                                *scan = '\n';
                                line_start = scan + 1;
                            }
                            scan++;
                        }
                        /* Last line without trailing newline */
                        {
                            const char *v;

                            if (!has1 && line_start[0] != '\0') {
                                v = rv_flaw_verdict(line_start, "M1120");
                                if (v != NULL) {
                                    f1 = v;
                                    if (v[0] != 'H') {
                                        caught++;
                                    }
                                }
                            }
                            if (!has2 && line_start[0] != '\0') {
                                v = rv_flaw_verdict(line_start, "M1123");
                                if (v != NULL) {
                                    f2 = v;
                                    if (v[0] != 'H') {
                                        caught++;
                                    }
                                }
                            }
                            if (f1 != NULL) {
                                v1 = f1;
                            }
                            if (f2 != NULL) {
                                v2 = f2;
                            }
                        }
                    }

                    /* Determine model name from r12 summary line. */
                    model = review_model;
                    if (model == NULL || model[0] == '\0') {
                        if (cfg.host_review_model != NULL && cfg.host_review_model[0] != '\0') {
                            model = cfg.host_review_model;
                        } else {
                            model = "qwen27b";
                        }
                    }
                    /* Print the calibrate line per c3. */
                    printf("calibrate: model %s caught %d of 2 known flaws "
                           "(M1120 <C-08>: %s; M1123-f1 <Teredo /16>: %s)\n",
                           model, caught, v1, v2);
                }
            }
        }
    }

    /* rc 0 iff n = 2. */
    return (caught == 2) ? 0 : 1;
}

/* --- note surface (M1232 H14 wave 2, n1..n4) ------------------------------- */

/* Run the reviewer on a range and deliver a gate note per n1..n2. */
int jc_harness_review_note_run(const char *config_path, const char *push_repo,
                               const char *base, const char *head,
                               const char *batch, const char *inbox,
                               const char *review_jichi, const char *review_model,
                               struct jc_arena *a)
{
    char review_file[4352];
    const char *model;
    struct jc_harness_config cfg;
    char *raw = NULL;
    const char *s;
    char title[8192];
    char note_text[16384];
    char rows[8192];
    char line_buf[1024];
    int row_count = 0;
    size_t rows_len = 0;
    FILE *f = NULL;
    int run_rc;

    (void)review_jichi;
    (void)review_model;

    /* Call rv_run_core which prints the r12 summary line to stdout.
     * D2 FIX: pass NULL as label so rv_run_core uses HEAD's sha8 (h8) for R.
     * The batch word goes only in the note title, not in the review dir path. */
    run_rc = rv_run_core(config_path, push_repo, review_model, base, head, NULL, a);

    /* r11: REVIEW.md if non-empty, else answer.md.
     * The review directory is <dir>/review/<sha8> where sha8 is HEAD's 8-char hex. */
    if (config_path != NULL && config_path[0] != '\0') {
        if (jc_harness_config_load(config_path, &cfg, a) == JC_OK &&
            cfg.dir != NULL && cfg.dir[0] != '\0') {
            char R[4352];
            const char *sha8;
            /* sha8 is HEAD's sha8 for both the review directory (label) and note filename */
            sha8 = (head != NULL && head[0] != '\0') ? head : "unknown";
            if (jc_snprintf(R, sizeof R, "%s/review/%.8s", cfg.dir, sha8) >= 0) {
                if (jc_snprintf(review_file, sizeof review_file, "%s/out/REVIEW.md", R) < 0 ||
                    access(review_file, F_OK) != 0) {
                    jc_snprintf(review_file, sizeof review_file, "%s/out/answer.md", R);
                }
                /* Read the review file to build the rows. */
                if (jc_read_file(review_file, &raw, NULL, a) == JC_OK) {
                    s = sha8;
                    /* Ensure s is at most 8 chars for printf %.8s usage */
                    if (strlen(s) > 8) s = sha8;

                    /* Determine model name. */
                    model = review_model;
                    if (model == NULL || model[0] == '\0') {
                        if (cfg.host_review_model != NULL && cfg.host_review_model[0] != '\0') {
                            model = cfg.host_review_model;
                        } else {
                            model = "qwen27b";
                        }
                    }

                    /* Build the title per n1.
                     * The title embeds the r12 summary with "review: " stripped.
                     * We recompute the summary here (same logic as r12). */
                    {
                        char summary[4096];
                        char *summary_no_prefix;
                        int nh, nw, nx;
                        char base_name[RV_CAP_SMALL];
                        unsigned long bytes;
                        struct stat fst;

                        nh = rv_count_word(review_file, "HOLDS", a);
                        nw = rv_count_word(review_file, "WEAK", a);
                        nx = rv_count_word(review_file, "WRONG", a);
                        rv_basename(review_file, base_name, sizeof base_name);
                        if (stat(review_file, &fst) != 0) {
                            bytes = 0;
                        } else {
                            bytes = (unsigned long)fst.st_size;
                        }
                        /* D3 FIX: use run_rc from rv_run_core, not hardcoded 0 */
                        jc_snprintf(summary, sizeof summary,
                                    "review: rc=%d, %s %lu B, lines naming a verdict: %d HOLDS, %d WEAK, %d WRONG (%s)",
                                    run_rc, base_name, bytes, nh, nw, nx, R);
                        /* Strip the leading "review: " for the title */
                        summary_no_prefix = summary + 8; /* skip "review: " */
                        if (jc_snprintf(title, sizeof title,
                                        "INDEPENDENT REVIEW (advisory: a second opinion by %s in a fresh context, calibrated on one batch) of BATCH %s at %.8s: %s",
                                        model, batch ? batch : "?", s, summary_no_prefix) < 0) {
                            rv_die("the title is too long");
                            return 1;
                        }
                    }

                    /* n2: rows. First 12 lines containing both a verdict word AND an M-id. */
                    f = fopen(review_file, "rb");
                    if (f != NULL) {
                        while (fgets(line_buf, sizeof line_buf, f) != NULL && row_count < 12) {
                            size_t len;
                            const char *v;
                            len = strlen(line_buf);
                            /* Trim trailing newline */
                            while (len > 0 && (line_buf[len-1] == '\n' || line_buf[len-1] == '\r')) {
                                line_buf[--len] = '\0';
                            }
                            /* Check for verdict word */
                            v = NULL;
                            if (strstr(line_buf, "HOLDS") != NULL) {
                                v = "HOLDS";
                            } else if (strstr(line_buf, "WEAK") != NULL) {
                                v = "WEAK";
                            } else if (strstr(line_buf, "WRONG") != NULL) {
                                v = "WRONG";
                            }
                            if (v != NULL) {
                                /* Check for M-id */
                                if (strstr(line_buf, "M") != NULL && (strstr(line_buf, "M0") != NULL || strstr(line_buf, "M1") != NULL ||
                                    strstr(line_buf, "M2") != NULL || strstr(line_buf, "M3") != NULL ||
                                    strstr(line_buf, "M4") != NULL || strstr(line_buf, "M5") != NULL ||
                                    strstr(line_buf, "M6") != NULL || strstr(line_buf, "M7") != NULL ||
                                    strstr(line_buf, "M8") != NULL || strstr(line_buf, "M9") != NULL)) {
                                    /* Cut at 160 chars */
                                    size_t cut = len > 160 ? 160 : len;
                                    if (rows_len + cut + 2 < sizeof rows) {
                                        if (rows_len > 0) {
                                            /* two bytes, bounded by the check above */
                                            rows[rows_len] = ';';
                                            rows[rows_len + 1] = ' ';
                                            rows_len += 2;
                                        }
                                        memcpy(rows + rows_len, line_buf, cut);
                                        rows_len += cut;
                                        row_count++;
                                    }
                                }
                            }
                        }
                        fclose(f);
                    }

                    /* Build the note text per n1 (ONE line). */
                    {
                        const char *rows_str = (row_count > 0) ? rows : "none found";
                        /* D4 FIX: note_text is ONE line: title + " Rows: " + rows_str + " The full review..." */
                        /* M1232-i FIX: add two missing periods (reference review-note.sh:14) */
                        if (jc_snprintf(note_text, sizeof note_text,
                                        "%s. Rows: %s. The full review is attached to this note (your next run's notes); a WEAK or WRONG row is yours to check by effect and to answer in LOG-3.",
                                        title, rows_str) < 0) {
                            rv_die("the note text is too long");
                            return 1;
                        }

                        /* Call the notify port. */
                        {
                            (void)jc_harness_notify(config_path, inbox, s, note_text,
                                                    review_file, a);
                        }

                        /* n3: copy the review file to gate/<sha8>/review.md (best effort).
                         * The reference: cp "$f" "$H/gate/$s/review.md" 2>/dev/null
                         * Only copy if the gate dir exists (access F_OK); any failure is silent. */
                        {
                            char gate_path[4352];
                            char gate_dir[4352];
                            int gate_dir_ok;

                            /* Build gate dir path: <dir>/gate/<sha8> */
                            if (jc_snprintf(gate_dir, sizeof gate_dir, "%s/gate/%.8s", cfg.dir, s) >= 0) {
                                gate_dir_ok = (access(gate_dir, F_OK) == 0);
                            } else {
                                gate_dir_ok = 0;
                            }

                            if (gate_dir_ok) {
                                /* Build destination path: <dir>/gate/<sha8>/review.md */
                                if (jc_snprintf(gate_path, sizeof gate_path, "%s/review.md", gate_dir) >= 0) {
                                    FILE *src, *dst;
                                    char buf[8192];
                                    size_t n;

                                    src = fopen(review_file, "rb");
                                    if (src != NULL) {
                                        dst = fopen(gate_path, "wb");
                                        if (dst != NULL) {
                                            while ((n = fread(buf, 1, sizeof buf, src)) > 0) {
                                                if (fwrite(buf, 1, n, dst) != n) {
                                                    break;
                                                }
                                            }
                                            fclose(dst);
                                        }
                                        fclose(src);
                                    }
                                }
                            }
                        }

                        /* n4: the rc propagates (the reference's exit $rc). */
                        return run_rc;
                    }
                }
            }
        }
    }

    return 0;
}
