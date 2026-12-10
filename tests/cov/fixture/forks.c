/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* A fixture for tests/cov/selftest.sh: the program that forks. The parent
 * never calls cov_fixture_child; only the child does, and it leaves with
 * JC_CHILD_EXIT, as every forked child in src/ does. */
#include <sys/types.h>
#include <sys/wait.h>
#include "jc_childexit.h"

int cov_fixture_child(int a);

int main(void)
{
    int st = 0;
    pid_t pid = fork();
    if (pid < 0) {
        return 3;
    }
    if (pid == 0) {
        JC_CHILD_EXIT(cov_fixture_child(5));
    }
    if (waitpid(pid, &st, 0) != pid) {
        return 4;
    }
    return (WIFEXITED(st) && WEXITSTATUS(st) == 2) ? 0 : 5;
}
