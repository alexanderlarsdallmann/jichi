/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* M1264 fixture (a): the DIRECT shape with its NULL missing.
 * A fixed-size argv filled to the last but ONE slot and handed to a
 * NULL-terminated spawn; nothing writes argv[3]. The M1059 class (SV:0255),
 * planted so C3 can prove the scanner names it. Not compiled, never built. */
int direct_no_null(const char *cmd)
{
    char *argv[4];
    int rc;
    argv[0] = (char *)"sh";
    argv[1] = (char *)"-c";
    argv[2] = (char *)cmd;
    /* argv[3] = NULL is missing: the spawn reads one uninitialised slot. */
    rc = spawn_capture(argv, 600);
    return rc;
}
