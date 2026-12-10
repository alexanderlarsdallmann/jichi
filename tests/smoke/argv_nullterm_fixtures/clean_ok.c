/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* M1264 fixture (d): the CLEAN shapes. Every array is terminated by its
 * convention (literal slot, counter slot, countspec handoff) -- the scanner
 * must report NOTHING here. The negative arm of C3: a scanner that fires on
 * this file has a false positive, not a population finding.
 * Not compiled, never built. */
int clean_ok(const char *cmd)
{
    char *argv[4];
    char *argv2[3];
    char *argv3[4];
    int k = 0;
    argv[0] = (char *)"sh";
    argv[1] = (char *)"-c";
    argv[2] = (char *)cmd;
    argv[3] = NULL;             /* literal last slot */
    spawn_capture(argv, 600);
    argv2[k++] = (char *)"sh";
    argv2[k++] = (char *)"-c";
    argv2[k] = NULL;            /* counter terminator */
    spawn_capture(argv2, 600);
    argv3[0] = (char *)cmd;
    argv3[1] = (char *)"-c";
    argv3[2] = (char *)"true";
    /* countspec handoff: M = 3 <= N = 4; the helper appends its own NULL. */
    return backlog_git((char *)"git", NULL, 0, NULL, 0, argv3, 3, NULL);
}
