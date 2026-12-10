/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_path.c - workspace path canonicalization + containment (M24).
 *
 * jc_path_under_root is pure (no syscalls) and unit-tested. jc_path_resolve and
 * jc_path_in_root wrap realpath(); they live in this POSIX-compiled TU.
 *
 * realpath() is an XSI extension; glibc only declares it when an XOPEN/2K8
 * feature-test macro is set (the build-wide -D_POSIX_C_SOURCE=200112L is not
 * enough). Request it here, before any system header is pulled in. */
#ifndef _XOPEN_SOURCE
#define _XOPEN_SOURCE 600
#endif

#include "jc_path.h"
#include "jc_snprintf.h"

#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef PATH_MAX
#define PATH_MAX 4096
#endif

#if PATH_MAX > JC_PATH_MAX
#define JC_RESOLVE_BUF PATH_MAX
#else
#define JC_RESOLVE_BUF JC_PATH_MAX
#endif

int jc_path_under_root(const char *root, const char *path)
{
    size_t rlen;

    if (root == NULL || path == NULL || root[0] == '\0') {
        return 0;
    }
    rlen = strlen(root);
    /* Treat a trailing slash on root as not significant ("/work/" == "/work"). */
    while (rlen > 1 && root[rlen - 1] == '/') {
        rlen--;
    }
    if (strncmp(path, root, rlen) != 0) {
        return 0;
    }
    /* Exact match, or the next char is a separator (so "/work" does not match
     * "/workother" but does match "/work" and "/work/sub"). */
    if (path[rlen] == '\0') {
        return 1;
    }
    if (path[rlen] == '/') {
        return 1;
    }
    /* root was "/" (rlen collapses to 1): anything absolute is contained. */
    if (rlen == 1 && root[0] == '/') {
        return 1;
    }
    return 0;
}

jc_status jc_path_normalize(const char *cwd, const char *path,
                            char *out, jc_size cap)
{
    jc_size o = 0;
    const char *p;

    if (path == NULL || path[0] == '\0' || out == NULL || cap == 0) {
        return JC_ERR_INVALID;
    }
    /* Refuse ".." rather than collapse it -- see the header. A false identity
     * match makes the dedup elide a read that was NOT superseded, which loses
     * information; refusing costs only a missed dedup. */
    for (p = path; *p != '\0'; p++) {
        if (p[0] == '.' && p[1] == '.' &&
            (p == path || p[-1] == '/') &&
            (p[2] == '\0' || p[2] == '/')) {
            return JC_ERR_INVALID;
        }
    }

    if (path[0] == '/') {
        out[o++] = '/';
    } else {
        /* A relative path is interpreted against `cwd`, as the tools do. `cwd`
         * is assumed absolute (jc_app canonicalizes it at startup). */
        jc_size clen;
        if (cwd == NULL || cwd[0] != '/') {
            return JC_ERR_INVALID;
        }
        clen = (jc_size)strlen(cwd);
        while (clen > 1 && cwd[clen - 1] == '/') {
            clen--;
        }
        if (clen + 2 > cap) {
            return JC_ERR_TOOBIG;
        }
        memcpy(out, cwd, clen);
        o = clen;
        if (out[o - 1] != '/') {
            out[o++] = '/';
        }
    }

    /* Copy the remaining components, dropping empties ("//") and "." segments. */
    p = path;
    while (*p != '\0') {
        const char *seg;
        jc_size slen;
        while (*p == '/') {
            p++;
        }
        if (*p == '\0') {
            break;
        }
        seg = p;
        while (*p != '\0' && *p != '/') {
            p++;
        }
        slen = (jc_size)(p - seg);
        if (slen == 1 && seg[0] == '.') {
            continue;
        }
        if (o > 0 && out[o - 1] != '/') {
            if (o + 1 >= cap) {
                return JC_ERR_TOOBIG;
            }
            out[o++] = '/';
        }
        if (o + slen + 1 > cap) {
            return JC_ERR_TOOBIG;
        }
        memcpy(out + o, seg, slen);
        o += slen;
    }
    /* Drop the trailing separator left by a path that reduced to a directory
     * ("/foo/" -> "/foo"), but keep a bare root ("/"). */
    while (o > 1 && out[o - 1] == '/') {
        o--;
    }
    out[o] = '\0';
    return JC_OK;
}

/* M607: the most symlink hops a not-yet-existing leaf may take before the
 * resolver gives up (fail closed). Linux's own MAXSYMLINKS is 40; a legitimate
 * write target is one or two hops away, so the bound is generous and the
 * pathological case (a link to itself) stops in bounded time. */
#define JC_RESOLVE_MAX_HOPS 40

/* out = base + suffix, where suffix is "" or "/a/b" (M727). */
static jc_status resolve_join(const char *base, const char *suffix,
                              char *out, jc_size cap)
{
    size_t bl = strlen(base);
    size_t sl = strlen(suffix);

    if (sl > 0 && bl > 0 && base[bl - 1] == '/') {
        suffix++; /* the ancestor was "/": one separator, not two */
        sl--;
    }
    if (bl + sl + 1 > cap) {
        return JC_ERR_TOOBIG;
    }
    memcpy(out, base, bl);
    memcpy(out + bl, suffix, sl + 1);
    return JC_OK;
}

/* M727: a LOOP, one hop per pass, in one stack frame. Until M727 each hop was
 * a recursive call whose frame of path buffers was ~16.5 KB (16,564 bytes on
 * m68k), so a symlink cycle took ~700 KB of stack to reach the bound. Nothing
 * under Linux's 8 MB and more than FreeMiNT's fixed 512 KB, where the stack
 * does not grow and the heap lies past its end: the suite's `loop -> loop`
 * case was a bus error in the guest (docs/plans/2026-09-freemint-aranym.md
 * section 10), and `make ci` now runs the curl-free suite under that stack.
 * A pass either answers, or replaces `cur` with the next path to resolve; a
 * missing tail found on the way is kept in `suffix` and appended to the
 * answer, exactly as the recursion appended it on the way back. */
jc_status jc_path_resolve(const char *path, char *out, jc_size cap)
{
    char cur[JC_RESOLVE_BUF];      /* the path this hop resolves */
    char resolved[JC_RESOLVE_BUF]; /* realpath()'s answer */
    char aux[JC_RESOLVE_BUF];      /* a link's target, or the ancestor */
    char suffix[JC_RESOLVE_BUF];   /* the missing tail so far: "" or "/a/b" */
    size_t len;
    int hop;

    if (path == NULL || path[0] == '\0' || out == NULL || cap == 0) {
        return JC_ERR_INVALID;
    }
    len = strlen(path);
    if (len + 1 > sizeof(cur)) {
        return JC_ERR_TOOBIG;
    }
    memcpy(cur, path, len + 1);
    suffix[0] = '\0';

    for (hop = 0; hop <= JC_RESOLVE_MAX_HOPS; hop++) {
        struct stat st;
        char *slash;
        const char *tail;
        size_t tlen;
        size_t slen;

        /* Fast path: the target already exists. */
        if (realpath(cur, resolved) != NULL) {
            return resolve_join(resolved, suffix, out, cap);
        }

        /* The path does not exist yet (typical write target): canonicalize
         * the parent directory, then re-append the final component. This
         * still resolves any symlink in the parent chain. Strip trailing
         * slashes so the basename is meaningful. */
        len = strlen(cur);
        while (len > 1 && cur[len - 1] == '/') {
            cur[--len] = '\0';
        }

        /* M607: a leaf that EXISTS as a symlink to something that does not
         * exist yet is not "a path that does not exist yet" -- it is a
         * redirection, and realpath() failing on it is exactly why the parent
         * branch below used to re-append the leaf verbatim and call the result
         * inside the workspace. fopen("wb") then FOLLOWED the link and created
         * its target wherever it pointed. Measured: a workspace file
         * `notes.md -> /elsewhere/escaped.txt` (target absent) passed the fence
         * under --auto and the file appeared in /elsewhere
         * (tests/smoke/pathfence_dangling.sh). A link to an EXISTING outside
         * target was always caught, because realpath() resolves it -- which is
         * why every existing test planted an existing target.
         *
         * So: if the leaf is a symlink, resolve its TARGET instead (absolute as
         * given; relative against the link's own directory), as the next hop,
         * bounded. A readlink failure fails closed: the fence denies what the
         * resolver cannot name. */
        if (lstat(cur, &st) == 0 && S_ISLNK(st.st_mode)) {
            ssize_t tl = readlink(cur, aux, sizeof(aux) - 1);
            if (tl <= 0) {
                return JC_ERR_NOTFOUND;
            }
            aux[tl] = '\0';
            slash = strrchr(cur, '/');
            if (aux[0] == '/' || slash == NULL) {
                memcpy(cur, aux, (size_t)tl + 1);
            } else {
                /* Relative: join against the link's directory, which is cur
                 * up to and including its last slash ("/" for a link in /). */
                size_t dlen = (size_t)(slash - cur) + 1;
                if (dlen + (size_t)tl + 1 > sizeof(cur)) {
                    return JC_ERR_TOOBIG;
                }
                memcpy(cur + dlen, aux, (size_t)tl + 1);
            }
            continue;
        }

        /* The target does not exist and is not a symlink. Until M638 this
         * branch split ONE component off ("parent/leaf"), canonicalized the
         * parent and re-appended the leaf -- so a write into a directory that
         * did not exist yet returned JC_ERR_NOTFOUND, jc_app_path_denied read
         * the failure as "outside", and write_file answered "refused by safety
         * fence (path outside workspace)" for `tests/bench/refute_ab/refute_ab.py`
         * in a workspace that had no tests/bench/refute_ab yet (the
         * footer-in-anger note, 2026-09-17: the model then built the file by
         * fifty shell appends, which the fence could not see at all).
         * write_file's own ensure_parent() already does mkdir -p, so the fence
         * was refusing what the tool would have done.
         *
         * M638: walk UP to the deepest ancestor that exists (lstat, so a
         * dangling symlink counts as existing and is then resolved THROUGH its
         * target on the next hop), canonicalize it, and re-append the missing
         * tail. The tail is re-appended VERBATIM, which is only sound if the
         * kernel would walk it the same way: a `.` or `..` component in a path
         * that does not exist yet would be judged here as a name and walked
         * there as a step, so any such tail fails closed. A tail cannot contain
         * a symlink, because none of it exists. */
        memcpy(aux, cur, len + 1);
        for (;;) {
            slash = strrchr(aux, '/');
            if (slash == NULL) {
                /* Relative, nothing existing in it: the ancestor is the cwd. */
                aux[0] = '.';
                aux[1] = '\0';
                tail = cur;
                break;
            }
            if (slash == aux) {
                /* Down to "/x": the ancestor is the root directory. */
                aux[1] = '\0';
                tail = cur + 1;
                break;
            }
            *slash = '\0';
            if (lstat(aux, &st) == 0) {
                tail = cur + (size_t)(slash - aux) + 1;
                break;
            }
        }

        /* Refuse a tail with an empty, `.` or `..` component. */
        {
            const char *c = tail;
            for (;;) {
                const char *e = strchr(c, '/');
                size_t cl = (e != NULL) ? (size_t)(e - c) : strlen(c);
                if (cl == 0 || (cl == 1 && c[0] == '.') ||
                    (cl == 2 && c[0] == '.' && c[1] == '.')) {
                    return JC_ERR_NOTFOUND;
                }
                if (e == NULL) {
                    break;
                }
                c = e + 1;
            }
        }

        /* suffix = "/" + tail + suffix */
        tlen = strlen(tail);
        slen = strlen(suffix);
        if (1 + tlen + slen + 1 > sizeof(suffix)) {
            return JC_ERR_TOOBIG;
        }
        memmove(suffix + 1 + tlen, suffix, slen + 1);
        suffix[0] = '/';
        memcpy(suffix + 1, tail, tlen);

        /* The ancestor exists: realpath() it, or -- if it is itself a dangling
         * link, or otherwise resists realpath() -- make it the next hop, and
         * name it the way any existing path is named. */
        if (realpath(aux, resolved) != NULL) {
            return resolve_join(resolved, suffix, out, cap);
        }
        memcpy(cur, aux, strlen(aux) + 1);
    }
    return JC_ERR_NOTFOUND; /* a symlink cycle, or a hostile chain */
}

int jc_path_in_root(const char *root, const char *path)
{
    char resolved[JC_PATH_MAX];

    if (jc_path_resolve(path, resolved, sizeof(resolved)) != JC_OK) {
        return 0; /* fail closed */
    }
    return jc_path_under_root(root, resolved);
}

/* D-15: check that a .jichi/ path points to a regular file, not a symlink.
 * The helper does NOT do realpath: the caller must ensure the path is built
 * from app->root so that under-rootness is guaranteed by construction.
 * Returns:
 *   JC_OK if the directory part is absent or a real directory and the leaf
 *   is absent (the write case), a regular file, or -- for a directory check
 *   -- the real .jichi directory itself
 *   JC_ERR_DENIED if the directory part exists and is a symlink
 *   JC_ERR_INVALID if the directory part exists but is not a directory, or
 *   if the leaf exists and is a symlink or non-regular (FIFO, device, ...) */
jc_status jc_state_file_check(const char *root, const char *path)
{
    char dir[JC_PATH_MAX];
    const char *last_slash;
    struct stat st;
    (void)root;  /* unused: under-rootness is guaranteed by construction */

    if (path == NULL || path[0] == '\0') {
        return JC_ERR_INVALID;
    }

    /* Extract the directory part of the path (everything before the last '/'). */
    last_slash = strrchr(path, '/');
    if (last_slash == NULL) {
        return JC_ERR_INVALID;
    }

    /* Build the directory path. */
    if ((size_t)(last_slash - path + 1) > sizeof(dir) - 1) {
        return JC_ERR_TOOBIG;
    }
    memcpy(dir, path, last_slash - path);
    dir[last_slash - path] = '\0';

    /* Check that the directory is not a symlink and is a regular directory. */
    if (lstat(dir, &st) != 0) {
        /* Directory does not exist: this is fine for the write case. */
        return JC_OK;
    }
    if (S_ISLNK(st.st_mode)) {
        return JC_ERR_DENIED; /* directory is a symlink */
    }
    if (!S_ISDIR(st.st_mode)) {
        return JC_ERR_INVALID; /* directory is not a directory */
    }

    /* Check the leaf. */
    if (lstat(path, &st) != 0) {
        /* Path does not exist: this is fine for the write case. */
        return JC_OK;
    }
    if (S_ISLNK(st.st_mode)) {
        return JC_ERR_INVALID; /* symlink (either directory or file) */
    }
    /* Allow directories (for .jichi/ check) or regular files (for state files). */
    if (S_ISDIR(st.st_mode) || S_ISREG(st.st_mode)) {
        return JC_OK;
    }
    /* FIFO, device, socket, etc. - not allowed. */
    return JC_ERR_INVALID;
}

/* One candidate of jc_path_from_argv0: a regular file with an execute bit
 * that this process may execute, canonicalized. JC_ERR_NOTFOUND for anything
 * else, so the PATH walk goes on to the next entry, as a shell's command
 * search does. The mode bits are asked as well as access(X_OK): POSIX lets
 * access() say yes to a privileged process for a file with no execute bit at
 * all, which no shell would run (threadwork's question, 2026-11-25). */
int jc_path_mode_runnable(unsigned long st_mode)
{
    mode_t m = (mode_t)st_mode;

    return S_ISREG(m) && (m & (S_IXUSR | S_IXGRP | S_IXOTH)) != 0;
}

static jc_status argv0_candidate(const char *cand, char *out, jc_size cap)
{
    char resolved[JC_RESOLVE_BUF];
    struct stat st;
    size_t len;

    if (stat(cand, &st) != 0 ||
        !jc_path_mode_runnable((unsigned long)st.st_mode) ||
        access(cand, X_OK) != 0) {
        return JC_ERR_NOTFOUND;
    }
    if (realpath(cand, resolved) == NULL) {
        return JC_ERR_NOTFOUND;
    }
    len = strlen(resolved);
    if (len + 1 > cap) {
        return JC_ERR_TOOBIG;
    }
    memcpy(out, resolved, len + 1);
    return JC_OK;
}

jc_status jc_path_from_argv0(const char *argv0, const char *path_env,
                             char *out, jc_size cap)
{
    char cand[JC_RESOLVE_BUF];
    const char *p;

    if (argv0 == NULL || argv0[0] == '\0' || out == NULL || cap == 0) {
        return JC_ERR_INVALID;
    }
    if (strchr(argv0, '/') != NULL) {
        return argv0_candidate(argv0, out, cap);
    }
    if (path_env == NULL) {
        return JC_ERR_NOTFOUND;
    }
    p = path_env;
    for (;;) {
        const char *end = strchr(p, ':');
        size_t dlen = (end != NULL) ? (size_t)(end - p) : strlen(p);
        int n;

        if (dlen == 0) {
            /* An empty entry is the current directory (POSIX's PATH). */
            n = jc_snprintf(cand, sizeof(cand), "./%s", argv0);
        } else {
            n = jc_snprintf(cand, sizeof(cand), "%.*s/%s", (int)dlen, p,
                            argv0);
        }
        if (n > 0 && (size_t)n < sizeof(cand)) {
            jc_status s = argv0_candidate(cand, out, cap);
            if (s != JC_ERR_NOTFOUND) {
                return s; /* found: JC_OK, or JC_ERR_TOOBIG for this file */
            }
        }
        if (end == NULL) {
            break;
        }
        p = end + 1;
    }
    return JC_ERR_NOTFOUND;
}

/* jc_self_exe and its seam: see jc_path.h. */
static char g_self_exe_argv0[JC_PATH_MAX]; /* empty: init not called, or argv[0] did not resolve */

void jc_self_exe_init(const char *argv0)
{
    const char *path_env = getenv("PATH");

    g_self_exe_argv0[0] = '\0';
    if (argv0 == NULL || argv0[0] == '\0') {
        return;
    }
    if (jc_path_from_argv0(argv0, path_env, g_self_exe_argv0,
                           sizeof g_self_exe_argv0) != JC_OK) {
        g_self_exe_argv0[0] = '\0';
    }
}

jc_status jc_self_exe_from(const char *const *links, int nlinks,
                           char *out, jc_size cap)
{
    int i;
    ssize_t n;
    jc_size len;

    if (out == NULL || cap == 0) {
        return JC_ERR_INVALID;
    }
    for (i = 0; i < nlinks; i++) {
        if (links[i] == NULL) {
            continue;
        }
        n = readlink(links[i], out, cap - 1);
        if (n > 0 && (jc_size)n < cap - 1) {
            out[n] = '\0';
            return JC_OK;
        }
    }
    len = (jc_size)strlen(g_self_exe_argv0);
    if (len == 0) {
        return JC_ERR_NOTFOUND;
    }
    if (len >= cap) {
        return JC_ERR_INVALID;
    }
    memcpy(out, g_self_exe_argv0, len + 1);
    return JC_OK;
}

jc_status jc_self_exe(char *out, jc_size cap)
{
    static const char *const links[2] = {
        "/proc/self/exe",         /* Linux; NetBSD's procfs */
        "/proc/self/path/a.out"   /* illumos */
    };

    return jc_self_exe_from(links, 2, out, cap);
}
