/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* M1264 fixture (b): the COUNTER-NULL shape whose fill runs to the LAST slot
 * and never writes the terminator. The loop stops at k == 3, so argv[3] is
 * never assigned; the spawn then reads it uninitialised. Planted for C3.
 * Not compiled, never built. */
int counter_no_null(const char *a, const char *b, const char *c)
{
    char *argv[4];
    int k = 0;
    argv[k++] = (char *)"sh";
    argv[k++] = (char *)"-c";
    argv[k++] = (char *)a;
    /* the fill stops here: argv[k] = NULL was never written. */
    return spawn_capture(argv, 600);
}
