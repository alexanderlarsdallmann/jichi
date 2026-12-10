/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_hp_parkunits.c - the `park units` subcommand body (M1229, D9, batch H13):
 * the park verb's systemd unit files, generated not hand-written (the push
 * units idiom, M1147 B4; one owner per file, so this file carries its own
 * self-path / refuse / say helpers, file-local).
 *
 * Prints `jhp-park.service` and `jhp-park.path` with THIS drive's names (the
 * jhp- prefix, this drive's drive dir), a GENERATED marker (do not edit by
 * hand -- regenerate), and a service `ExecStart` that names the PARK COMMAND
 * (`<argv0> park --config <cfg> --interval 60` -- the harness's own path,
 * jc_self_exe), not a script path. The path unit's
 * PathExistsGlob is the drive's STOP file (`<dir>/STOP`), the same file the
 * loop checks at the top of every slice.
 *
 * Default: print both units to stdout. `-o <dir>` (the dispatch's
 * park_out_dir): write the two files under the dir (exactly those two) and
 * print one confirmation line. */

#include "jc_hp_parkunits.h"   /* M1229 (D9, H13): park units */
#include "jc_harness_config.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <unistd.h>   /* getcwd */

#include "jc_platform.h"  /* jc_status, jc_write_file */
#include "jc_path.h"      /* jc_self_exe: the harness's own path */
#include "jc_snprintf.h"  /* jc_snprintf, never sprintf */
#include "jc_mem.h"       /* struct jc_arena */

/* Paths hang off the config path; give the joins room, the same bound
 * jc_hp_units.c's PATH_CAP uses for the mirror joins. */
#define PATH_CAP 4352
/* A generated unit file never exceeds this (the reference's are ~1 KB; the
 * harness path / config path add at most PATH_CAP each). */
#define UNITS_TEXT_CAP 16384

/* The `park units` refusal helper: the units command is host-side by
 * construction, so a config with no usable `dir` is a USAGE refusal
 * (exit 2) naming `no drive dir`. */
static int
parkunits_refuse_dir(const struct jc_harness_config *cfg)
{
    if (cfg->has_dir == 0 || cfg->dir == NULL || cfg->dir[0] == '\0') {
        fprintf(stderr, "jichi-harness: park units: no drive dir in the "
                "config -- the park units are host-side by construction; "
                "a config that names no dir must not guess one (the "
                "drive dir is required by most verbs; the config loader "
                "already refuses configs without it)\n");
        return 2;
    }
    return 0;
}

static void
parkunits_refuse_line(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "jichi-harness: park units: ");
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
    fflush(stderr);
}

static void
parkunits_say_line(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fputs("park units: ", stdout);
    vfprintf(stdout, fmt, ap);
    fputc('\n', stdout);
    va_end(ap);
    fflush(stdout);
}

/* TW24 F21: the two values of the ExecStart line are printed VERBATIM (no
 * tokenizing or shell-quoting), so each must already be a word systemd reads
 * as itself. systemd splits a command line at white space, expands
 * %-specifiers and $-variables, and reads quotes and backslashes; a path with
 * one of those would start the command with a DIFFERENT path than the one
 * the operator named. Returns 1 when `s` is non-empty and carries none. */
static int
parkunits_exec_word_ok(const char *s)
{
    const unsigned char *p;
    if (s == NULL || s[0] == '\0') {
        return 0;
    }
    for (p = (const unsigned char *)s; *p != '\0'; p++) {
        if (*p <= ' ' || *p == 0x7f || *p == '%' || *p == '$' ||
            *p == '"' || *p == '\'' || *p == '\\') {
            return 0;
        }
    }
    return 1;
}

/* TW24 F21: the config path as the UNIT must name it. A systemd user unit
 * starts in the user's home directory and this unit sets no
 * WorkingDirectory, so a path typed relative to where the operator stood
 * would be looked up in the home directory at every start. A relative path
 * is joined to the current directory (getcwd: the directory the path was
 * typed in); an absolute one is copied. No symlink is resolved -- the unit
 * keeps the operator's name for the file. Returns 1 on success, 0 when the
 * current directory cannot be read or the result does not fit. */
static int
parkunits_abs_config(const char *path, char *out, size_t cap)
{
    size_t dl;
    size_t pl = strlen(path);
    if (path[0] == '/') {
        if (pl + 1 > cap) {
            return 0;
        }
        memcpy(out, path, pl + 1);
        return 1;
    }
    if (getcwd(out, cap) == NULL) {
        return 0;
    }
    dl = strlen(out);
    if (dl + 1 + pl + 1 > cap) {
        return 0;
    }
    out[dl] = '/';
    memcpy(out + dl + 1, path, pl + 1);
    return 1;
}

/* The harness's own executable path for the unit's ExecStart (jc_self_exe,
 * the M1053 idiom; this file carries its own copy, one
 * owner per file). Returns 1 on success. */
static int
parkunits_self_path(char *out, size_t cap)
{
    if (jc_self_exe(out, cap) != JC_OK) {
        return 0;
    }
    return 1;
}

/* Build the jhp-park.service text into `dst`. The ExecStart line names the
 * harness's own path (jc_self_exe) and the absolute config path
 * (the park command). The service has NO [Install] section (the path unit's
 * Unit= is the link). Type=oneshot, Nice=10, After=network-online.target
 * (the idiom's values). The comment block states the already-active
 * contract: a second start is refused by park's own state (M1213 T3), not
 * armed twice. Returns 1 on success, 0 when the buffer is too small. */
static int
build_park_service(const char *harness, const char *cfg_path, char *dst, size_t cap)
{
    static const char head1[] =
        "# jhp-park.service -- GENERATED by `jichi-harness park units` "
        "(M1229, D9, batch H13, 2026-11-27); NOT hand-written: do not edit by "
        "hand -- regenerate it.\n"
        "# The service runs the park verb, armed in advance by a unit of its "
        "own. A second start is refused by park's own state contract (M1213 T3), "
        "not armed twice -- one comment line, the reference's `park watcher "
        "$P already active` (page-watch.sh:31).\n"
        "[Unit]\n";
    static const char head2[] =
        "Description=jichi harness port drive: park armed by a unit\n"
        "After=network-online.target\n"
        "\n"
        "[Service]\n"
        "Type=oneshot\n"
        "Nice=10\n"
        "ExecStart=";
    static const char exec_fmt[] =
        "%s park --config %s --interval 60\n";
    size_t off;
    int n_ex;

    if (harness == NULL || harness[0] == '\0' ||
        cfg_path == NULL || cfg_path[0] == '\0') {
        return 0;
    }

    /* Build head1 */
    if (strlen(head1) + 1 >= cap) {
        return 0;
    }
    memcpy(dst, head1, strlen(head1));
    off = strlen(head1);

    /* Build head2 */
    if (off + strlen(head2) + 1 >= cap) {
        return 0;
    }
    memcpy(dst + off, head2, strlen(head2));
    off += strlen(head2);

    /* Build ExecStart line */
    n_ex = jc_snprintf(dst + off, (int)(cap - off), exec_fmt, harness, cfg_path);
    if (n_ex < 0 || (size_t)n_ex >= cap - off) {
        return 0;
    }
    off += (size_t)n_ex;

    /* Build the trailing blank line and NUL terminator */
    dst[off] = '\0';
    return 1;
}

/* Build the jhp-park.path text into `dst`. The PathExistsGlob is the drive's
 * STOP file (`<cfg.dir>/STOP`), the same file the loop checks at the top of
 * every slice. Unit=jhp-park.service, MakeDirectory=false, WantedBy=default.target.
 * Returns 1 on success, 0 when the buffer is too small. */
static int
build_park_path(const char *dir, char *dst, size_t cap)
{
    static const char head1[] =
        "# jhp-park.path -- GENERATED by `jichi-harness park units` "
        "(M1229, D9, batch H13, 2026-11-27); NOT hand-written: do not edit by "
        "hand -- regenerate it.\n"
        "# The path unit watches the drive's STOP file. When it appears, "
        "the park service runs. MakeDirectory=false: the watcher must NOT "
        "create the directory it watches.\n"
        "[Unit]\n"
        "Description=jichi harness port drive: park path unit\n"
        "\n";
    static const char head2[] = "[Path]\n";
    static const char stop_fmt[] =
        "PathExistsGlob=%s/STOP\n";
    static const char unit_fmt[] =
        "Unit=jhp-park.service\n";
    static const char tail[] =
        "MakeDirectory=false\n"
        "\n"
        "[Install]\n"
        "WantedBy=default.target\n";
    size_t off;

    if (dir == NULL || dir[0] == '\0') {
        return 0;
    }

    /* Build head1 */
    if (strlen(head1) + 1 >= cap) {
        return 0;
    }
    memcpy(dst, head1, strlen(head1));
    off = strlen(head1);

    /* Build head2 ([Path] line) */
    if (off + strlen(head2) + 1 >= cap) {
        return 0;
    }
    memcpy(dst + off, head2, strlen(head2));
    off += strlen(head2);

    /* PathExistsGlob line */
    if (off + strlen(stop_fmt) + strlen(dir) + 1 >= cap) {
        return 0;
    }
    off += (size_t)jc_snprintf(dst + off, cap - off, stop_fmt, dir);

    /* Unit line */
    if (off + strlen(unit_fmt) + 1 >= cap) {
        return 0;
    }
    memcpy(dst + off, unit_fmt, strlen(unit_fmt));
    off += strlen(unit_fmt);

    /* tail */
    if (off + strlen(tail) + 1 >= cap) {
        return 0;
    }
    memcpy(dst + off, tail, strlen(tail));
    dst[off + strlen(tail)] = '\0';
    return 1;
}

/* `park units`: the systemd unit files, generated not hand-written. The
 * dispatch passes `--config` path and the `-o <dir>` value (NULL when absent).
 * Default: print both generated units to stdout. With `-o`: write the two files
 * under the dir (creating nothing but the files) and print a confirmation line. */
int
jc_hp_parkunits_run(const char *config_path, const char *out_dir,
                    struct jc_arena *a)
{
    struct jc_harness_config cfg;
    char harness[PATH_CAP];
    char cfgabs[PATH_CAP];
    char svc[UNITS_TEXT_CAP];
    char path_unit[UNITS_TEXT_CAP];
    char svcpath[PATH_CAP + 32];
    char pathpath[PATH_CAP + 32];
    jc_status st;
    int rc;

    (void)a;   /* the config load uses a for its arena strings */
    if (config_path == NULL) {
        parkunits_refuse_line("needs --config <file> (the harness "
                                "configuration)");
        return 2;
    }
    st = jc_harness_config_load(config_path, &cfg, a);
    if (st != JC_OK) {
        const char *msg = jc_harness_config_error(&cfg);
        parkunits_refuse_line("%s",
            (msg != NULL) ? msg : "could not read the harness config");
        return 2;
    }
    rc = parkunits_refuse_dir(&cfg);
    if (rc != 0) {
        return rc;
    }
    if (!parkunits_self_path(harness, sizeof harness)) {
        parkunits_refuse_line("could not resolve the harness's own path "
            "(jc_self_exe failed); the unit's ExecStart cannot "
            "name the park command; refused");
        return 1;
    }
    if (!parkunits_abs_config(config_path, cfgabs, sizeof cfgabs)) {
        parkunits_refuse_line("could not make the --config path absolute (the "
            "current directory cannot be read, or the path is too long); "
            "the unit starts in the home directory, so its ExecStart must "
            "name the config by an absolute path; refused");
        return 1;
    }
    if (!parkunits_exec_word_ok(cfgabs)) {
        parkunits_refuse_line("the --config path %s cannot go into the unit's "
            "ExecStart as it is: it holds white space, %%, $, a quote or a "
            "backslash, which systemd reads specially, and the unit writer "
            "prints its values verbatim; refused (move or rename the config)",
            cfgabs);
        return 2;
    }
    if (!parkunits_exec_word_ok(harness)) {
        parkunits_refuse_line("the harness's own path %s cannot go into the "
            "unit's ExecStart as it is: it holds white space, %%, $, a quote "
            "or a backslash, which systemd reads specially; refused (install "
            "the harness under a path without them)", harness);
        return 1;
    }
    if (!build_park_service(harness, cfgabs, svc, sizeof svc)) {
        parkunits_refuse_line("could not build the jhp-park.service "
            "text (the paths are too long); refused");
        return 1;
    }
    if (!build_park_path(cfg.dir, path_unit, sizeof path_unit)) {
        parkunits_refuse_line("could not build the jhp-park.path "
            "text (the drive dir is too long); refused");
        return 1;
    }
    if (out_dir == NULL || out_dir[0] == '\0') {
        /* Default: both units to stdout, service first, path second,
         * separated by a blank line. */
        fputs(svc, stdout);
        fputc('\n', stdout);
        fputs(path_unit, stdout);
        fflush(stdout);
        return 0;
    }
    /* -o <dir>: write the two files (exactly those two, nothing else) and
     * print one confirmation line. */
    if (jc_snprintf(svcpath, sizeof svcpath, "%s/jhp-park.service",
                    out_dir) >= (int)sizeof svcpath ||
        jc_snprintf(pathpath, sizeof pathpath, "%s/jhp-park.path",
                    out_dir) >= (int)sizeof pathpath) {
        parkunits_refuse_line("the -o directory path is too long to build "
            "the unit file paths; refused");
        return 2;
    }
    if (jc_write_file(svcpath, svc, (jc_size)strlen(svc)) != JC_OK) {
        parkunits_refuse_line("could not write %s (the -o directory is not "
            "writable?); refused", svcpath);
        return 1;
    }
    if (jc_write_file(pathpath, path_unit, (jc_size)strlen(path_unit)) != JC_OK) {
        parkunits_refuse_line("could not write %s (the -o directory is not "
            "writable?); refused", pathpath);
        return 1;
    }
    parkunits_say_line("wrote the two generated units: %s and %s",
                        svcpath, pathpath);
    return 0;
}
