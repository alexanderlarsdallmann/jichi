/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
#ifndef JC_CHILDEXIT_H
#define JC_CHILDEXIT_H

/* JC_CHILD_EXIT(code): how a forked child of jichi leaves.
 *
 * A child that has done its work, or that could not exec, leaves with _exit()
 * and not exit(): exit() would run the parent's atexit handlers and flush the
 * parent's stdio buffers a second time. Every such place in src/ uses this
 * macro, so that there is ONE place that says what a leaving child does first.
 *
 * In a COVERAGE build (make COV=1, which defines JC_COV) the child first writes
 * its coverage data. gcov writes a process's data from an atexit handler, and
 * _exit() runs none, so a child that leaves with a plain _exit() leaves no
 * data, and code that only children run reads as never run. Measured on
 * 2026-11-28 over the unit suite and the whole smoke tier: 646 lines, 381 of
 * them the parallel child's own code and 30 of the 70 lines of the shell
 * fence. __gcov_dump is gcc's (and clang's) own entry point for "write it
 * now". The counts of lines a child inherited from its parent are added a
 * second time by this; whether a line RAN is not changed by that, and that is
 * what scripts/cov-report.sh reports.
 *
 * A product binary has no JC_COV: there the macro is _exit(code), nothing
 * else, and tests/smoke/cov_child_exit_lint.sh holds both halves. */
#include <unistd.h>

#ifdef JC_COV
void __gcov_dump(void);
/* The code is evaluated FIRST: an argument such as a function call is work
 * the child does, and it must be done before the data is written. (The first
 * form wrote the data and then evaluated the argument; the self-test's fixture
 * passes a call, and showed it.) */
#define JC_CHILD_EXIT(code) \
    do { \
        int jc_child_exit_code_ = (code); \
        __gcov_dump(); \
        _exit(jc_child_exit_code_); \
    } while (0)
#else
#define JC_CHILD_EXIT(code) _exit(code)
#endif

#endif /* JC_CHILDEXIT_H */
