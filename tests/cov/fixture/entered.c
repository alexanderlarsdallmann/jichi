/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* A fixture for tests/cov/selftest.sh: a file whose code runs, with one
 * decision of which only one side is taken. */
int cov_fixture_entered(int a)
{
    if (a > 3) {
        return 1;
    }
    return 0;
}
