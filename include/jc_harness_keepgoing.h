/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_harness_keepgoing.h - `jichi-harness keep-going <SHA>` (M1258, batch G,
 * card [109], SV:0248 C4, ANECDOTES #129 "Decided"): the pre-READY long
 * check as one verb. The verb makes its OWN worktree of the exact commit in
 * the team repository (<cfg.dir>/team) and its own temp directory, detaches
 * a session-leading `setsid sh -c 'cd <wt> && TMPDIR=<tmp>
 * JC_SMOKE_KEEP_GOING=1 make <target|"smoke"> >> <log> 2>&1' < /dev/null`,
 * verifies the detachment, and RETURNS: the log's LAST `smoke:` line is the
 * verdict, read by the NEXT run. The reference is the recipe the lead has
 * been starting BY HAND every pre-READY run (five incident forms;
 * ANECDOTES #129); there is no reference script. The verb's rc is "did the
 * START succeed", NEVER the smoke's rc (b9: the child outlives the run).
 *
 * Refusals are rc 1 and print `keep-going: <text>` on stderr; the usage
 * refusal is rc 2 (a tool error is a value, never a :? abort); success --
 * the verified start -- is rc 0.
 *
 * The git children (rev-parse, worktree add) run through jc_hp_git_run's
 * credential-less read form (the repin's b18 idiom). The child goes through
 * jc_spawn with the harness's built-in secret-name scrub (b18's scrub leg)
 * and leads its own process group (b7: the session-leader proof, verified
 * by the verb against /proc/<pid>/stat field 6).
 *
 * b16 NEVER rm: the verb creates, it does not displace -- no removal call
 * anywhere in the source; a finished keep-going's out-dir stays, the lead
 * removes it. Returns the verb's rc; never exits. */
#ifndef JC_HARNESS_KEEPGOING_H
#define JC_HARNESS_KEEPGOING_H

#include "jc_mem.h"           /* struct jc_arena */

#ifdef __cplusplus
extern "C" {
#endif

/* The `keep-going` verb (M1258, batch G, card [109]). `sha` is the commit
 * (7..40 hex; the verb resolves it to the full id in the team repository).
 * `out_dir` (NULL = the default <cfg.dir>/team/keep-going) and `target`
 * (NULL = the word `smoke`; a value replaces the word in the child's make
 * command only, the b13 stand-in) are the caller's flags. `config_path` is
 * the --config value (NULL -> the load refusal, rc 2).
 *
 * The order (notes/M1258.md): usage -> config load -> SHA shape -> the
 * commit resolves in the team repository -> the out-dir is absent -> the
 * out-dir + temp dir are created -> the worktree is added --detach -> the
 * log leads with its header -> the child is spawned and detached -> the
 * pid is recorded -> the detachment is verified -> the one-liner is
 * printed, rc 0.
 *
 * Returns:
 *   0  -- the start succeeded AND the detachment was verified
 *   1  -- every named policy refusal (a non-commit-id SHA, a SHA the team
 *         repository does not resolve, an existing out-dir, an uncreatable
 *         temp dir, a worktree that will not add, an unspawned or
 *         undetached child)
 *   2  -- the usage refusal (sha absent) and the config load refusal
 */
int jc_harness_keepgoing_run(const char *config_path, const char *sha,
                             const char *out_dir, const char *target,
                             struct jc_arena *a);

#ifdef __cplusplus
}
#endif
#endif /* JC_HARNESS_KEEPGOING_H */
