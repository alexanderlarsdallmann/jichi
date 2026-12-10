/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_harness_mirror.c - `jichi-harness mirror fetch` and `mirror head`
 * (M1055, H3b): the C89 port of the drive's mirror.sh mirror_fetch +
 * mirror_head. The push is M1056 / H3c and is NOT built here.
 *
 * Design note (the contract, measured on git 2.53.0): docs/internal/drive/
 * 2026-10-23-harness/notes/M1055.md. Reference: docs/internal/drive/
 * 2026-10-23-harness/harness/mirror.sh, mirror_fetch + mirror_head only.
 *
 * THE MIRROR IS THE FETCH CLIENT. The team's clone is the source. In Mode A
 * there is no container, so the source is read by a local git child; the
 * surface to neutralise is that child (behaviours 3, 4, 5 of the note) and
 * the mirror itself (the five integrity checks, the note's "mirror-integrity
 * precheck"). The checks run git-free where the note says so: the bare
 * check reads the HEAD file, the config check memcmps the bytes against the
 * stored copy, the alternates check stats the file, the hooks check lists
 * the directory, the ownership check stats the mirror directory. A failed
 * check is exit 2 naming the check, and NO fetch happens.
 *
 * Exit classes (the note, line 118-122): precheck failure = exit 2, the
 * check named; a team-branches fetch that fails at the TRANSPORT (a bad
 * source) = exit 1 with the captured git output (first 200 bytes, M1053's
 * git_must idiom); a non-fast-forward REJECTION (the refspec carries no `+`)
 * = the output captured and reported as the script's line, TOLERATED (the
 * other refspecs in the same fetch still applied -- cell W2); a failed
 * kept-attempt fetch = a report line, not fatal (the script's `|| log`
 * shape). A successful command = exit 0.
 *
 * THE INIT WIRING (the note's "Inputs"): init (M1053, jc_harness_init.c) is
 * the one that creates the mirror; it now also copies the mirror's `config`
 * bytes to <absdir>/mirror.git-config.harness-copy when the mirror is
 * written, so this command's check 3 can memcmp against the exact bytes the
 * harness wrote. A mirror whose stored copy is missing is refused (check 3
 * cannot run), naming the check.
 */

#include "jc_harness_mirror.h"

#include "jc_harness_config.h"
#include "jc_harness_notify.h"  /* M1287: the note to the lead (B5) */
#include "jc_hp_gateledger.h"  /* M1287: the ledger's rule, one rule with the gate and the push (B3) */
#include "jc_snprintf.h"
#include "jc_str.h"
#include "jc_vec.h"
#include "jc_proc.h"
#include "jc_utf8.h"    /* jc_utf8_trunc_len: no byte-counted %.Ns cut (utf8_cut_lint) */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>   /* getuid */
#include <dirent.h>
#include <sys/stat.h>

/* Paths hang off the config's dir / the mirror dir; give the joins room
 * (JC_PATH_MAX + 256), the same bound init uses. */
#define PATH_CAP 4352

/* The mirror's config is tiny (a [core] block + the origin remote); the
 * fetch and rev-parse children write at most a few KB. 256 KB is a floor,
 * not a fit (init's GIT_OUT_CAP). */
#define MIRROR_OUT_CAP (256 * 1024)

/* A fetch child: generous but bounded; a local-path fetch over a drive
 * clone is seconds. */
#define MIRROR_FETCH_TIMEOUT 60L

/* The first 200 bytes of a failed git child's output (M1053's git_must
 * idiom). */
#define MIRROR_ERR_CUT 200

/* A commit id's first 8 characters for a report line, cut at a UTF-8 boundary
 * (utf8_cut_lint: no new byte-counted %.Ns cut). An id is hex, so this is 8. */
#define MID_SHA8(s) ((int)(strlen((s)) > 8 ? jc_utf8_trunc_len((s), 8) : strlen((s))))

static void
refuse(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "jichi-harness: mirror: ");
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
    fflush(stderr);
}

/* One report line to stdout (`mirror fetch: ...`), flushed like init's say. */
static void
say(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fputs("mirror fetch: ", stdout);
    vfprintf(stdout, fmt, ap);
    fputc('\n', stdout);
    va_end(ap);
    fflush(stdout);
}

/* A bounded copy of the first MIRROR_ERR_CUT bytes of a string. */
static void
cut_copy(char *dst, size_t cap, const char *s)
{
    size_t n;
    if (dst == NULL || cap == 0) {
        return;
    }
    if (s == NULL) {
        dst[0] = '\0';
        return;
    }
    n = strlen(s);
    if (n > MIRROR_ERR_CUT) {
        n = MIRROR_ERR_CUT;
    }
    if (n >= cap) {
        n = cap - 1;
    }
    memcpy(dst, s, n);
    dst[n] = '\0';
}

/* Load the harness config. A refused load (unreadable file, malformed JSON,
 * a missing "dir") is a USAGE-class refusal (exit 2): the command cannot
 * derive the team path or the checkpoints root without a config. */
static int
load_cfg(const char *config_path, struct jc_arena *a,
         struct jc_harness_config *cfg)
{
    jc_status st;
    if (config_path == NULL) {
        refuse("needs --config <file> (the harness configuration)");
        return 2;
    }
    st = jc_harness_config_load(config_path, cfg, a);
    if (st != JC_OK) {
        const char *msg = jc_harness_config_error(cfg);
        refuse("%s", (msg != NULL) ? msg : "could not read the harness config");
        return 2;
    }
    if (cfg->drive_branch_prefix == NULL || cfg->drive_branch_prefix[0] == '\0') {
        refuse("the config has no drive.branchPrefix (the refset's $BR); "
               "fetch cannot name the team's branches");
        return 2;
    }
    return 0;
}

/* Build <mirror's parent>/mirror.git-config.harness-copy into dst (cap
 * PATH_CAP) -- the exact stored-copy path the note names, beside the
 * mirror, in the harness's dir (init's absdir, which is the mirror's
 * parent: init creates the mirror at <absdir>/mirror.git). Returns 0 on a
 * path that is too long. */
static int
build_stored_copy(const char *mirror, const char *base_hint,
                  char *dst, size_t cap)
{
    const char *slash;
    (void)base_hint;
    slash = strrchr(mirror, '/');
    if (slash != NULL && slash != mirror) {
        size_t blen = (size_t)(slash - mirror);
        char tmp[PATH_CAP];
        if (blen + 40 >= sizeof tmp) {
            return 0;
        }
        memcpy(tmp, mirror, blen);
        tmp[blen] = '\0';
        jc_snprintf(dst, cap, "%s/mirror.git-config.harness-copy", tmp);
    } else if (base_hint != NULL && base_hint[0] != '\0') {
        jc_snprintf(dst, cap, "%s/mirror.git-config.harness-copy", base_hint);
    } else {
        jc_snprintf(dst, cap, "%s", "mirror.git-config.harness-copy");
    }
    return 1;
}

/* Check 1 (git-free): <mirror>/HEAD exists and is a symref (a "ref: "
 * line). init --bare writes HEAD as a ref, so a harness mirror's HEAD is
 * always of this shape; a detached or missing HEAD is not a bare harness
 * mirror. (A non-bare dir has no <mirror>/HEAD at all, so this same check
 * catches it -- the team clone's HEAD lives in <mirror>/.git/HEAD.) */
static int
check_bare(const char *mirror, struct jc_arena *a)
{
    char path[PATH_CAP];
    char *text = NULL;
    jc_size len = 0;
    const char *p;
    jc_status st;
    int ok;

    jc_snprintf(path, sizeof path, "%s/HEAD", mirror);
    st = jc_read_file(path, &text, &len, a);
    if (st != JC_OK) {
        refuse("check 1 (bare): the mirror's HEAD file could not be read "
               "at %s -- a bare repository the harness wrote has one; the "
               "mirror was not created by `jichi-harness init`, or it is "
               "not a bare repository", path);
        return 2;
    }
    /* The first non-empty line must be a symref. */
    p = text;
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') {
        p++;
    }
    ok = strncmp(p, "ref: ", 5) == 0;
    if (!ok) {
        refuse("check 1 (bare): the mirror's HEAD is not a symref (a "
               "`ref: ...` line) -- a bare repository the harness wrote has "
               "one");
        return 2;
    }
    return 0;
}

/* Check 3 (git-free): the mirror's config is byte-identical to the copy the
 * harness stored when it created the mirror. A missing stored copy means the
 * mirror was not created by init (or the copy was lost) -- check 3 cannot
 * run, so the command is refused, naming the check. */
static int
check_config_bytes(const char *mirror, const char *stored_copy,
                   struct jc_arena *a)
{
    char path[PATH_CAP];
    char *live = NULL;
    char *stored = NULL;
    jc_size live_len = 0;
    jc_size stored_len = 0;
    jc_status st;

    jc_snprintf(path, sizeof path, "%s/config", mirror);
    st = jc_read_file(path, &live, &live_len, a);
    if (st != JC_OK) {
        refuse("check 3 (config bytes): the mirror's config could not be "
               "read at %s", path);
        return 2;
    }
    st = jc_read_file(stored_copy, &stored, &stored_len, a);
    if (st != JC_OK) {
        refuse("check 3 (config bytes): the harness's stored copy of the "
               "mirror config is missing at %s -- the mirror was not "
               "created by `jichi-harness init` (init stores the bytes it "
               "wrote), so check 3 cannot run; re-run init, or the mirror "
               "is not one this harness owns", stored_copy);
        return 2;
    }
    if (live_len != stored_len ||
        (live_len != 0 && memcmp(live, stored, live_len) != 0)) {
        refuse("check 3 (config bytes): the mirror's config DIFFERS from "
               "the copy the harness wrote (live %lu bytes vs stored %lu "
               "bytes) -- a mirror config is not something the agent "
               "re-writes; treat the mirror as altered (this is a "
               "check-then-use guard against the agent's own commands, "
               "not a fence against a same-uid racer; the complete fence "
               "is Mode B, def-330)",
               (unsigned long)live_len, (unsigned long)stored_len);
        return 2;
    }
    return 0;
}

/* Check 5 (git-free): no `objects/info/alternates` under the mirror. The
 * note's vector (supervisor point 1, measured on 2.53): git runs the
 * mirror's `core.alternateRefsCommand` while walking the refs of an
 * alternate object store, and the alternates file names where to walk. A
 * mirror the harness wrote has none; the refusal is the guard against the
 * agent (the empty `-c core.alternateRefsCommand=` on the fetch child is
 * the second layer, against a git that changes which side the traversal
 * runs on). */
static int
check_no_alternates(const char *mirror)
{
    char path[PATH_CAP];
    jc_snprintf(path, sizeof path, "%s/objects/info/alternates", mirror);
    if (jc_file_exists(path)) {
        refuse("check 5 (alternates): the mirror has an "
               "`objects/info/alternates` file at %s -- a mirror the "
               "harness wrote has none (walking its named alternates is "
               "P4 territory, recorded in DEFERRED.md); the fetch would "
               "run `core.alternateRefsCommand` over them, so it is "
               "refused", path);
        return 2;
    }
    return 0;
}

/* Check 4 (git-free, a directory listing rather than a git call): `hooks/`
 * holds nothing the harness did not tolerate. The harness puts NO hooks
 * there (CHANGED 11: init lays the repos out WITHOUT arming them, def-337).
 * NOTE (supervisor 2026-10-24 21:40): init removes the `.sample` templates
 * from the TEAM clone ONLY -- it does NOT touch this mirror's hooks/ -- so
 * a fresh init mirror's hooks/ still holds all 14 of git's own `*.sample`
 * files. Check 4 therefore TOLERATES those git templates (git never runs a
 * `.sample`; the fetch's `-c core.hooksPath=/dev/null` would not either)
 * and REFUSES any other regular file there (a plant, e.g. a
 * `hooks.reference-transaction` or a bare `post-receive`). Directories
 * (which git does not ship) are skipped, not refused. */
static int
check_hooks(const char *mirror)
{
    char path[PATH_CAP];
    DIR *d;
    struct dirent *e;
    struct stat st;

    jc_snprintf(path, sizeof path, "%s/hooks", mirror);
    d = opendir(path);
    if (d == NULL) {
        /* A missing hooks/ is not a harness mirror (git init --bare makes
         * one); check 1 usually caught it already, but name THIS check. */
        refuse("check 4 (hooks): the mirror has no hooks/ directory at %s "
               "-- a bare repository git wrote has one", path);
        return 2;
    }
    for (e = readdir(d); e != NULL; e = readdir(d)) {
        const char *name = e->d_name;
        const char *dot;
        char full[PATH_CAP];
        if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) {
            continue;
        }
        jc_snprintf(full, sizeof full, "%s/%s", path, name);
        if (stat(full, &st) != 0) {
            continue;   /* a vanished entry: not a plant */
        }
        if (!S_ISREG(st.st_mode)) {
            continue;   /* only regular files run as hooks */
        }
        dot = strrchr(name, '.');
        if (dot != NULL && strcmp(dot, ".sample") == 0) {
            continue;   /* git's own template; the fetch's
                           -c core.hooksPath=/dev/null never runs it, so a
                           reappearing .sample is tolerated -- but ANY other
                           regular file is refused (the note's check 4) */
        }
        /* refuse() BEFORE closedir(d) (SV:1200.1): name = e->d_name lives in
         * the DIR buffer; closing first read the freed buffer in the report
         * (ASan: heap-use-after-free READ). */
        refuse("check 4 (hooks): the mirror's hooks/ holds a regular "
               "file %s/%s that the harness did not put there -- "
               "init lays the mirror out without arming it (def-337), "
               "so a hook there is a plant", mirror, name);
        closedir(d);
        return 2;
    }
    closedir(d);
    return 0;
}

/* Check 2 (git-free): the mirror directory is owned by the harness's uid.
 * (The note's "mode 700" is not met by a `git init --bare` mirror -- that
 * is umask 022, mode 755, and init's own M1053 driver asserts the layout
 * init produces, so hard-refusing a 755 mirror would make every
 * init-created mirror fail; the ownership stat is the concrete,
 * init-consistent half of the note's check 2, and is what "owned by the
 * harness's uid" means. A same-uid racer is out of scope -- def-330.) */
static int
check_ownership(const char *mirror)
{
    struct stat st;
    if (stat(mirror, &st) != 0) {
        refuse("check 2 (ownership): the mirror directory could not be "
               "stat'ed at %s", mirror);
        return 2;
    }
    if (!S_ISDIR(st.st_mode)) {
        refuse("check 2 (ownership): %s is not a directory -- a mirror is "
               "a bare repository directory", mirror);
        return 2;
    }
    if (st.st_uid != getuid()) {
        refuse("check 2 (ownership): the mirror is owned by uid %ld, not "
               "the harness's uid %ld -- a mirror the harness wrote is "
               "owned by it", (long)st.st_uid, (long)getuid());
        return 2;
    }
    return 0;
}

/* The precheck: all five checks, in the note's order, BEFORE any git call
 * in the mirror. Returns 0 when the mirror is one the harness wrote and
 * still holds. */
static int
precheck(const char *mirror, const char *cfg_dir, struct jc_arena *a)
{
    char stored[PATH_CAP];
    int rc;
    if (!build_stored_copy(mirror, cfg_dir, stored, sizeof stored)) {
        refuse("the mirror path is too long to build the stored-copy path");
        return 2;
    }
    rc = check_bare(mirror, a);
    if (rc != 0) {
        return rc;
    }
    rc = check_ownership(mirror);
    if (rc != 0) {
        return rc;
    }
    rc = check_config_bytes(mirror, stored, a);
    if (rc != 0) {
        return rc;
    }
    rc = check_no_alternates(mirror);
    if (rc != 0) {
        return rc;
    }
    rc = check_hooks(mirror);
    if (rc != 0) {
        return rc;
    }
    return 0;
}

/* Run a git child in `repo` with the M2 neutralisation (behaviour 3), the
 * empty GIT_CONFIG_GLOBAL/SYSTEM files (behaviour 4, the env vector), and
 * the empty `core.alternateRefsCommand=` (behaviour 5). `args`/`nargs` are
 * the git subcommand and its options; at most 8 (every call below is 5 or
 * fewer). Returns jc_proc_capture's code: the child's exit status, -1 on
 * spawn failure, -2 on timeout. */
static int
git_m2(struct jc_sb *out, const char *repo, const char *e_global,
       const char *e_system, const char *const args[], int nargs)
{
    char *argv[20];
    char *env[3];
    struct jc_vec envv;
    int k = 0;
    int i;

    if (nargs > 8) {
        return -1;
    }
    argv[k++] = (char *)"git";
    argv[k++] = (char *)"-c"; argv[k++] = (char *)"core.fsmonitor=";
    argv[k++] = (char *)"-c"; argv[k++] = (char *)"log.showSignature=false";
    argv[k++] = (char *)"-c"; argv[k++] = (char *)"commit.gpgsign=false";
    argv[k++] = (char *)"-c"; argv[k++] = (char *)"core.hooksPath=/dev/null";
    argv[k++] = (char *)"-c"; argv[k++] = (char *)"core.alternateRefsCommand=";
    argv[k++] = (char *)"-C";
    argv[k++] = (char *)repo;
    for (i = 0; i < nargs; i++) {
        argv[k++] = (char *)args[i];
    }
    argv[k] = NULL;

    /* The env slot: two empty files the harness owns (behaviour 4). The
     * child reads an empty global and an empty system, so a plant in the
     * agent's ~/.gitconfig (uploadpack.packObjectsHook and the rest of the
     * global level) is not seen by the fetch child or the serve child it
     * spawns. */
    env[0] = (char *)e_global;
    env[1] = (char *)e_system;
    env[2] = (char *)"";
    jc_vec_init(&envv, sizeof(char *));
    {
        int j;
        for (j = 0; j < 2; j++) {
            if (jc_vec_push(&envv, &env[j]) != JC_OK) {
                jc_vec_free(&envv);
                return -1;
            }
        }
    }
    (void)env[2];
    i = (int)jc_proc_capture(argv, &envv, NULL, out, MIRROR_OUT_CAP,
                             MIRROR_FETCH_TIMEOUT, NULL);
    jc_vec_free(&envv);
    return i;
}

/* The first line of a `rev-parse --short` capture (the short hash), NUL
 * trimmed, or NULL when the ref did not resolve. */
static char *
first_line(struct jc_sb *out, struct jc_arena *a)
{
    char *s;
    const char *p;
    const char *nl;
    jc_size len;
    if (out->data == NULL) {
        return NULL;
    }
    p = out->data;
    nl = strchr(p, '\n');
    len = (nl != NULL) ? (jc_size)(nl - p) : strlen(p);
    if (len == 0) {
        return NULL;
    }
    s = (char *)jc_arena_calloc(a, len + 1);
    if (s == NULL) {
        return NULL;
    }
    memcpy(s, p, len);
    s[len] = '\0';
    return s;
}

/* ---- M1287: the identity check at the team->mirror fetch -------------------
 * The dial host.mirrorIdentity: off (the default, absent or the word "off"
 * = today's behaviour byte for byte), warn (main moves, the bad commits are
 * named as a warning) or refuse (main is HELD, the bad commits are named,
 * a note goes to the lead). The loader keeps the word as written; mid_dial
 * reads it and the fetch refuses a word it does not know (exit 2, no
 * fetch), as the push's dials do (a misspelt "refuse" is never read as
 * off). The judge applies the ledger's own rule (B3,
 * jc_hp_gateledger_judge_list: one rule with the gate's ledger stage and
 * the push's identity check) reading host.ledgerAddress / host.ledgerModels
 * / host.ledgerAccept (the push's P88 fields; an absent address or models
 * with the dial on is a refusal, exit 2, T2). The note (B5) goes out
 * through jc_harness_notify_push with the fetch's config_path, ONCE PER
 * NEW SET (the tick's idiom, src/harness/jc_hp_tick.c:362: a state file
 * holds the set told last; the same set again sends nothing; a gone set
 * clears it; a failed delivery is kept in a .pending file and retried the
 * next fetch), its own state and pending files under the drive dir
 * (design open 2: <D>, not <D>-host, beside harness.log). */

#define MID_OFF 0
#define MID_WARN 1
#define MID_REFUSE 2

static int
mid_dial(const char *v)
{
    if (v == NULL || v[0] == '\0' || strcmp(v, "off") == 0) {
        return MID_OFF;
    }
    if (strcmp(v, "warn") == 0) {
        return MID_WARN;
    }
    if (strcmp(v, "refuse") == 0) {
        return MID_REFUSE;
    }
    return -1;
}

/* The fetch's own config path, kept file-static for the note (B5):
 * jc_harness_mirror_fetch_run sets it before any fetch, and the note goes
 * out through jc_harness_notify_push WITH THE FETCH'S config_path (the
 * note's inbox is <D>/inbox, <D> the fetch's config's dir). The git
 * children this file runs read no config: they run in the mirror with the
 * M2 set and the empty GIT_CONFIG files. */
static const char *g_mid_config_path;

/* The team-branches fetch: `git -C <mirror> fetch -q --no-tags <team clone>
 * "refs/heads/$BR/main:refs/heads/$BR/main" plus the work wildcard refspec
 * (refs/heads/$BR/work, star -> refs/heads/$BR/work, star). The SOURCE is
 * the team's clone -- the note's measured behaviour 1 (`git -C $MIRROR
 * fetch -q --no-tags <absolute path to the team clone> ...`), where the
 * script's container-served team stands. No `+` anywhere (a ref rewritten
 * in the team is not carried over -- cell W2), no --prune (a ref deleted
 * inside stays in the mirror -- cell W1).
 *
 * M1287: with the dial warn/refuse the main refspec is instead the FORCED
 * quarantine one, `+refs/heads/$BR/main:refs/jichi/incoming/$BR/main`
 * (B1: nothing moves main before the judge), in the SAME fetch -- the work
 * refset keeps its no-`+` refspec, unchanged; with the dial off the
 * command line is byte-for-byte today's (no quarantine ref).
 *
 * Measured on git 2.53 with -q (the spec's flag): a non-FF REJECTION exits
 * 1 with NO output (the `! [rejected] ... (non-fast-forward)` line is
 * progress and -q suppresses it), while a TRANSPORT failure (a bad source
 * path) exits 1 WITH output (`fatal: ... does not appear to be a git
 * repository`). So the two rc=1 classes are told apart by whether git said
 * anything: silent rc=1 is the tolerated non-FF (the mirror keeps the old
 * tip, the other refspecs still applied), loud rc=1 is a transport failure
 * (exit 1, output captured). Returns the process exit code: 0 on success or
 * a tolerated non-FF; 1 on a transport failure (the captured output is
 * reported). */
static int
fetch_team_branches(const char *mirror, const char *team_path,
                    const char *br, int quarantine,
                    const char *e_global, const char *e_system,
                    struct jc_arena *a)
{
    const char *argv[10];
    struct jc_sb out;
    char cut[224];
    int rc;
    int n;

    if (team_path == NULL || team_path[0] == '\0') {
        refuse("the config has no `dir`, so the team's clone (the fetch "
               "source) cannot be located");
        return 2;
    }
    (void)a;
    jc_sb_init(&out);
    n = 0;
    argv[n++] = (char *)"fetch";
    argv[n++] = (char *)"-q";
    argv[n++] = (char *)"--no-tags";
    argv[n++] = (char *)team_path;
    {
        char rs1[512];
        char rs2[512];
        if (quarantine) {
            /* M1287 B1: main is fetched FORCED into the quarantine ref, so
             * nothing moves main before the judge; the work refset below
             * keeps its no-`+` refspec, unchanged. */
            jc_snprintf(rs1, sizeof rs1,
                        "+refs/heads/%s/main:refs/jichi/incoming/%s/main",
                        br, br);
        } else {
            jc_snprintf(rs1, sizeof rs1,
                        "refs/heads/%s/main:refs/heads/%s/main", br, br);
        }
        jc_snprintf(rs2, sizeof rs2,
                    "refs/heads/%s/work/*:refs/heads/%s/work/*", br, br);
        argv[n++] = (char *)rs1;
        argv[n++] = (char *)rs2;
    }
    argv[n] = NULL;

    rc = git_m2(&out, mirror, e_global, e_system, argv, n);
    if (rc == -1 || rc == -2) {
        cut_copy(cut, sizeof cut, out.data);
        refuse("the team-branches fetch could not run (rc=%d): %s", rc, cut);
        jc_sb_free(&out);
        return 1;
    }
    if (rc == 0) {
        jc_sb_free(&out);
        return 0;
    }
    /* rc != 0, measured shape (2.53, -q): */
    cut_copy(cut, sizeof cut, out.data);
    if (rc == 1 && (out.data == NULL || out.data[0] == '\0')) {
        /* A SILENT rc=1: the no-`+` discipline rejecting a non-fast-forward
         * ref. The expected case it exists for: report it as the script's
         * line and TOLERATE it (the other refspecs in the same fetch still
         * applied, so the mirror is left with whatever the fetch applied). */
        say("the fetch of the team's branches: a ref was not carried over "
            "(non-fast-forward, refused -- the refset has no `+`)");
        jc_sb_free(&out);
        return 0;
    }
    /* A LOUD rc=1 (or any other non-zero): the fetch failed at the
     * transport (a bad source) or otherwise did not do its job: exit 1,
     * the captured git output named (the first 200 bytes). */
    refuse("the fetch of the team's branches failed (rc=%d): %s", rc, cut);
    jc_sb_free(&out);
    return 1;
}

/* M1287 B2: the ref's full id in `mirror`, 40 hex in `out`, and *have = 1
 * when the ref resolved (`rev-parse -q --verify <ref>^{commit}`). Returns 1
 * when git ran (the ref may or may not resolve), 0 when the read itself
 * failed (the caller fails closed -- a held main is the safe side). */
static int
mid_ref_id(const char *mirror, const char *ref, char out[41], int *have,
           const char *e_global, const char *e_system)
{
    const char *argv[5];
    char spec[560];
    struct jc_sb o;
    int rc;

    *have = 0;
    if (jc_snprintf(spec, sizeof spec, "%s^{commit}", ref) >= (int)sizeof spec) {
        return 0;
    }
    argv[0] = (char *)"rev-parse";
    argv[1] = (char *)"-q";
    argv[2] = (char *)"--verify";
    argv[3] = spec;
    argv[4] = NULL;
    jc_sb_init(&o);
    rc = git_m2(&o, mirror, e_global, e_system, argv, 4);
    if (rc < 0) {
        jc_sb_free(&o);
        return 0;
    }
    if (rc == 0 && o.data != NULL && o.len >= 40 && o.len <= 41) {
        memcpy(out, o.data, 40);
        out[40] = '\0';
        *have = 1;
    }
    jc_sb_free(&o);
    return 1;
}

/* M1287 B2: is `anc` an ancestor of `desc` in `mirror` (`git merge-base
 * --is-ancestor`)? *ok = 1 when it is, 0 when it is not. Returns 0 when the
 * read itself failed (the caller fails closed -- a held main is the safe
 * side; git's own rc for "not an ancestor" is 1, a run that errors is
 * something else). */
static int
mid_is_ancestor(const char *mirror, const char *anc, const char *desc,
                const char *e_global, const char *e_system, int *ok)
{
    const char *argv[4];
    struct jc_sb out;
    int rc;

    *ok = 0;
    argv[0] = (char *)"merge-base";
    argv[1] = (char *)"--is-ancestor";
    argv[2] = (char *)anc;
    argv[3] = (char *)desc;
    jc_sb_init(&out);
    rc = git_m2(&out, mirror, e_global, e_system, argv, 4);
    jc_sb_free(&out);
    if (rc == 0 || rc == 1) {
        *ok = (rc == 0);
        return 1;
    }
    return 0;
}

/* M1287 B3: judge the set `tip ^main` in the mirror with the ledger's own
 * rule (jc_hp_gateledger_judge_list, one rule with the gate's ledger stage
 * and the push's identity check). `main` is NULL for the B6 case (the
 * mirror has no main yet: no old tip, the set is the whole `tip`). The
 * ledger's lines come back in `lines` (NUL-terminated, each the
 * reference's bytes: the bad `%.8s <reasons>` and the accepted
 * `%.8s accepted: ...`); the count of BAD (not accepted) commits in
 * *n_bad, the full set count in *n_set -- the count is judge_list's own
 * *n_bad, read, not re-derived (the push's id_judge idiom,
 * src/harness/jc_harness_push.c: it zeroes *n_bad, calls judge_list,
 * and READS *n_bad; judge_list already counts every bad commit, the DD6
 * hard-continue included, so a re-count over the lines would print twice
 * the truth). 0 = every commit was judged; 1 = a read failed (fail
 * closed: what could not be judged is not taken, the caller holds). The accept list is the config's host.ledgerAccept,
 * resolved against the config's dir when it is not absolute (design open
 * 2: the host copies it into the drive's conf/, the container reads it
 * read-only); an unreadable file is an EMPTY list (the loader's contract),
 * a read that fails is a failure (fail closed). */
static int
mid_judge(const char *mirror, const char *tip, const char *main,
          const struct jc_harness_config *cfg,
          const char *e_global, const char *e_system, struct jc_arena *a,
          char *lines, size_t lines_cap, int *n_bad, int *n_set)
{
    char accept_res[PATH_CAP];
    const char *af = NULL;
    struct jc_sb list;
    struct jc_vec accept;
    FILE *t;
    char line[2048];
    int n_commits = 0;
    int rc;
    size_t used = 0;

    *n_bad = 0;
    *n_set = 0;
    lines[0] = '\0';
    /* Two SEPARATE rev arguments: `tip` and `^main` (a revision string
     * cannot carry a space, so the `^` is its own argument, the push's
     * id_list shape). */
    {
        char neg[96];
        const char *argv[4];
        if (main != NULL &&
            jc_snprintf(neg, sizeof neg, "^%s", main) >= (int)sizeof neg) {
            return 1;
        }
        jc_sb_init(&list);
        argv[0] = (char *)"rev-list";
        argv[1] = (char *)tip;
        argv[2] = (main != NULL) ? neg : NULL;
        argv[3] = NULL;
        rc = git_m2(&list, mirror, e_global, e_system, argv,
                    (main != NULL) ? 3 : 2);
        if (rc != 0) {
            jc_sb_free(&list);
            return 1;   /* a read failed: fail closed */
        }
    }
    if (cfg->host_ledger_accept != NULL &&
        cfg->host_ledger_accept[0] != '\0') {
        if (cfg->host_ledger_accept[0] == '/') {
            af = cfg->host_ledger_accept;
        } else if (jc_snprintf(accept_res, sizeof accept_res, "%s/%s",
                                cfg->dir, cfg->host_ledger_accept)
                       >= (int)sizeof accept_res) {
            jc_sb_free(&list);
            return 1;   /* the path does not fit: a read that failed */
        } else {
            af = accept_res;
        }
    }
    if (jc_hp_gateledger_load_accept(af, a, &accept) != 0) {
        jc_sb_free(&list);
        return 1;   /* -1 = out of memory only: fail closed */
    }
    t = tmpfile();
    if (t == NULL) {
        jc_vec_free(&accept);
        jc_sb_free(&list);
        return 1;
    }
    rc = jc_hp_gateledger_judge_list(mirror, (const char *)list.data,
                                     (size_t)list.len,
                                     cfg->host_ledger_address,
                                     cfg->host_ledger_models, &accept, a, t,
                                     &n_commits, n_bad);
    jc_vec_free(&accept);
    jc_sb_free(&list);
    if (rc != 0) {
        fclose(t);
        return 1;   /* a read failed: what is behind it was not judged */
    }
    rewind(t);
    while (fgets(line, sizeof line, t) != NULL) {
        size_t ll = strlen(line);
        while (ll > 0 && (line[ll - 1] == '\n' || line[ll - 1] == '\r')) {
            line[--ll] = '\0';
        }
        if (ll == 0) {
            continue;
        }
        /* The lines are kept as the ledger printed them (the accepted
         * lines included: the note names the set, and the fetch's own
         * per-commit lines skip them there). The bad count is judge_list's
         * own *n_bad (read, above -- NOT re-derived here: judge_list
         * already counted it, a second count would print twice the
         * truth). */
        if (used + ll + 1 < lines_cap) {
            memcpy(lines + used, line, ll);
            lines[used + ll] = '\n';
            used += ll + 1;
            lines[used] = '\0';
        }
    }
    fclose(t);
    *n_set = n_commits;
    return 0;
}

/* M1287 B4's move: `git update-ref refs/heads/$BR/main <tip> <old>`, a
 * compare-and-swap (old = the current main, or the all-zeros when the
 * mirror has no main yet -- the B6 first-fetch arm, no judgement). A CAS
 * failure is REPORTED and is exit 1: main moved between the fetch and the
 * move, and the second fetch's work must not be silently dropped. 0 =
 * moved (or the read failed, reported). */
static int
mid_move(const char *mirror, const char *br, const char *tip,
         const char *old, const char *e_global, const char *e_system)
{
    static const char zeros[41] =
        "0000000000000000000000000000000000000000";
    const char *argv[4];
    char mref[512];
    struct jc_sb out;
    char cut[224];
    int rc;

    if (jc_snprintf(mref, sizeof mref, "refs/heads/%s/main", br)
        >= (int)sizeof mref) {
        refuse("the branch prefix is too long to name the mirror's main; "
               "the move is refused (fail-closed)");
        return 1;
    }
    /* git update-ref <ref> <newvalue> <oldvalue>: a compare-and-swap. */
    argv[0] = (char *)"update-ref";
    argv[1] = mref;
    argv[2] = (char *)tip;
    argv[3] = (char *)((old != NULL) ? old : zeros);
    jc_sb_init(&out);
    rc = git_m2(&out, mirror, e_global, e_system, argv, 4);
    if (rc != 0) {
        cut_copy(cut, sizeof cut, out.data);
        refuse("the mirror's main could not be moved (`git update-ref` "
               "rc=%d): %s -- a compare-and-swap failure means main moved "
               "between the fetch and the move; nothing was silently "
               "dropped, re-run the fetch", rc, cut);
        jc_sb_free(&out);
        return 1;
    }
    jc_sb_free(&out);
    return 0;
}

/* M1287 B5: the note to the lead, ONCE PER NEW SET, as the push's
 * tick_identity_send does (src/harness/jc_hp_tick.c:362): a state file
 * (<dir>/mirror-identity.state) holds the set told last (keyed on the
 * incoming TIP's full id, the set the hold/warning is about); the same set
 * again sends nothing (the commits are still there because nobody has
 * repaired them, and a note every fetch would bury the inbox); a set that
 * is gone (no bad set this fetch) clears the file (so the same fault later
 * is told again); a failed delivery is KEPT in <dir>/mirror-identity
 * .pending and retried on the next fetch. The delivery goes out through
 * jc_harness_notify_push WITH THE FETCH'S config_path (g_mid_config_path).
 * `hold` names the hold (refuse: the set is HELD, main did not move); warn
 * marks the note a warning (the set was taken, main moved). `lines` is the
 * ledger's lines for the set; `first8` the note's name (the first named
 * commit's %.8s, or the tip's short). 0 = nothing owed this fetch (no new
 * set, or the note delivered), 1 = the note could not be delivered (kept
 * in the .pending file for the next fetch). */
static int
mid_note(const char *dir, const char *br, const char *set,
         const char *first8, const char *lines, int hold,
         struct jc_arena *a)
{
    char sp[PATH_CAP];
    char pp[PATH_CAP];
    char old[128];
    FILE *f;
    char text[16384];
    size_t used;
    int nrc;

    if (jc_snprintf(sp, sizeof sp, "%s/mirror-identity.state", dir)
        >= (int)sizeof sp ||
        jc_snprintf(pp, sizeof pp, "%s/mirror-identity.pending", dir)
        >= (int)sizeof pp) {
        return 0;   /* the paths do not fit: say nothing (the hold is
                     * already named on the fetch's output); the next
                     * fetch tries again */
    }
    /* A note an earlier fetch could not deliver goes first (the tick's
     * idiom): if it still cannot be delivered, this fetch sends nothing
     * else -- one kept note at a time, and the fetch's own lines are on
     * the harness log meanwhile. */
    f = fopen(pp, "rb");
    if (f != NULL) {
        static char pend[17408];
        char *l2;
        char *l3;
        size_t n;

        n = fread(pend, 1, sizeof pend - 1, f);
        pend[n] = '\0';
        fclose(f);
        l2 = strchr(pend, '\n');
        l3 = (l2 != NULL) ? strchr(l2 + 1, '\n') : NULL;
        if (l2 == NULL || l3 == NULL) {
            remove(pp);   /* not a kept note: nothing to send */
        } else {
            /* The kept note is `first8\nset\ntext` (the write below):
             * pend (the first line) is the note's name, l2 + 1 the SET
             * (the state's key), l3 + 1 the note's TEXT -- the tick's
             * idiom (tick_identity_send: config, sha8, set, text). */
            *l2 = '\0';
            *l3 = '\0';
            nrc = jc_harness_notify_push(g_mid_config_path, pend, l3 + 1, a);
            if (nrc != 0) {
                say("the note to the lead could not be re-delivered "
                    "(notify rc=%d); it is kept and tried again on the "
                    "next fetch", nrc);
                return 1;
            }
            remove(pp);
            f = fopen(sp, "wb");
            if (f != NULL) {
                fputs(l2 + 1, f);
                fputc('\n', f);
                fclose(f);
            }
        }
    }
    old[0] = '\0';
    f = fopen(sp, "rb");
    if (f != NULL) {
        size_t n;

        n = fread(old, 1, sizeof old - 1, f);
        old[n] = '\0';
        fclose(f);
        while (n > 0 && (old[n - 1] == '\n' || old[n - 1] == '\r')) {
            old[--n] = '\0';
        }
    }
    if (strcmp(old, set) == 0) {
        return 0;   /* told already: the same set again sends nothing */
    }
    /* Assemble the note's text: the hold names the hold; warn marks it a
     * warning. The commits, each with the ledger's reasons. The repair,
     * named (B4: rebase --exec in the team clone, safe because nothing has
     * left it). */
    used = (size_t)jc_snprintf(text, sizeof text,
        hold
            ? "MIRROR FETCH HELD BACK: %s/main was NOT taken into the "
              "mirror: commit(s) the team's fetch would add do not carry "
              "the operator's identity or the three trailers. %s/main "
              "stays on the host (the team clone) until they are "
              "repaired.\n\n"
            : "WARNING (the commits WERE taken): commit(s) the team's "
              "fetch added to %s/main do not carry the operator's "
              "identity or the three trailers. %s/main moved, and the "
              "gate's ledger will refuse them when they reach the "
              "remote.\n\n",
        br, br);
    if (used >= sizeof text) {
        used = sizeof text - 1;
    }
    if (used + strlen(lines) + 160 < sizeof text) {
        jc_snprintf(text + used, sizeof text - used,
                    "The commits, each with the ledger's reasons:\n%s\n"
                    "What to do. A commit that has NOT left the team "
                    "clone can still be changed: in the team clone, "
                    "git rebase --exec 'git commit --amend --no-edit "
                    "--trailer \"<Key>: <value>\"' (rebase --exec in the "
                    "team clone, safe because nothing has left it). The "
                    "next fetch judges the commits again, and this note "
                    "is not repeated for the same set.",
                    lines);
    }
    nrc = jc_harness_notify_push(g_mid_config_path, first8, text, a);
    if (nrc != 0) {
        say("the note to the lead could not be delivered (notify rc=%d); "
            "it is kept and tried again on the next fetch", nrc);
        f = fopen(pp, "wb");
        if (f != NULL) {
            fputs(first8, f);
            fputc('\n', f);
            fputs(set, f);
            fputc('\n', f);
            fputs(text, f);
            fclose(f);
        }
        return 1;
    }
    f = fopen(sp, "wb");
    if (f != NULL) {
        fputs(set, f);
        fputc('\n', f);
        fclose(f);
    }
    return 0;
}

/* M1287 B5: the tick's "a gone set clears the file" arm. A clean fetch (no
 * bad set: n_bad == 0) or a no-op fetch forgets the set told last, so the
 * SAME fault later is told again. */
static void
mid_state_clear(const char *dir)
{
    char sp[PATH_CAP];
    if (jc_snprintf(sp, sizeof sp, "%s/mirror-identity.state", dir)
        < (int)sizeof sp) {
        remove(sp);
    }
}

/* M1287 B1: the quarantine ref is a TRANSIENT staging ref for the forced
 * fetch; main is the durable home. Once the judgement and the (refused or
 * made) move are done, the quarantine ref is deleted so the mirror holds no
 * staging ref -- a bad commit that was refused is not left anywhere in the
 * mirror. A failed deletion is not reported (it is inert: the next fetch
 * overwrites it). */
static void
mid_quarantine_clear(const char *mirror, const char *br,
                     const char *e_global, const char *e_system)
{
    const char *argv[4];
    char qref[512];
    struct jc_sb out;
    if (jc_snprintf(qref, sizeof qref,
                    "refs/jichi/incoming/%s/main", br)
        >= (int)sizeof qref) {
        return;
    }
    argv[0] = (char *)"update-ref";
    argv[1] = (char *)"-d";
    argv[2] = qref;
    argv[3] = NULL;
    jc_sb_init(&out);
    (void)git_m2(&out, mirror, e_global, e_system, argv, 3);
    jc_sb_free(&out);
}

/* M1287 B2+B3+B4+B5: the fetch's identity check, run after the quarantine
 * fetch (B1) with the dial warn or refuse. Returns the fetch's exit code:
 * 0 = the set was taken (warn) or there was no set to judge (a clean or
 * empty set); 1 = main was HELD (refuse, or a failed read: fail closed) or
 * the move's CAS failed. The refuse prints one line per bad commit and a
 * summary line naming the repair; the warn prints the same lines marked as
 * a warning. A first fetch (the mirror has no main yet, B6) moves main
 * unconditionally, no judgement. */
static int
mid_fetch(const char *mirror, const char *br, const char *cfgdir,
          const struct jc_harness_config *cfg, int dial,
          const char *e_global, const char *e_system, struct jc_arena *a)
{
    char qref[512];
    char mref[512];
    char tip[41];
    char old[41];
    char first8[16];
    char lines[8192];
    int have_q = 0;
    int have_m = 0;
    int is_anc = 0;
    int n_bad = 0;
    int n_set = 0;
    int i;

    if (jc_snprintf(qref, sizeof qref,
                    "refs/jichi/incoming/%s/main", br)
        >= (int)sizeof qref ||
        jc_snprintf(mref, sizeof mref, "refs/heads/%s/main", br)
        >= (int)sizeof mref) {
        refuse("the branch prefix is too long to name the quarantine ref; "
               "the fetch is refused (fail-closed)");
        return 1;
    }
    /* B2: is there an incoming set at all? */
    if (!mid_ref_id(mirror, qref, tip, &have_q, e_global, e_system)) {
        refuse("the fetch could not read the quarantine ref %s; main is "
               "left alone (fail-closed)", qref);
        return 1;
    }
    if (!have_q) {
        mid_state_clear(cfgdir);   /* the set is gone: forget the state */
        return 0;   /* the team has no $BR/main: nothing was fetched,
                     * nothing to judge or move */
    }
    if (!mid_ref_id(mirror, mref, old, &have_m, e_global, e_system)) {
        refuse("the fetch could not read the mirror's %s; main is left "
               "alone (fail-closed)", mref);
        return 1;
    }
    if (have_m) {
        /* B2: fast-forward test. The incoming tip is not a descendant of
         * the mirror's main -> today's non-fast-forward: print today's
         * line byte for byte, leave main, judge nothing. */
        if (!mid_is_ancestor(mirror, old, tip, e_global, e_system,
                             &is_anc)) {
            refuse("the fetch could not test whether the incoming %s/main "
                   "descends from the mirror's (git merge-base failed); "
                   "main is left alone (fail-closed)", br);
            return 1;
        }
        if (!is_anc) {
            say("the fetch of the team's branches: a ref was not carried "
                "over (non-fast-forward, refused -- the refset has no "
                "`+`)");
            /* The quarantine ref (the rejected incoming) is a staging
             * artifact: delete it so the mirror holds no rejected tip
             * (the next forced fetch would overwrite it regardless). */
            mid_quarantine_clear(mirror, br, e_global, e_system);
            return 0;
        }
    }
    /* B6: no mirror main yet (the first fetch): no judgement; the incoming
     * ref moves main unconditionally (update-ref old = the all-zeros CAS). */
    if (!have_m) {
        int mrc = mid_move(mirror, br, tip, NULL, e_global, e_system);
        mid_quarantine_clear(mirror, br, e_global, e_system);
        return mrc;
    }
    /* B3: judge `tip ^old` (the set the fetch would add onto main). */
    if (mid_judge(mirror, tip, old, cfg, e_global, e_system, a, lines,
                  sizeof lines, &n_bad, &n_set) != 0) {
        /* A read failed: fail closed. The quarantine ref (the staged
         * commits) is removed: it is a staging artifact, and main never
         * took it. */
        mid_quarantine_clear(mirror, br, e_global, e_system);
        refuse("the identity check could not judge the commits the fetch "
               "would add to %s/main (a read failed); main is left alone "
               "(fail-closed)", br);
        return 1;
    }
    if (n_bad == 0) {
        /* A clean set: main moves (warn and refuse both take it), no
         * warning lines. The set is gone: forget the state, so the same
         * fault later is told again (the tick's idiom). The quarantine
         * ref is removed (main is the durable home). */
        mid_state_clear(cfgdir);
        mid_quarantine_clear(mirror, br, e_global, e_system);
        return mid_move(mirror, br, tip, old, e_global, e_system);
    }
    /* B4: the set is not clean. One line per bad commit, then the summary
     * line (refuse names the hold, warn marks it a warning). */
    for (i = 0; lines[i] != '\0'; i++) {
        if (lines[i] == '\n') {
            char line[8192];
            size_t ll = (size_t)i;
            if (ll >= sizeof line) {
                ll = sizeof line - 1;
            }
            memcpy(line, lines, ll);
            line[ll] = '\0';
            /* An accepted line is not a bad commit: the summary counts
             * only the bad ones, and the accepted set does not name a
             * commit to hold. */
            if (ll >= 9 && line[8] == ' ' &&
                strncmp(line + 9, "accepted:", 9) == 0) {
                continue;
            }
            if (dial == MID_REFUSE) {
                say("identity: held %.*s %s", MID_SHA8(line), line, line + 8);
            } else {
                say("identity: WARNING (main moved) %.*s %s", MID_SHA8(line),
                    line, line + 8);
            }
        }
    }
    /* first8: the first named commit's %.8s (the note's name), or the
     * tip's short when the lines hold none (defensive). */
    if (lines[0] != '\0' && strlen(lines) >= 8) {
        memcpy(first8, lines, 8);
        first8[8] = '\0';
    } else {
        memcpy(first8, tip, 8);
        first8[8] = '\0';
    }
    if (dial == MID_REFUSE) {
        say("identity: HELD -- %d commit(s) on the team's %s/main do not "
            "carry the identity or the three trailers; the mirror's "
            "%s/main was NOT moved. Repair: git rebase --exec in the team "
            "clone (safe, nothing has left it).", n_bad, br, br);
    } else {
        say("identity: WARNING -- %d commit(s) on the team's %s/main do "
            "not carry the identity or the three trailers; the mirror's "
            "%s/main MOVED. The gate's ledger will refuse them at the "
            "push.", n_bad, br, br);
    }
    if (dial == MID_REFUSE) {
        /* B4 refuse: do NOT move main. B5: the note (the set is held).
         * The quarantine ref (the held commits) is deleted: a refused
         * commit is not left anywhere in the mirror. */
        mid_note(cfgdir, br, tip, first8, lines, 1, a);
        mid_quarantine_clear(mirror, br, e_global, e_system);
        return 1;
    }
    /* B4 warn: move main. B5: the note (the set was taken). */
    if (mid_move(mirror, br, tip, old, e_global, e_system) != 0) {
        return 1;
    }
    mid_note(cfgdir, br, tip, first8, lines, 0, a);
    mid_quarantine_clear(mirror, br, e_global, e_system);
    return 0;
}

/* The kept-attempt fetch for one checkpoint store: `git -C <mirror> fetch
 * -q --no-tags <store>`, refspec refs/jichi/discarded, star ->
 * refs/kept/<k>, star (the store's discarded attempts into the mirror's
 * kept refs). The store is a jichi shadow repo (a git repo directory);
 * the M2 set + isolation + the empty alternateRefsCommand flag are on the
 * child because the store's config is agent-writable too (the note's
 * kept-attempt paragraph). A failure is REPORTED, not fatal (the script's
 * `|| log` shape). */
static void
fetch_kept(const char *mirror, const char *store, const char *k,
           const char *e_global, const char *e_system)
{
    char rs[512];
    const char *argv[7];
    struct jc_sb out;
    char cut[224];
    int n = 0;
    int rc;

    jc_snprintf(rs, sizeof rs, "refs/jichi/discarded/*:refs/kept/%s/*", k);
    argv[n++] = (char *)"fetch";
    argv[n++] = (char *)"-q";
    argv[n++] = (char *)"--no-tags";
    argv[n++] = (char *)store;
    argv[n++] = (char *)rs;
    argv[n] = NULL;

    jc_sb_init(&out);
    rc = git_m2(&out, mirror, e_global, e_system, argv, n);
    cut_copy(cut, sizeof cut, out.data);
    if (rc != 0) {
        say("the fetch of the kept attempts of %s failed (rc=%d): %s",
            k, rc, cut);
    }
    jc_sb_free(&out);
}

/* The first `worktree = <path>` line of a checkpoint's config, read as a
 * FILE (the note: "the container wrote it"; the script's sed shape
 * `^[[:space:]]*worktree[[:space:]]*=[[:space:]]*`, kept exactly). The
 * value is arena-allocated; NULL when there is no such line. */
static char *
checkpoint_worktree(const char *store_cfg, struct jc_arena *a)
{
    char *text = NULL;
    jc_size len = 0;
    const char *p;
    const char *line;
    char *val;
    jc_size vlen;
    if (jc_read_file(store_cfg, &text, &len, a) != JC_OK) {
        return NULL;
    }
    p = text;
    while (*p != '\0') {
        line = p;
        while (*p != '\0' && *p != '\n') {
            p++;
        }
        /* A line is the bytes from `line` up to (not including) the NUL or
         * newline at p. */
        {
            jc_size linelen = (jc_size)(p - line);
            jc_size i = 0;
            /* Skip leading blanks ([[:space:]]* = spaces and tabs here). */
            while (i < linelen && (line[i] == ' ' || line[i] == '\t')) {
                i++;
            }
            if (linelen - i >= 8 && strncmp(line + i, "worktree", 8) == 0) {
                i += 8;
                while (i < linelen && (line[i] == ' ' || line[i] == '\t')) {
                    i++;
                }
                if (i < linelen && line[i] == '=') {
                    i++;
                    while (i < linelen && (line[i] == ' ' || line[i] == '\t')) {
                        i++;
                    }
                    /* The value runs to the end of the line. */
                    vlen = linelen - i;
                    val = (char *)jc_arena_calloc(a, vlen + 1);
                    if (val != NULL) {
                        if (vlen > 0) {
                            memcpy(val, line + i, vlen);
                        }
                        val[vlen] = '\0';
                        return val;
                    }
                }
            }
        }
        if (*p == '\0') {
            break;
        }
        p++;   /* skip the newline */
    }
    return NULL;
}

/* The checkpoints loop (the script's `for s in $D/home/.jichi.d/
 * checkpoints/STAR/`): for each store whose config's `worktree =` line is
 * BYTE-EXACTLY the team's workdir, fetch its refs/jichi/discarded, star
 * into refs/kept/<k>, star. A store whose worktree is NOT the team's is
 * skipped, not errored (the 2026-10-18 incident: a lead's scratch-probe
 * store with a worktree that exists only in its own container). */
static void
fetch_kept_all(const char *mirror, const char *checkpoints,
               const char *team_path, const char *e_global,
               const char *e_system, struct jc_arena *a)
{
    DIR *d;
    struct dirent *e;
    d = opendir(checkpoints);
    if (d == NULL) {
        return;   /* no checkpoints: nothing kept, nothing to say */
    }
    for (e = readdir(d); e != NULL; e = readdir(d)) {
        const char *k = e->d_name;
        char store[PATH_CAP];
        char store_cfg[PATH_CAP];
        char *wt;
        if (strcmp(k, ".") == 0 || strcmp(k, "..") == 0) {
            continue;
        }
        jc_snprintf(store, sizeof store, "%s/%s", checkpoints, k);
        if (!jc_is_dir(store)) {
            continue;
        }
        jc_snprintf(store_cfg, sizeof store_cfg, "%s/config", store);
        if (!jc_file_exists(store_cfg)) {
            continue;
        }
        wt = checkpoint_worktree(store_cfg, a);
        if (wt == NULL || team_path == NULL ||
            strcmp(wt, team_path) != 0) {
            /* Not the team's workdir: skipped, not errored (the
             * 2026-10-18 incident). */
            continue;
        }
        fetch_kept(mirror, store, k, e_global, e_system);
    }
    closedir(d);
}

/* Two empty files the harness owns, in the harness's dir, for
 * GIT_CONFIG_GLOBAL / GIT_CONFIG_SYSTEM (the note's behaviour 4). The
 * g_out/s_out buffers receive the `GIT_CONFIG_GLOBAL=/…` and
 * `GIT_CONFIG_SYSTEM=/…` env-slot strings (jc_spawn_build_envp wants
 * "KEY=VALUE"). Created empty, overwritten empty on every run. */
static int
make_empty_env_files(const char *base, struct jc_arena *a,
                     char *g_out, size_t g_cap, char *s_out, size_t s_cap)
{
    char gpath[PATH_CAP];
    char spath[PATH_CAP];
    const char zero[] = "";
    (void)a;
    if (jc_snprintf(gpath, sizeof gpath, "%s/.harness-empty-global", base)
        >= (int)sizeof gpath) {
        return 0;
    }
    if (jc_snprintf(spath, sizeof spath, "%s/.harness-empty-system", base)
        >= (int)sizeof spath) {
        return 0;
    }
    if (jc_write_file(gpath, zero, 0) != JC_OK) {
        return 0;
    }
    if (jc_write_file(spath, zero, 0) != JC_OK) {
        return 0;
    }
    if (jc_snprintf(g_out, g_cap, "GIT_CONFIG_GLOBAL=%s", gpath)
        >= (int)g_cap) {
        return 0;
    }
    if (jc_snprintf(s_out, s_cap, "GIT_CONFIG_SYSTEM=%s", spath)
        >= (int)s_cap) {
        return 0;
    }
    return 1;
}

int
jc_harness_mirror_fetch_run(const char *config_path,
                            const char *mirror, struct jc_arena *a)
{
    struct jc_harness_config cfg;
    char *e_global;
    char *e_system;
    char team[PATH_CAP];
    char checkpoints[PATH_CAP];
    int dial;
    int rc;

    if (mirror == NULL || mirror[0] == '\0') {
        refuse("needs the mirror directory: "
               "jichi-harness mirror fetch --config <f> <mirror-dir>");
        return 2;
    }
    rc = load_cfg(config_path, a, &cfg);
    if (rc != 0) {
        return rc;
    }
    /* M1287: the dial. A word the fetch does not know is a refusal BEFORE
     * anything runs (exit 2, no fetch), the push's dials' idiom: a
     * misspelt "refuse" is never read as off. With the dial on, the judge
     * needs the ledger's inputs, as the push's identity check does (T2):
     * an absent address or models is a refusal (exit 2, no fetch). With
     * the dial off (the default; absent or "off") nothing below differs
     * from today: the fetch's command line is byte-for-byte today's. */
    dial = mid_dial(cfg.host_mirror_identity);
    if (dial < 0) {
        refuse("the config's host.mirrorIdentity takes off, warn or "
               "refuse; \"%s\" is none of them (a word that is not known "
               "is never read as off); no fetch is run",
               cfg.host_mirror_identity);
        return 2;
    }
    if (dial != MID_OFF) {
        if (cfg.host_ledger_address == NULL ||
            cfg.host_ledger_address[0] == '\0') {
            refuse("the identity check is on (host.mirrorIdentity) and the "
                   "config has no host.ledgerAddress, the address every "
                   "commit must carry; no fetch is run");
            return 2;
        }
        if (cfg.host_ledger_models == NULL ||
            cfg.host_ledger_models[0] == '\0') {
            refuse("the identity check is on (host.mirrorIdentity) and the "
                   "config has no host.ledgerModels, the list of model-id "
                   "prefixes a commit's Jichi-Model may begin with "
                   "(for example [\"jlu/\"]); no fetch is run");
            return 2;
        }
    }
    /* The note (B5) goes out through jc_harness_notify_push with THIS
     * fetch's config_path; the file-static the note helper reads. */
    g_mid_config_path = config_path;
    if (!jc_is_dir(mirror)) {
        refuse("the mirror directory does not exist or is not a directory: "
               "%s", mirror);
        return 2;
    }
    /* The precheck: all five checks, git-free, BEFORE any git call in the
     * mirror. A failure is exit 2 naming the check, and no fetch happens. */
    rc = precheck(mirror, cfg.dir, a);
    if (rc != 0) {
        return rc;
    }
    if (cfg.dir == NULL || cfg.dir[0] == '\0') {
        refuse("the config has no `dir`, so the harness's state (the team "
               "clone, the checkpoints, the empty GIT_CONFIG files) cannot "
               "be located");
        return 2;
    }
    /* The empty env files (behaviour 4), in the harness's dir -- NOT in the
     * mirror (the precheck just verified the mirror is the harness's; a
     * fetch must not add files to it, and the fetch does not happen until
     * after the precheck). */
    e_global = (char *)jc_arena_calloc(a, PATH_CAP);
    e_system = (char *)jc_arena_calloc(a, PATH_CAP);
    if (e_global == NULL || e_system == NULL) {
        refuse("out of memory");
        return 1;
    }
    if (!make_empty_env_files(cfg.dir, a, e_global, PATH_CAP,
                              e_system, PATH_CAP)) {
        refuse("could not create the empty GIT_CONFIG_GLOBAL/SYSTEM files "
               "in the harness's dir %s", cfg.dir);
        return 1;
    }
    /* The team's clone (the fetch source). */
    if (jc_snprintf(team, sizeof team, "%s/team", cfg.dir)
        >= (int)sizeof team) {
        refuse("the config's dir is too long to build the team path");
        return 2;
    }
    /* The kept-attempt loop path is built unconditionally, BEFORE the team
     * fetch: it is NOT gated on the team fetch succeeding (the note's
     * 'Exit classes': mirror.sh's `|| log` never stops the checkpoint loop,
     * so a team-branches TRANSPORT failure still runs the kept-attempt
     * fetches; the team fetch's rc is the command's final exit code,
     * returned last). */
    if (jc_snprintf(checkpoints, sizeof checkpoints,
                    "%s/home/.jichi.d/checkpoints", cfg.dir)
        >= (int)sizeof checkpoints) {
        refuse("the config's dir is too long to build the checkpoints path");
        return 2;
    }
    /* The team-branches fetch (exit 1 on a transport failure, exit 0 on a
     * tolerated non-FF). The precheck (exit 2, no fetch) already ran above;
     * this rc is remembered and returned at the END, after the kept loop.
     * M1287: with the dial on, main is fetched FORCED into the quarantine
     * ref (B1) and the identity check runs after it (B2-B5); with it off
     * the call is today's fetch, byte for byte. */
    rc = fetch_team_branches(mirror, team,
                             cfg.drive_branch_prefix,
                             (dial != MID_OFF), e_global, e_system, a);
    if (rc == 0 && dial != MID_OFF) {
        rc = mid_fetch(mirror, cfg.drive_branch_prefix, cfg.dir, &cfg, dial,
                       e_global, e_system, a);
    }
    /* The kept-attempt loop (report lines, not fatal). ALWAYS runs, even when
     * the team fetch failed at the transport (rc==1): that is the script's
     * order, and the port keeps it. */
    if (checkpoints[0] != '\0' && jc_is_dir(checkpoints)) {
        fetch_kept_all(mirror, checkpoints, team, e_global, e_system, a);
    }
    if (rc != 0) {
        /* The team fetch failed (transport); the kept attempts were still
         * attempted. The command's final exit code is the team fetch's rc. */
        say("the team's branches failed to fetch but the kept attempts were "
            "still attempted (final exit %d)", rc);
        return rc;
    }
    say("done");
    return 0;
}

int
jc_harness_mirror_head_run(const char *config_path,
                           const char *mirror, struct jc_arena *a)
{
    struct jc_harness_config cfg;
    char e_global[PATH_CAP];
    char e_system[PATH_CAP];
    char ref[512];
    const char *argv[4];
    struct jc_sb out;
    char *head;
    int rc;
    int i = 0;

    if (mirror == NULL || mirror[0] == '\0') {
        refuse("needs the mirror directory: "
               "jichi-harness mirror head --config <f> <mirror-dir>");
        return 2;
    }
    rc = load_cfg(config_path, a, &cfg);
    if (rc != 0) {
        return rc;
    }
    if (!jc_is_dir(mirror)) {
        refuse("the mirror directory does not exist or is not a directory: "
               "%s", mirror);
        return 2;
    }
    if (cfg.dir == NULL || cfg.dir[0] == '\0') {
        refuse("the config has no `dir`, so the empty GIT_CONFIG files "
               "cannot be located");
        return 2;
    }
    if (!make_empty_env_files(cfg.dir, a, e_global, sizeof e_global,
                              e_system, sizeof e_system)) {
        refuse("could not create the empty GIT_CONFIG_GLOBAL/SYSTEM files "
               "in the harness's dir %s", cfg.dir);
        return 1;
    }
    jc_snprintf(ref, sizeof ref, "refs/heads/%s/main",
                cfg.drive_branch_prefix);
    argv[i++] = (char *)"rev-parse";
    argv[i++] = (char *)"--short";
    argv[i++] = (char *)ref;
    argv[i] = NULL;
    jc_sb_init(&out);
    rc = git_m2(&out, mirror, e_global, e_system, argv, 3);
    head = (rc == 0) ? first_line(&out, a) : NULL;
    if (head != NULL) {
        fputs(head, stdout);
        fputc('\n', stdout);
        fflush(stdout);
    }
    /* mirror_head (the script): an unresolvable ref is the EMPTY string,
     * not an error -- the output is on stdout, stderr is discarded (the
     * script's 2>/dev/null), and the command exits 0. */
    jc_sb_free(&out);
    return 0;
}
