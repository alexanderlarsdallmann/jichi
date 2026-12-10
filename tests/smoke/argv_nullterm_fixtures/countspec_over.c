/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* M1264 fixture (c): the COUNTSPEC shape with M > N. The pinned counting
 * helper copies M elements from the caller's array, so a declared size of 4
 * with a handoff count of 5 reads one slot past the end. Planted for C3.
 * Not compiled, never built. */
int countspec_over(void)
{
    char *argv[4];
    argv[0] = (char *)"git";
    argv[1] = (char *)"-C";
    argv[2] = (char *)".";
    argv[3] = (char *)"status";
    /* M = 5 > N = 4: the helper reads argv[4], past the caller's array. */
    return backlog_git((char *)"git", NULL, 0, NULL, 0, argv, 5, NULL);
}
