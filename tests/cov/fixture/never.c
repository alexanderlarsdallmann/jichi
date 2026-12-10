/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* A fixture for tests/cov/selftest.sh: a file that is COMPILED and never
 * linked into the program that runs, as 24 files of src/ are for the unit
 * suite. It gets a .gcno and no .gcda, and must still be in the report. */
int cov_fixture_never(int a)
{
    if (a > 3) {
        return 1;
    }
    return 0;
}
