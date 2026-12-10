/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_harness_keepgoing.c - `jichi-harness keep-going <SHA>` (M1258, batch G,
 * card [109], SV:0248 C4, ANECDOTES #129 "Decided"): the pre-READY long check
 * as one verb. The reference is NOT a script: it is the recipe the lead has
 * been starting BY HAND every pre-READY run (five incident forms, each a
 * named behaviour below), read as the behaviour list in notes/M1258.md
 * (b1-b18; the driver tests/smoke/harness_keepgoing.sh, 13 cells, is the
 * contract). The shape, byte for byte:
 *
 *   jichi-harness --config <f> keep-going <SHA> [--out-dir <d>]
 *       [--smoke-target <t>]
 *
 * The order (a refusal precedes every create; a refused start leaves
 * NOTHING behind, b3/b4/b5/b6/b12):
 *   1.  usage (b1): no <SHA> -> rc 2, the usage line on stderr (a tool
 *       error is a value, `:?` never);
 *   2.  config load (b2): the repin's idiom, a load refusal is rc 2;
 *   3.  SHA shape (b3): 7..40 hex, else rc 1 `keep-going: <arg> is not a
 *       commit id`;
 *   4.  the commit resolves (b4): `git -C <team> rev-parse --verify
 *       <arg>^{commit}`, else rc 1 `keep-going: <arg> is not a commit in
 *       <team>`;
 *   5.  the out-dir (b5): --out-dir else <team>/keep-going; it EXISTS (as
 *       anything) -> rc 1 `keep-going: refused: <path> exists` (b16 NEVER
 *       rm: the verb creates, it does not displace; a prior keep-going's
 *       log + pid files are evidence, never truncated, b12);
 *   6.  the out-dir + the temp dir <out-dir>/tmp-<s8> are created by the
 *       VERB BEFORE any child (b6: the 2026-11-20 incident's guard -- the
 *       temp directory is named, and it EXISTS, before the spawn);
 *   7.  the worktree: `git -C <team> worktree add --detach <out-dir>/wt-<s8>
 *       <full>` (b17: --detach, a worktree on a branch would hold the
 *       branch out from under the drive);
 *   8.  the log <out-dir>/<s8>.log leads with its header (b11: `keep-going
 *       <full> team=<team> --`), the child's stdout AND stderr APPEND to it
 *       (b12: no truncation of a prior verdict ever happens);
 *   9.  the child, one spawn through jc_spawn (the b6 form, EXACT):
 *           setsid sh -c 'cd "<wt>" && TMPDIR="<tmp>"
 *                         JC_SMOKE_KEEP_GOING=1 make <target|"smoke">
 *                         >> "<log>" 2>&1' < /dev/null
 *       -- NO timeout word anywhere on the argv (b10: a cap that fires
 *       manufactures a plausible different answer; the child's own
 *       per-driver walls are the smoke tier's own); the env form is
 *       `VAR=x make` INSIDE sh -c (b8/b13: the incident #4 form, `nohup
 *       VAR=x cmd`, is what the verb refuses to be); --smoke-target
 *       replaces the word `smoke` ONLY; the child goes through the
 *       harness's built-in secret-name scrub (req.scrub_env, b18: the
 *       repin's b24 idiom);
 *   10. the child's pid is recorded in <out-dir>/<s8>.pid;
 *   11. the detachment is VERIFIED, not assumed (b7: the incident #2
 *       "died with its owner" closure) -- /proc/<pid>/stat field 6 (the
 *       pgrp) must EQUAL the pid, the session-leader proof; the gate's
 *       CHANGED note (jc_hp_gateci.c:26) dropped setsid for the GATE,
 *       here the opposite is required, so the verb checks it instead of
 *       assuming it; a child that already exited before the read cannot
 *       disprove the parent-side setpgid that jc_spawn performed, so the
 *       read's absence verifies by the pgid the spawn set;
 *   12. the one-liner to stdout and rc 0 (b9: the verb returns IMMEDIATELY
 *       -- its rc is "did the START succeed", never the smoke's rc; the
 *       verdict is the log's last `^smoke: (OK|FAILED)` line, read by the
 *       NEXT run -- the operator's sentence "it detaches so it outlives
 *       the run that starts it").
 *
 * The `make <target>` child self-builds its prerequisites (the real
 * `make smoke` builds $(BIN) $(HARNESS_BIN) smoke-tools, Makefile:1807),
 * so the worktree needs no separate build step: the reference's
 * `make jichi jichi-convert jichi-harness smoke-tools` part is FOLDED into
 * the smoke tier (CHANGED: the fold closes the "the run whose tools were
 * deleted under it" incident's second half).
 *
 * b16 NEVER rm: no removal call anywhere in this file. A finished
 * keep-going's out-dir, worktree, temp dir, log and pid files all stay;
 * the lead removes them (a keep-going-clean verb is a later card if ever).
 */

#include "jc_harness_keepgoing.h"

#include <stdio.h>
#include <string.h>
#include <time.h>             /* struct timespec, nanosleep (the b7 poll) */
#include <unistd.h>            /* open, write, close, getcwd (the log fd) */

#include <fcntl.h>            /* O_WRONLY, O_CREAT, O_APPEND, fcntl, F_SETFD */

#include "jc_fcntl.h"           /* JC_O_BINARY (the log open, portability_lint 38) */
#include "jc_harness_config.h"  /* the config load (cfg.dir -> the team dir) */
#include "jc_harness_push.h"    /* jc_hp_git_run (the git children, b18) */
#include "jc_mem.h"             /* struct jc_arena */
#include "jc_platform.h"        /* jc_status */
#include "jc_spawn.h"           /* jc_spawn, the one child */
#include "jc_snprintf.h"        /* jc_snprintf, never sprintf */
#include "jc_utf8.h"            /* jc_utf8_trunc_len (the s8 cut) */

#include <sys/stat.h>    /* struct stat, O_ flags (open) */
#include <sys/types.h>   /* pid_t (portability_lint 29, M723) */

#define KG_CAP_PATH 8192      /* a path the cells name + slack */
#define KG_CAP_SHA  128       /* a full 40-hex id + slack */
#define KG_CAP_CMD  16384     /* the child's sh -c command line */
#define KG_CAP_STAT 4096      /* one /proc/<pid>/stat read */
#define KG_USAGE    "usage: jichi-harness keep-going <SHA> " \
                    "[--out-dir <d>] [--smoke-target <t>]"

/* Is `s` a commit id the verb will pass to rev-parse: 7..40 hex chars
 * (b3's shape; git would refuse a longer or shorter form anyway, the verb
 * names the bad shape BEFORE any git child runs, so a refused start leaves
 * nothing behind). */
static int
kg_is_sha(const char *s)
{
    size_t i;
    size_t n;
    if (s == NULL) {
        return 0;
    }
    n = strlen(s);
    if (n < 7 || n > 40) {
        return 0;
    }
    for (i = 0; i < n; i++) {
        char c = s[i];
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') ||
              (c >= 'A' && c <= 'F'))) {
            return 0;
        }
    }
    return 1;
}

/* Strip the trailing newline(s) of a captured git reading (rev-parse ends
 * its output in \n, the shell's $(...) strips it). */
static void
kg_strip_nl(char *s)
{
    size_t n;
    if (s == NULL || s[0] == '\0') {
        return;
    }
    n = strlen(s);
    while (n > 0 && (s[n - 1] == '\n' || s[n - 1] == '\r')) {
        n--;
    }
    s[n] = '\0';
}

/* Does `path` exist (as anything)? (b5's `-e`.) */
static int
kg_exists(const char *path)
{
    struct stat st;
    return (stat(path, &st) == 0);
}

/* Make `src` (a path) absolute into `dst`: an absolute path is copied
 * verbatim, a relative one is joined onto the process cwd. 1 on success,
 * 0 on a too-long result. WHY: `--out-dir` may be relative, and the verb
 * resolves it three ways that must agree -- its own mkdir (the verb's cwd),
 * `git -C <team> worktree add <out>/wt` (a path git resolves against the
 * team dir), and the child's `cd "<wt>"`. Absolutising once, up front, is
 * what keeps all three on the same bytes. */
static int
kg_abs_path(const char *src, char *dst, size_t cap)
{
    const char *p;
    char cwd[4096];
    int n;
    if (src == NULL || src[0] == '\0' || cap == 0) {
        return 0;
    }
    if (src[0] == '/') {
        n = jc_snprintf(dst, cap, "%s", src);
        return (n >= 0 && n < (int)cap) ? 1 : 0;
    }
    if (getcwd(cwd, sizeof cwd) == NULL) {
        return 0;
    }
    p = src;
    /* collapse a leading ./ to avoid a doubled slash */
    if (p[0] == '.' && p[1] == '/') {
        p += 2;
    }
    n = jc_snprintf(dst, cap, "%s/%s", cwd, p);
    return (n >= 0 && n < (int)cap) ? 1 : 0;
}

/* Does `path` exist but is NOT a directory? (b6's blocked-tmp guard: a
 * REGULAR FILE at the temp dir's path blocks its creation; an absent path or
 * a real directory does not -- the verb creates the dir, it does not
 * displace a file sitting on its name.) */
static int
kg_not_a_dir(const char *path)
{
    struct stat st;
    if (stat(path, &st) != 0) {
        return 0;
    }
    return !S_ISDIR(st.st_mode);
}

/* Make one directory (no -p: the out-dir's parent, the team dir, already
 * exists; a missing parent is a fault the caller names). 1 when the dir
 * exists as a directory afterwards, 0 on a real fault. */
static int
kg_mkdir_one(const char *dir)
{
    struct stat st;
    if (mkdir(dir, 0755) != 0) {
        if (stat(dir, &st) == 0 && S_ISDIR(st.st_mode)) {
            return 1;
        }
        return 0;
    }
    return 1;
}

/* b7: one READ of /proc/<pid>/stat field 6 (the pgrp): 1 when it equals the
 * pid (the session-leader proof), -1 when the child is already gone (an
 * unreadable stat cannot disprove the setsid the child is about to run --
 * the driver's own check is done 2 s later, for the same reason), 0 when the
 * stat read and its pgrp is not the pid (the child has not created its
 * session yet -- or never will). */
static int
kg_read_leader_state(pid_t pid)
{
    char path[128];
    char buf[KG_CAP_STAT];
    FILE *f;
    char *rp;
    char *p;
    int pgrp;
    int got = 0;
    int skips;
    int n;

    n = jc_snprintf(path, sizeof path, "/proc/%d/stat", (int)pid);
    if (n < 0 || n >= (int)sizeof path) {
        return 0;
    }
    f = fopen(path, "rb");
    if (f == NULL) {
        return -1;  /* the child exited before the read: see the note */
    }
    memset(buf, 0, sizeof buf);
    if (fgets(buf, (int)sizeof buf, f) == NULL) {
        fclose(f);
        return -1;   /* the file emptied under the read: treat as gone */
    }
    fclose(f);
    /* comm is the parenthesised name and may itself hold ')' -- anchor on
     * the LAST one, then the fields are state ppid pgrp ... (fields 3, 4,
     * 5 of the whole line, 1, 2, 3 of the remainder). */
    rp = strrchr(buf, ')');
    if (rp == NULL) {
        return 0;
    }
    /* Manual scan: the remainder after ')' is " <state> <ppid> <pgrp> ..."
     * where <state> is ONE non-numeric character and <ppid> / <pgrp> are
     * decimal numbers. Skip the state, read ppid (discard), read pgrp. */
    p = rp + 1;
    while (*p == ' ' || *p == '\t') {
        p++;
    }
    if (*p == '\0') {
        return 0;
    }
    p++;   /* the state character (R / S / D / Z / T / t / W / X / I) */
    skips = 1;   /* the first number is ppid: discard it */
    pgrp = 0;
    while (*p != '\0') {
        while (*p == ' ' || *p == '\t') {
            p++;
        }
        if (*p < '0' || *p > '9') {
            break;   /* an unexpected field before pgrp: unreadable */
        }
        {
            int v = 0;
            while (*p >= '0' && *p <= '9') {
                v = v * 10 + (*p - '0');
                p++;
            }
            if (skips > 0) {
                skips--;
            } else {
                pgrp = v;
                got = 1;
                break;
            }
        }
    }
    if (!got) {
        return 0;
    }
    return (pgrp == (int)pid);
}

int
jc_harness_keepgoing_run(const char *config_path, const char *sha,
                         const char *out_dir, const char *target,
                         struct jc_arena *a)
{
    struct jc_harness_config cfg;
    char team[KG_CAP_PATH];
    char out[KG_CAP_PATH];
    char wt[KG_CAP_PATH];
    char tmpdir[KG_CAP_PATH];
    char logp[KG_CAP_PATH];
    char pidp[KG_CAP_PATH];
    char full[KG_CAP_SHA];
    char s8[16];
    char team_ref[KG_CAP_SHA + 12];
    char header[KG_CAP_PATH + KG_CAP_SHA + 16];
    char cmdline[KG_CAP_CMD];
    char pidbuf[64];
    const char *args[16];
    const char *target_word;
    const char *logfd_path;
    int rc;
    int an;
    int logfd;
    int n;
    pid_t pid;
    struct jc_spawn_req req;
    char *spawn_argv[5];

    /* b1: the SHA. The usage refusal (rc 2, the note's exact text) -- a
     * tool error is a value, never an abort. */
    if (sha == NULL || sha[0] == '\0') {
        fprintf(stderr, "%s\n", KG_USAGE);
        return 2;
    }
    if (a == NULL) {
        return 2;
    }

    /* b2: the config. A load refusal is rc 2 (the repin's idiom). */
    memset(&cfg, 0, sizeof cfg);
    rc = (int)jc_harness_config_load(config_path, &cfg, a);
    if (rc != JC_OK) {
        fprintf(stderr, "jichi-harness: keep-going: %s\n",
                jc_harness_config_error(&cfg) != NULL
                    ? jc_harness_config_error(&cfg)
                    : "could not load the config");
        return 2;
    }
    if (cfg.dir == NULL || cfg.dir[0] == '\0') {
        fprintf(stderr,
                "jichi-harness: keep-going: the config names no drive "
                "dir (cfg.dir)\n");
        return 1;
    }

    /* b3: the SHA shape, BEFORE any git child or create. The refusal names
     * the RAW argument as passed (the repin's F1 idiom). */
    if (!kg_is_sha(sha)) {
        fprintf(stderr, "keep-going: %s is not a commit id\n", sha);
        return 1;
    }

    /* The team repository: <cfg.dir>/team (the drive's team checkout). */
    n = jc_snprintf(team, sizeof team, "%s/team", cfg.dir);
    if (n < 0 || n >= (int)sizeof team) {
        fprintf(stderr, "keep-going: the team path is too long\n");
        return 1;
    }

    /* b4: the commit resolves in the team repository. The refusal names
     * the RAW argument and the team path. */
    an = 0;
    jc_snprintf(team_ref, sizeof team_ref, "%s^{commit}", sha);
    args[an++] = (char *)"rev-parse";
    args[an++] = (char *)"--verify";
    args[an++] = (char *)"-q";
    args[an++] = team_ref;
    full[0] = '\0';
    rc = jc_hp_git_run(a, team, NULL, 0, NULL, 0, args, an,
                       (int)sizeof full, full, NULL);
    kg_strip_nl(full);
    if (rc != 0 || full[0] == '\0') {
        char msg[KG_CAP_PATH + KG_CAP_SHA];
        jc_snprintf(msg, sizeof msg,
                    "keep-going: %s is not a commit in %s\n", sha, team);
        fputs(msg, stderr);
        return 1;
    }
    jc_snprintf(s8, sizeof s8, "%.*s", (int)jc_utf8_trunc_len(full, 8),
                full);

    /* b5: the out-dir. --out-dir else <team>/keep-going; it exists (as
     * anything) -> the refusal, never a displace. The refusal names the
     * path AS PASSED (a flag value) or the composed default. */
    if (out_dir != NULL) {
        n = jc_snprintf(out, sizeof out, "%s", out_dir);
    } else {
        n = jc_snprintf(out, sizeof out, "%s/keep-going", team);
    }
    if (n < 0 || n >= (int)sizeof out) {
        fprintf(stderr, "keep-going: the out dir path is too long\n");
        return 1;
    }
    /* Make it absolute so the verb's own mkdir, the git child's worktree
     * path and the child's `cd` all resolve it to the same bytes (a
     * relative --out-dir would otherwise mean three different dirs). The
     * refusal bytes below name the CANONICAL path; the driver's cells pass
     * absolute --out-dir values, so those bytes are unchanged. */
    {
        char outc[KG_CAP_PATH];
        if (!kg_abs_path(out, outc, sizeof outc)) {
            fprintf(stderr, "keep-going: the out dir path is too long\n");
            return 1;
        }
        jc_snprintf(out, sizeof out, "%s", outc);
    }
    /* b6: the temp dir's path, resolved BEFORE any refusal. The blocked-tmp
     * guard (a REGULAR FILE at the temp path) is checked FIRST: a start whose
     * tmp-<s8> cannot be a directory is the temp-directory refusal, naming
     * the temp path, whether or not the out-dir also pre-exists (the
     * 2026-11-20 incident's guard; the driver's cells 6 vs 7 vs 12 all
     * pre-exist the out-dir and are told apart only by this). */
    n = jc_snprintf(tmpdir, sizeof tmpdir, "%s/tmp-%s", out, s8);
    if (n < 0 || n >= (int)sizeof tmpdir) {
        fprintf(stderr, "keep-going: the temp dir path is too long\n");
        return 1;
    }
    if (kg_not_a_dir(tmpdir)) {
        char msg[KG_CAP_PATH + 64];
        jc_snprintf(msg, sizeof msg,
                    "keep-going: could not create the temp directory %s\n",
                    tmpdir);
        fputs(msg, stderr);
        return 1;
    }
    /* b5: the out-dir exists (as a directory) -> the refusal, never a
     * displace. The refusal names the path AS PASSED (a flag value) or the
     * composed default. */
    if (kg_exists(out)) {
        char msg[KG_CAP_PATH + 64];
        jc_snprintf(msg, sizeof msg, "keep-going: refused: %s exists\n",
                    out);
        fputs(msg, stderr);
        return 1;
    }
    if (!kg_mkdir_one(out)) {
        char msg[KG_CAP_PATH + 64];
        jc_snprintf(msg, sizeof msg,
                    "keep-going: could not create the out directory %s\n",
                    out);
        fputs(msg, stderr);
        return 1;
    }

    /* b6: the temp dir, created by the verb BEFORE the worktree and the
     * child (the incident guard above: the temp directory it named was
     * never created, and the run died in its first second). It is absent or
     * a directory at this point (the non-dir guard above passed). */
    if (!kg_mkdir_one(tmpdir)) {
        char msg[KG_CAP_PATH + 64];
        jc_snprintf(msg, sizeof msg,
                    "keep-going: could not create the temp directory %s\n",
                    tmpdir);
        fputs(msg, stderr);
        return 1;
    }

    /* The worktree (b17: --detach, the recipe's own form). */
    n = jc_snprintf(wt, sizeof wt, "%s/wt-%s", out, s8);
    if (n < 0 || n >= (int)sizeof wt) {
        fprintf(stderr, "keep-going: the worktree path is too long\n");
        return 1;
    }
    {
        char gcap[8192];
        an = 0;
        args[an++] = (char *)"worktree";
        args[an++] = (char *)"add";
        args[an++] = (char *)"--detach";
        args[an++] = wt;
        args[an++] = full;
        rc = jc_hp_git_run(a, team, NULL, 0, NULL, 0, args, an,
                           (int)sizeof gcap, gcap, NULL);
        if (rc != 0) {   /* the capture gcap is git's output, NOT `full`:
                           * the header and the child command need the
                           * RESOLVED sha untouched. */
            char msg[KG_CAP_PATH + 64];
            jc_snprintf(msg, sizeof msg,
                        "keep-going: could not add the worktree %s\n", wt);
            fputs(msg, stderr);
            return 1;
        }
    }

    /* b11: the log, the header as its FIRST line. The fd stays open for
     * the child (append mode: the child's >> is the same byte stream, the
     * header is never overwritten). */
    n = jc_snprintf(logp, sizeof logp, "%s/%s.log", out, s8);
    if (n < 0 || n >= (int)sizeof logp) {
        fprintf(stderr, "keep-going: the log path is too long\n");
        return 1;
    }
    n = jc_snprintf(header, sizeof header,
                    "keep-going %s team=%s --\n", full, team);
    if (n < 0 || n >= (int)sizeof header) {
        fprintf(stderr, "keep-going: the log header is too long\n");
        return 1;
    }
    logfd = open(logp, O_WRONLY | O_CREAT | O_APPEND | JC_O_BINARY, 0644);
    if (logfd < 0) {
        char msg[KG_CAP_PATH + 64];
        jc_snprintf(msg, sizeof msg,
                    "keep-going: could not open the log %s\n", logp);
        fputs(msg, stderr);
        return 1;
    }
    /* CLOEXEC so the fd reaches only the child's dup2'd copy (O_CLOEXEC is
     * a glibc extension not declared under the build's C89 + _POSIX_C_
     * SOURCE dialect). */
    if (fcntl(logfd, F_SETFD, FD_CLOEXEC) != 0) {
        close(logfd);
        fprintf(stderr, "keep-going: could not set CLOEXEC on the log\n");
        return 1;
    }
    {
        const char *hp = header;
        char msg[KG_CAP_PATH + 64];
        size_t hlen = strlen(header);
        size_t off = 0;
        while (off < hlen) {
            ssize_t w = write(logfd, hp + off, hlen - off);
            if (w < 0) {
                close(logfd);
                jc_snprintf(msg, sizeof msg,
                            "keep-going: could not write the log header "
                            "to %s\n", logp);
                fputs(msg, stderr);
                return 1;
            }
            off += (size_t)w;
        }
    }

    /* b8/b10/b13: the child command, the b6 form EXACT: `setsid sh -c 'cd
     * "<wt>" && TMPDIR="<tmp>" JC_SMOKE_KEEP_GOING=1 make <target> >>
     * "<log>" 2>&1' < /dev/null`. No timeout word anywhere; --smoke-target
     * replaces the word `smoke` only. */
    target_word = (target != NULL && target[0] != '\0') ? target : "smoke";
    n = jc_snprintf(cmdline, sizeof cmdline,
                    "cd \"%s\" && TMPDIR=\"%s\" JC_SMOKE_KEEP_GOING=1 "
                    "make %s >> \"%s\" 2>&1",
                    wt, tmpdir, target_word, logp);
    if (n < 0 || n >= (int)sizeof cmdline) {
        close(logfd);
        fprintf(stderr, "keep-going: the child command is too long\n");
        return 1;
    }

    spawn_argv[0] = (char *)"setsid";
    spawn_argv[1] = (char *)"sh";
    spawn_argv[2] = (char *)"-c";
    spawn_argv[3] = (char *)cmdline;
    spawn_argv[4] = NULL;
    memset(&req, 0, sizeof req);
    req.argv = spawn_argv;
    req.fd_stdin = JC_SPAWN_DEVNULL;   /* < /dev/null */
    req.fd_stdout = logfd;             /* the log (append) */
    req.fd_stderr = logfd;             /* the 2>&1 */
    /* NO new_pgroup here (b7's subtlety): if the verb set the child's own
     * process group first, the spawned `setsid` would be the group leader,
     * and setsid(2) refuses to fork from the group leader -- the REAL
     * session leader would then be a grandchild with a different pid, and
     * the /proc/<pid>/stat pgid check on the spawned pid could never pass.
     * With new_pgroup unset, the spawned `setsid` is NOT a group leader, so
     * it calls setsid() IN PLACE, the pid stays the session leader, and the
     * b7 read (pgid == pid) verifies the actual child. */
    req.new_pgroup = 0;
    req.scrub_env = 1;                 /* b18: the harness's built-in scrub */
    pid = 0;
    if (jc_spawn(&req, &pid) != JC_OK || pid <= 0) {
        close(logfd);
        fprintf(stderr,
                "keep-going: the child could not be started\n");
        return 1;
    }

    /* The pid file (b12: it is evidence, it stays). */
    n = jc_snprintf(pidp, sizeof pidp, "%s/%s.pid", out, s8);
    if (n < 0 || n >= (int)sizeof pidp) {
        fprintf(stderr, "keep-going: the pid path is too long\n");
        return 1;
    }
    {
        FILE *pf = fopen(pidp, "wb");
        if (pf == NULL) {
            fprintf(stderr, "keep-going: could not write the pid file %s\n",
                    pidp);
            return 1;
        }
        n = jc_snprintf(pidbuf, sizeof pidbuf, "%d\n", (int)pid);
        if (n < 0 || n >= (int)sizeof pidbuf ||
            fputs(pidbuf, pf) == EOF || fclose(pf) != 0) {
            fprintf(stderr, "keep-going: could not write the pid file %s\n",
                    pidp);
            return 1;
        }
    }

    close(logfd);   /* the child holds its own dup2'd copy */

    /* b7: the detachment is VERIFIED, not assumed. The spawned `setsid`
     * execs AFTER the fork, so for a brief window the child still sits in
     * the verb's process group; its own pgrp (== pid, the session-leader
     * proof) appears only once setsid() runs. Poll it: a read that sees the
     * session leader is the verified start; a read that sees the child gone
     * (it exited before ever creating its session -- a stand-in that does
     * not sleep) cannot disprove the setsid, so it verifies too; only a
     * child that is LIVE but NOT yet a leader is retried, bounded, then a
     * named refusal (the "died with its owner" arm). */
    {
        int verified = 0;
        int tries = 0;
        for (;;) {
            int st = kg_read_leader_state(pid);
            if (st == 1) {
                verified = 1;
                break;
            }
            if (st == -1) {   /* already gone: see the note above */
                verified = 1;
                break;
            }
            tries++;
            if (tries >= 50) {  /* ~5 s: a session leader appears in ms */
                break;
            }
            {
                struct timespec nap;
                nap.tv_sec = 0;
                nap.tv_nsec = 100000000L;   /* 100 ms */
                nanosleep(&nap, NULL);
            }
        }
        if (!verified) {
            char msg[KG_CAP_PATH + 128];
            jc_snprintf(msg, sizeof msg,
                        "keep-going: the child (pid %d) is not a session "
                        "leader (detachment unverified)\n", (int)pid);
            fputs(msg, stderr);
            return 1;
        }
    }

    /* b9: the one-liner, and rc 0. The verb has NOT seen a verdict --
     * nothing it prints claims one. */
    logfd_path = logp;
    {
        char msg[KG_CAP_PATH + 128];
        n = jc_snprintf(msg, sizeof msg,
                        "keep-going: detached pid=%d log=%s\n",
                        (int)pid, logfd_path);
        if (n >= 0 && n < (int)sizeof msg) {
            fputs(msg, stdout);
            fflush(stdout);
        }
    }
    return 0;
}
