# When a verified platform needs re-running

*The operator's question, M647: "At which point do we need a retest on all the
various platforms and operating systems?" This page is the answer, and it is
deliberately not a calendar.*

Read with [`PLATFORMS.md`](PLATFORMS.md) (the matrix and the per-row evidence)
and [`LOW_MEMORY.md`](LOW_MEMORY.md) (RAM tiers and the rig inventory).

---

## 1. Why not a calendar

A row in `PLATFORMS.md` is **a stamped datum about a commit**, not a
subscription. "FreeBSD 15.1, full gate green, M465" does not decay on 1 October.
It is still exactly as true as the day it was measured, and it will be true
forever, because it is a claim about a tree that still exists.

What changes is not the row's truth but its **reach**: the tree has moved, and
the row speaks for a smaller and smaller fraction of it. So the trigger for a
re-run is never "it has been N weeks". It is one of two things:

1. **The tree changed under the row** in a way that could plausibly break that
   platform (§2), or
2. **The row's coverage debt** has grown large enough that citing it in the
   present tense is no longer honest (§3).

This follows the rule the matrix already states: *each verified platform is kept
as its own stamped datum rather than overwritten*. A re-run adds a row; it does
not refresh one.

---

## 2. Triggers: the changes that invalidate a row

Every trigger below is named after an incident in this project, because a
trigger list assembled from imagination is a list of the failures nobody had.

| # | Change in the tree | Which rows it puts in doubt | Why — the incident |
|---|---|---|---|
| **T1** | A **capability probe** added, removed, or reworded | **every non-glibc row** | M449: uClibc-ng declares `malloc_trim` only under `__USE_GNU`, so the symbol *linked* while the declaration was hidden and the probe answered yes. M458: `CC ?= cc` means a system shipping neither `cc` nor `c99` reports every feature absent rather than the compiler missing. A probe is the single most platform-sensitive thing in the build. |
| **T2** | A **platform conditional** (`#ifdef`, a `uname` branch, a `/proc` path) added or changed | the rows on the *other* side of the branch | M400: `jc_mem_total_mb`'s Darwin `sysctl(HW_MEMSIZE)` path was un-compilable under this project's own C89 flags and nobody noticed, because no Darwin row exists to notice it. A branch nobody runs is a branch nobody tests. |
| **T3** | **Signal, process, or terminal discipline** changed | every BSD and every row whose `/bin/sh` is not bash | M467: a backgrounded subshell's `$!` names the subshell on ksh, so the signal and abort drivers failed on OpenBSD for a reason that had nothing to do with the product. Solaris 11's `/bin/sh` is ksh93, which is why this is load-bearing for the illumos row — added at M658 and green since M703. |
| **T4** | **libcurl usage** changed — a new `CURLOPT`, a raised version floor, a new callback | the musl/static rows, the curl-free row, and any row on an old distribution | The floor is libcurl 7.19.4 and the tree has a deliberately minimal-curl build (`scripts/minimal-curl.sh`). A `CURLOPT` added on the development box's 8.5 is invisible here and absent there. |
| **T5** | **Filesystem or permission semantics** relied on | Windows layers, anything on a network or translated filesystem | M475: the same commit reads 0 modified on ext4 and **1,639 modified** through v9fs. M490: MSYS2's `noacl` mount makes `chmod` return success and change nothing, so jichi's file-privacy guarantees **do not hold there** and the page says so. |
| **T6** | A **new smoke driver** exercising a syscall, a device, or a terminal behaviour | every row, in proportion to §3 | This is the ordinary case, and the only one that accumulates silently. It is what §3 measures. |
| **T7** | The **timeout model** changed | every row with a `JC_SMOKE_TIMEOUT_MULT` above 1 | The multiplier is a *ratio* — device build seconds ÷ this bench's build seconds — so it is invalidated by a change to what the bench does, not only by a change to the device. |

**T7, measured: the bench's side of the ratio moves with every revision.** The
development workstation's serial `make WERROR=1` took 6.19 s when the bench was
set up, 8.59 s at `7f5ca791` (master `f4cf1a84`), 10.33 s at `7b23e620` (2026-11-12) and 10.43 s at
`81f9d35c` (2026-11-17: three runs, 10.54, 10.43 and 10.38 s, timed after a test
tier on the same machine had finished). The tree's build grew by a fifth between
October and November, so a denominator carried over from an older row would have
given every board a deadline that was too tight. **Re-derive
`JC_SMOKE_TIMEOUT_MULT` for each revision, from both machines' seconds at that
revision, and never copy it from a row**, including your own.

**T8 (added 2026-11-17): the bench's toolchain changes.** A row is measured with
a compiler as well as on a tree, and a new compiler release is a new reviewer.
On 2026-11-12 zig 0.17.1 became the bench's default and printed a new warning
when building for the host's own architecture, which `WERROR=1` turned into a
failed build, for that one kind of target only. The next gate, the following
morning, went red at its end-to-end stage, in a test that builds with zig and
that the batch under test had not touched: zig 0.16.0 passed the same tree, and
the gate went green again once the bench had the C++ library package of its
newer GCC installed. The same week, FreeBSD's clang 19 rejected a variable that
the gates' clang 18 and gcc 13 accepted. **A change of compiler, linker or cross toolchain on the bench is a
step change like T1 to T5**: re-run the rows built with it, and record the
toolchain's version in each row ([the 2026-11-12
retest](analysis/2026-11-12-platform-retest.md), Findings 3 and 4).

**T1–T5, T7 and T8 are step changes: they invalidate rows at a stroke, and the
milestone that makes such a change owns the decision about which rows to re-run
or to re-label.** T6 is the creeping one, and it is the reason for §3.

---

## 3. Coverage debt: the one number that makes staleness measurable

Most rows record how many smoke drivers they ran. The tree records how many
exist. The difference is the row's **coverage debt** — drivers that have never
executed on that platform:

    coverage debt = (smoke drivers in the tree today) − (drivers the row ran)

It is deliberately crude. It counts drivers, not risk, and a driver that tests
JSON parsing is worth less here than one that tests signals. What it has going
for it is that **it is computable without re-running anything**, it cannot be
argued with, and it goes in one direction.

Worked, restated on 2026-12-02 with **600 drivers** in the tree (575 at M1207, 549 at M1147, 544 at M1146, 518 at M1097-c, 492 at M1048, 491 at M1049, 465 at M980, 464 at M979, 463 at M978, 461 at M977, 439 at M926, 438 at M925, 437 at M924, 436 at M923, 434 at M922, 433 at M921, 407 at M883, 381 at M849, 355 at M806, 329 at M740,
303 at M664, 298 at M647, 300 at M658 — the figure moves with every driver added, which is the point
of it). M1097's three workspace-key drivers (checkpoint_key_collision, index_key_collision,
legacy_checkpoint_warn) took the drift past this page's lint allowance, 26 past M1048's 492, and the
table was restated rather than the allowance raised.
**This time each row's run was re-read from `PLATFORMS.md` too, and five rows were citing an older
run than the matrix records:** the three BSDs, re-run the day after the runs cited here (M683, M685),
and both 64-bit Pis (M677). With their freshest runs, two rows changed band: the 32-bit Pi Zero 2 W
crossed 100 and is now a historical datum, and the Pi 400 was current after the dress rehearsals of
2026-10-02. At this restatement (M1097-c, 518 drivers) the Pi 400 has in turn crossed 100
(86 at the 492 baseline -> 112) and is a historical datum, and with it **every debt-computable
row in the table is now a historical datum** -- under the page's own thresholds (Debt > 100) no
row is current at all, and a claim resting on any of them needs a new run first. No row sits
within five drivers of 100 (the nearest, the Pi 400, is 94 past):

| Row | Drivers it ran | Debt | What that means |
|---|--:|--:|---|
| FreeBSD 15.1 (**M683, 2026-09-20**) | 311 | **289** | **past 100 since M921 (the 433-driver tree), so a historical datum.** The regression run for five test-tooling fixes made for illumos: `14 ok, 0 failed`, the whole tier green, offline (the Driven verdict rests on M665/M668). Cited until M883: M665's run of 2026-09-18, 302 drivers, whose six failures were **five harness defects, not platform ones** |
| NetBSD 10.1 (**M685, 2026-09-20**) | 312 | **288** | **past 100 since M921 (the 433-driver tree), so a historical datum.** The whole tier, no exceptions: the cleanest row in the matrix. Offline; the Driven verdict rests on the 2026-09-19 run, which executed the 303-driver tree (302 passed) and which this row cited until M883 |
| OpenBSD 7.9 (**M685, 2026-09-20**) | 312 | **288** | **past 100 since M921 (the 433-driver tree), so a historical datum.** Red first — a ksh `case` break a day-old fix had introduced — then green, 8 drivers declining. Offline; the Driven verdict rests on the 2026-09-19 runs (303 drivers, cited until M883). Still the only row under ksh as `/bin/sh` |
| Windows 11 + WSL2 (M475) | 209 | **391** | **past 100 since M740, so a historical datum** by §3's rule: a claim resting on it needs a new run first. 209 drivers ran at M475; the row also carries T5 (the `/mnt/c` translation layer) |
| **Windows + Cygwin (M698, 2026-09-22)** | **317** | **283** | **past 100 since M921 (the 433-driver tree), so a historical datum.** Measured at the 317-driver tree **through a rig** (`scripts/tier-v-cygwin.sh`), so the row is reproducible rather than hand-made. 3 killed at a 780 s deadline and 4 failed. This row had never appeared in this table, though it is one of only two carrying **T5** *and* a documented safety difference |
| **Windows + MSYS2 (MSYS) (M698, 2026-09-22)** | **317** | **283** | **past 100 since M921 (the 433-driver tree), so a historical datum.** Same tree, same day, through `scripts/tier-v-msys2.sh`; 3 killed at 660 s and 2 failed. Measured in the **configured** (`acl`) state, which the rig records, because a row measured only in the configured state is true for nobody |
| Raspberry Pi Zero 2 W aarch64 (**M677, 2026-09-20**) | 308 | **292** | **past 100 since M921 (the 433-driver tree), so a historical datum.** Re-run and driven through the rig (`TIER-B-526D6F`), the whole tier green at multiplier 12. The 2026-09-18 run's one failure, `lite_context_cap`, was **the driver rather than the board** (M672): lite auto-enables below the resource tier, and this board reports `tier: minimal (lite)` on 415 MB |
| Raspberry Pi Zero 2 W armhf (**M658**) | 297 | **303** | **past 100 at M883, so a historical datum.** Re-run 2026-09-18; was 194 at M454, debt 106 |
| Raspberry Pi 400 aarch64 (**2026-10-02**) | 406 | **194** | **past 100 at M1097-c (the 492 -> 518 baseline move), so a historical datum.** The hardware weekend's dress rehearsals ran the whole tier three times through the rig: 403 of 406 at `7803acd0`, whose three failing drivers M879-M881 fixed, then green at `b0a8a790` and at `b36615e3`, where both model turns were driven (`TIER-B-F007D0`). Before them: M677, 308 drivers |

> **A rig that fails must still report its denominator (M665).**
> `scripts/tier-v-bsd.sh` captured `smoke: OK (N drivers, M checks)` only when the
> tier PASSED; on failure it captured the failing checks and nothing else. So a
> partly-green row came back with **no driver count**, and its debt stayed
> uncomputable — the same gap this page records for the Pi 400, met again. The
> count is free at the time and unrecoverable afterwards, and a row that failed is
> precisely the one whose denominator a reader wants.
>
> **The device rig was then checked, and its cause was different and worse
> (2026-09-18).** `tier-b-device.sh` did not merely fail to *extract* a count — it
> ran the gate **without `JC_SMOKE_KEEP_GOING=1`**, so the tier stopped at the
> first failing driver and never *printed* one. Nothing could have been extracted.
> That is why the Pi 400 stood at **n/a** here for months; with the variable set it
> reports `smoke: OK (303 drivers, 1,761 checks)`, debt **0**. The BSD rig has set
> it since M466. **Checked at M703:** `scripts/tier-v-illumos.sh` runs the tier under `JC_SMOKE_KEEP_GOING=1` and captures the failing checks and the count, so neither shape can hide.

> **A DEBT OF ZERO IS NOT THE WHOLE STORY, AND M698 IS WHY.** Coverage debt counts
> drivers that *executed*, and a driver killed at its deadline executed. Both
> Windows rows above read debt **0** while three drivers on each were stopped
> rather than finished, so their outcome is a bound and their output is not
> evidence. Worse, the count cannot see what a deadline conceals: at the shipped
> deadlines this project recorded *"17 killed and zero genuine check failures"* for
> Cygwin, and at a measured multiplier the same tree reports `setup_keyfile`
> **failing on both emulation layers** — it needs ~400 s and was being killed at
> 60 s. **Debt measures reach, not verdicts.** Read it beside the killed count and
> the multiplier, and treat a row whose multiplier is 1 on slow silicon as
> unmeasured rather than clean.

**The thresholds, and they are conventions rather than discoveries:**

- **Debt < 25 drivers** — the row is current. Cite it in the present tense.
- **Debt 25–100** — the row is **sound but partial**. It may be cited with its
  stamp ("green on FreeBSD at M465") and **not** without one ("jichi runs on
  FreeBSD"). This is where most rows live and it is not an emergency.
- **Debt > 100** — the row has become a *historical* datum. It stays in the
  matrix, because deleting measurements is how a project forgets what it
  learned, but a claim resting on it needs a new run first.

**Debt is computable for seven of eighteen Verified rows, and the table above
works five of them (counted 2026-09-18, M657; the M658 re-runs add one computable
row and confirm the gap on another).** The other eleven — the **Pi
400's M451 full `check-target`** among them — record *green* without recording
*how much of the tier ran*, so their debt is not a large number, it is not a
number. `platform_retest_lint` check 2 asks that a row be **datable**, which is
strictly weaker than **debt-computable**, and the gap is invisible from the table
because a table can only show the rows that carry the figure. It matters in one
concrete way today: M451 is four months newer than M272 and cannot be weighed
against it, so the freshest aarch64 evidence sits in the blind spot while the
oldest sets the debt. **The fix costs nothing at the time and is unrecoverable
afterwards:** state the driver count in the row, on the next re-run of any row.

A threshold in drivers rather than milestones is on purpose: milestones vary
enormously in how much test surface they add, and the thing that actually went
unexercised is a driver.

---

## 4. The retest ladder — cheapest rung that answers the question

Re-running a row is not one thing. Pick the rung by what the change touched
(§2), not by what is available:

1. **`make` alone** — answers *does it still compile here*. Minutes. The right
   rung after a pure-C89 or header change, and the only rung most T2 changes need.
2. **`make test`** — adds the unit suite. Answers *do the pure cores still agree
   with this libc*. The right rung after T1.
3. **`make check-target`** (`test` + `smoke`) — the honest floor for re-labelling
   a row **Verified**, because the smoke tier is what exercises processes,
   signals, terminals and the filesystem. The right rung after T3, T5, T6.
4. **`make ci`** — two compilers, sanitizers, valgrind, fuzz, e2e. Only the
   development box and the rows whose original verdict was "full gate" need
   this, and only when the verdict itself is being restated.

**Rig output goes to `$TIER_V_DIR`, never the repo tree** — a rig that dirties
the tree it tests has been three separate mistakes in this project.

---

## 5. So: when do we retest everything?

**Never all at once, and that is the recommendation, not an evasion.** A
simultaneous sweep of every row costs days of VM and hardware time, produces one
enormous undifferentiated result, and — because it is expensive — gets deferred
until the answer is stale anyway. The measured alternative:

- **On a T1–T5 or T7 change:** the milestone making the change re-runs the rows
  that change puts in doubt, at the ladder rung that change requires. Usually
  one to three rows, usually rung 2 or 3. This is the main mechanism and it is
  the cheap one.
- **Before a release that claims platform support:** re-run every row whose debt
  is over 100, at rung 3. At M647 that is the Pi Zero 2 W row and nothing else
  among the full-gate rows.
- **Never on a schedule.** A calendar re-run tests the calendar.
- **When the shared code has moved and process semantics are next.** The
  re-run of 2026-11-12 was taken in a pause before batches that change how
  running commands are cancelled, so that a later failure could be told from an
  old one. It found two defects every gate had missed and five blockers on
  FreeBSD ([the record](analysis/2026-11-12-platform-retest.md)). A baseline
  taken *before* a risky change is cheaper than one reconstructed after it.

**The honest gap in this policy:** it assumes somebody notices that a change is a
T1–T5 change. Nothing enforces that, and `platform_retest_lint.sh` does not try
to — it checks that every Verified row carries a stamp, so debt is *computable*
at all, which is the precondition for this page rather than the policy itself.
Automating the trigger detection would mean classifying every diff, and a
classifier that is wrong in the quiet direction is worse than a rule somebody
has read.

---

## 6. Which row to run next

From `PLATFORMS.md` and `LOW_MEMORY.md`, in order of value per hour:

1. ~~**illumos**~~ — **RUN, M658–M662.** It was the cheapest remaining row and it proved it: one session from a cloud image, three defects in jichi and six in the rigs. Now *partly verified* and reproducible in one command (`scripts/tier-v-illumos.sh`); what remains is 19 smoke drivers, mostly the `grep -o` first-match-per-line difference. The original reasoning is kept because it is why this row was picked: it was the cheapest remaining row, and the
   operator's separate question. Free, ISO-installable under KVM, and
   `scripts/tier-v-openbsd.sh` is the pattern to copy. Its hazards are already
   identified *from the source rather than guessed* (`PLATFORMS.md` §"Solaris /
   illumos"): procfs is **present but different** — `/proc/self/stat` is absent
   so the probe takes the degradation path the BSDs already proved, while
   `/proc/self/status` **exists as a binary `pstatus_t`**, so `fopen` succeeds
   where a reader might hope it failed and `jc_meminfo_parse` hunts for `VmRSS:`
   in binary bytes, finding nothing and reporting zero. That is *no data* rather
   than *wrong data*, which is the right failure — and **the parsing half of
   that prediction is now measured** (M647,
   `tests/test_meminfo.c:test_binary_status`), because it reduces to a pure
   function over bytes and needed no illumos box. What still needs the box: that
   `fopen` succeeds there, that the `pstatus_t` has this shape, and that
   `jc_meminfo_self`'s `fread` path behaves the same. `/bin/sh` is ksh93
   on Solaris 11, which makes T3 above load-bearing.

   **Checked on this machine 2026-09-18 (M657), because "blocked" is the kind of
   factual claim the M326b rule says to go and look at:** `/dev/kvm` exists, the
   account is in group `kvm`, `qemu-system-x86_64` and `qemu-img` are installed,
   24 threads report virtualisation extensions, and 137 GB is free. **This row is
   therefore not blocked on access** — which separates it sharply from macOS
   below. It costs a session, not a resource, and that is the whole difference
   between the two never-compiled rows.
2. ~~**macOS**~~ — **RUN by a user, M817 (2026-09-26): Partly verified, and
   Driven**, on one Apple Silicon Mac that followed
   [`VERIFY_A_PLATFORM.md`](VERIFY_A_PLATFORM.md). What remains still needs a Mac:
   `make ci` there, and a re-run of the checks made tolerant for that report.
   This project has none, so the row waits for the next Mac owner's report. The
   original reasoning, kept: the only never-compiled row with a known
   Darwin-specific code path (T2, M400). Blocked on hardware, not on work — and
   unlike illumos, no amount of willingness here changes that.

   Between the two sits a third category, which is neither: **the ARM bench
   rows**. The Pi Zero 2 W was re-run on 2026-09-18 at **302 drivers, debt 1**
   (§3's own table), superseding M272's debt of 205 — and on 2026-09-18 the Pi Zero, the Pi
   400 and the UNO Q all failed to answer, so re-running it is blocked on
   somebody switching a board on. Worth naming separately: not a resource gap,
   not a design question, just hardware that is off.
3. **Oracle Solaris 11.4** — needs an Oracle account, and its licence terms are
   the operator's decision rather than a technical one. A green *illumos* row
   would still leave Oracle Solaris unmeasured, and the matrix will say so.

A non-Linux row is a **defect detector, not compatibility work**: two OpenBSD
findings were bugs on every platform, and ten defects came out of FreeBSD and
OpenBSD between them with none of them wanting a BSD conditional.
