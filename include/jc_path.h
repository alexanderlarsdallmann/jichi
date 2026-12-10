/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_path.h - workspace path canonicalization and containment (M24).
 *
 * The file tools follow symlinks and accept arbitrary paths. Under an
 * autonomous run (--auto) on an untrusted workspace that is a problem: a model
 * could be steered into reading/writing outside the project (e.g. via a
 * `../../etc/passwd` argument or a symlink that escapes the tree). These helpers
 * provide an opt-in containment fence: canonicalize a path with realpath(),
 * then verify the result is under a canonical workspace root.
 *
 * jc_path_under_root is a pure string-containment predicate (no filesystem
 * access), so it is unit-tested directly. jc_path_resolve / jc_path_in_root wrap
 * realpath() and so touch the filesystem.
 */
#ifndef JC_PATH_H
#define JC_PATH_H


#ifdef __cplusplus
extern "C" {
#endif
#include "jc_platform.h"

/* Maximum canonical path length handled (bytes, incl. terminator). */
#define JC_PATH_MAX 4096

/* State-file check for .jichi/ directory and files. Used for security-class
 * D-15: ensure .jichi files are not symlinks and the directory is regular.
 * Returns JC_OK if the path is valid; JC_ERR_DENIED if the directory part
 * exists and is a symlink; JC_ERR_INVALID if the directory part exists but
 * is not a directory, or if the leaf is a symlink or non-regular (FIFO,
 * device, ...). The helper does NOT check containment under root -
 * that is guaranteed by construction (the caller builds the path from app->root).
 * `path` must be the full path to a file under `<cwd>/.jichi/`.
 * The helper does NOT do realpath: the caller is responsible for ensuring the
 * root is the workspace root and that the path is built from app->root. */
jc_status jc_state_file_check(const char *root, const char *path);

/* Pure containment check: is the already-canonical `path` lexically inside the
 * already-canonical `root`? True when path == root, or path begins with
 * `root` followed by a '/' (so "/work" contains "/work/x" but NOT "/workother").
 * Both arguments must be absolute and canonical (no "." / ".." / symlinks); this
 * routine does no filesystem access. A NULL/empty root denies everything. */
int jc_path_under_root(const char *root, const char *path);

/* Lexically normalize `path` into `out` (capacity `cap`) for IDENTITY comparison:
 * a relative path is joined against `cwd` (which must be absolute), and "//" and
 * "." segments are collapsed. Pure -- no filesystem access, no symlink
 * resolution, so it is unit-testable offline and cheap enough to call in a loop.
 *
 * Returns JC_ERR_INVALID when `path` contains a ".." segment. Collapsing ".."
 * lexically is wrong across a symlink ("a/link/../b" is not "a/b"), and a caller
 * comparing two paths for identity would then treat two DISTINCT files as one.
 * For the one caller that matters -- the superseded-read dedup, whose false match
 * would elide a read that was never superseded and lose information -- a missed
 * dedup is the strictly cheaper error, so callers fall back to comparing the raw
 * strings. Use jc_path_resolve instead when true canonicalization is required
 * and the syscalls are acceptable (M192).
 */
jc_status jc_path_normalize(const char *cwd, const char *path,
                           char *out, jc_size cap);

/* Canonicalize `path` into `out` (capacity `cap`) via realpath().
 *
 * If `path` does not exist yet (the common case for a write target), the parent
 * directory is canonicalized and the final component re-appended -- this still
 * defeats a symlinked parent while allowing not-yet-created files. Returns:
 *   JC_OK           - *out holds the canonical absolute path
 *   JC_ERR_TOOBIG   - the result would not fit in `cap`
 *   JC_ERR_NOTFOUND - neither the path nor its parent directory resolves
 *   JC_ERR_INVALID  - bad arguments
 *
 * M607: a leaf that is a symlink to a not-yet-existing target resolves to the
 * TARGET (relative targets against the link's directory), through at most 40
 * hops; a cycle or an unreadable link is JC_ERR_NOTFOUND, which every caller
 * treats as "deny". Before M607 such a leaf was re-appended verbatim and a
 * write through it landed wherever the link pointed. */
jc_status jc_path_resolve(const char *path, char *out, jc_size cap);

/* Resolve `path` and report whether it lands under canonical `root`. On any
 * resolve failure the path is treated as NOT contained (fail closed). `root`
 * must already be canonical (see jc_path_resolve at startup). */
int jc_path_in_root(const char *root, const char *path);

/* The executable that `argv0` names, found the way a shell found the command,
 * into `out` (capacity `cap`) as a canonical absolute path (realpath()).
 *
 * Why it exists: a program learns its own file from the kernel where the
 * kernel says -- /proc/self/exe on Linux and NetBSD, /proc/self/path/a.out on
 * illumos -- but FreeBSD without procfs and OpenBSD have no such path, and
 * argv[0] is what is left (2026-11-25: `jichi docs` found its installed pages
 * nowhere else).
 *
 * A name with a '/' is a path, read against the CURRENT directory, so resolve
 * before anything changes it. A bare name is looked up in `path_env` (the
 * value of PATH) entry by entry; an empty entry is the current directory, as
 * POSIX defines PATH; NULL searches nothing. A candidate counts only when it is
 * a regular file with an execute bit that this process may execute (the bits
 * as well as access(): a privileged process may be told yes without one), and
 * the first one wins.
 *
 * argv[0] is what the caller wrote, not a fact about the file: use the answer
 * only where a wrong one is harmless and checked (docs_installed_dir in
 * src/main.c takes a directory only if it exists).
 *
 * Returns JC_OK; JC_ERR_INVALID for a NULL or empty argv0, a NULL out or a
 * zero cap; JC_ERR_NOTFOUND when nothing resolves; JC_ERR_TOOBIG when the
 * file is found but its canonical path does not fit `cap`. `out` is written
 * only on JC_OK. */
jc_status jc_path_from_argv0(const char *argv0, const char *path_env,
                             char *out, jc_size cap);

/* Is `st_mode` a regular file with at least one execute bit? The rule
 * jc_path_from_argv0 needs beyond access(X_OK), which POSIX lets say yes to a
 * privileged process for a file with no execute bit. Pure (a mode value in, no
 * file system), so it is tested with literal modes: an unprivileged test run
 * cannot reach the case through access() (the jc_dir_holds_private pattern). */
int jc_path_mode_runnable(unsigned long st_mode);

/* The running program's own executable path, on every platform jichi builds
 * on (2026-12-07). /proc/self/exe exists on Linux and NetBSD's procfs only;
 * FreeBSD (no procfs by default) and OpenBSD have no such link, and illumos
 * spells it /proc/self/path/a.out -- so the harness, which read only
 * /proc/self/exe in thirteen places, refused every push and land on FreeBSD
 * (the 0.16.0 pre-cut FreeBSD row). The answers, in order: readlink of
 * /proc/self/exe, readlink of /proc/self/path/a.out, then argv[0] as
 * jc_self_exe_init resolved it at startup (jc_path_from_argv0, before any
 * chdir). `jichi docs` uses the same three (main.c, 2026-11-25).
 *
 * jc_self_exe_init: call once from main() with argv[0], before any chdir.
 * jc_self_exe: writes the NUL-terminated path; JC_ERR_NOTFOUND when no answer,
 * JC_ERR_INVALID when it does not fit `cap`.
 * jc_self_exe_from: the same with the link list given, the seam the unit
 * test uses to stand for a kernel without /proc. */
void jc_self_exe_init(const char *argv0);
jc_status jc_self_exe(char *out, jc_size cap);
jc_status jc_self_exe_from(const char *const *links, int nlinks,
                           char *out, jc_size cap);

#ifdef __cplusplus
}
#endif
#endif /* JC_PATH_H */
