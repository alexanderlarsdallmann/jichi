/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* A fixture for tests/cov/selftest.sh: the program that runs. */
int cov_fixture_entered(int a);

int main(void)
{
    return cov_fixture_entered(5) == 1 ? 0 : 1;
}
