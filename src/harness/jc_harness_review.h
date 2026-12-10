/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_harness_review.h - `jichi-harness review` (M1232, batch H14, wave 1):
 * the C89 port of the 2026-10-27 hardening-host drive's review.sh and
 * review-note.sh (the reviewer, 3 surfaces: plain review, calibrate, note).
 *
 * Design note (the contract: the r1..r13 behaviour list, the c1..c5, n1..n4):
 * docs/internal/drive/2026-11-05-harness-port/notes/M1232.md. Ported reference
 * (read line by line; this driver holds r1..r13, c1..c5, n1..n2): docs/internal/
 * drive/2026-10-27-hardening-host/{review.sh, review-note.sh, reviewer-prompt.txt}.
 *
 * `review` is a COMMAND: it owns the whole reviewer run -- the scratch clone,
 * the config copy, the prompt substitution, the meta timestamps, the run spawn,
 * and the verdict summary. It is a PRINTER and a MESSENGER: it carries no
 * verdict logic of its own, so a new verdict word costs nothing here. */
#ifndef JC_HARNESS_REVIEW_H
#define JC_HARNESS_REVIEW_H

#ifdef __cplusplus
extern "C" {
#endif
#include "jc_mem.h"  /* struct jc_arena */

/* Run `jichi-harness review <BASE> <HEAD> [LABEL]`: run the reviewer on
 * BASE..HEAD with the optional LABEL (defaults to HEAD's sha8).
 *
 * `config_path` is the harness configuration (NULL is a named exit-2 refusal:
 * review needs the drive dir and the host fields). The config names
 * `host.reviewJichi` (the reviewer program), `host.reviewModel` (the default
 * model), `modelKeyFile` (the key file, read at spawn time, the key passed
 * by env only). `push_repo` is the push repository (from the config or a
 * flag), the parent of the clone.
 *
 * Exit classes:
 *   2  a pre-run refusal (missing --config, missing BASE/HEAD, an absent
 *      host field the command needs, a path that cannot be resolved) -- ALWAYS
 *      before any clone / config / prompt / run, so a refused review changes
 *      nothing.
 *   1  every policy refusal (the BASE/HEAD not in push.git, the label
 *      directory exists, the clone failed, the config copy failed) --
 *      exit 1.
 *   0  success, the reviewer run's rc (r13).
 *
 * `a` must outlive the call; the caller creates and frees it. */
int jc_harness_review_run(const char *config_path, const char *push_repo,
                          const char *base, const char *head,
                          const char *label, struct jc_arena *a);

/* Run `jichi-harness review calibrate <BASE> <HEAD> [LABEL]`: run the
 * reviewer on BASE..HEAD and report the known-flaw count per c3.
 *
 * `config_path`, `push_repo`, `base`, `head`, `label` are as above.
 * `review_jichi` and `review_model` override the config's values.
 *
 * Exit classes: 0 iff n = 2 (both known flaws caught), else 1. */
int jc_harness_review_calibrate_run(const char *config_path, const char *push_repo,
                                    const char *base, const char *head,
                                    const char *label,
                                    const char *review_jichi, const char *review_model,
                                    struct jc_arena *a);

/* Run `jichi-harness review note <BASE> <HEAD> [BATCH] [--inbox <dir>]`:
 * run the reviewer on BASE..HEAD and deliver a gate note per n1..n2.
 *
 * `batch` is the third positional, defaults to `?`.
 * `inbox` is the --inbox value, NULL when absent.
 *
 * Exit classes: the delivery's rc (0 on success, 1 on failure). */
int jc_harness_review_note_run(const char *config_path, const char *push_repo,
                               const char *base, const char *head,
                               const char *batch, const char *inbox,
                               const char *review_jichi, const char *review_model,
                               struct jc_arena *a);

#ifdef __cplusplus
}
#endif
#endif /* JC_HARNESS_REVIEW_H */
