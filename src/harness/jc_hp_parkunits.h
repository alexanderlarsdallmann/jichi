/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_hp_parkunits.h - the `park units` subcommand header (M1229, D9, batch
 * H13). */

#ifndef JC_HP_PARKUNITS_H
#define JC_HP_PARKUNITS_H

#include "jc_mem.h"  /* struct jc_arena */

/* The park units verb body (M1229, D9). The dispatch passes `--config` path
 * and the `-o <dir>` value (NULL when absent). Returns 0 on success, 1 on a
 * write failure, 2 on a usage error. */
int jc_hp_parkunits_run(const char *config_path, const char *out_dir,
                        struct jc_arena *a);

#endif /* JC_HP_PARKUNITS_H */
