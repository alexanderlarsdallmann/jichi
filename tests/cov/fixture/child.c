/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* A fixture for tests/cov/selftest.sh: code that runs ONLY in a forked child,
 * and the child leaves the way jichi's children leave. */
int cov_fixture_child(int a)
{
    if (a > 3) {
        return 2;
    }
    return 0;
}
