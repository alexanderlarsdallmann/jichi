# Machines — which computer a figure was measured on

**Who this is for:** anyone reading a time, a size or a multiplier in these pages and asking
"measured where?". It is also for anyone adding such a figure. **After reading it** you can
tell which machine a figure came from and whether your own machine should give a similar
number. **You need first:** nothing. If you want to verify jichi on your own machine, read
[VERIFY_A_PLATFORM.md](VERIFY_A_PLATFORM.md) instead.

A figure without its machine is a measurement without its instrument. Older pages say "this
bench" or "the reference box". A reader on another computer cannot tell which machine that
was, or whether their numbers should match. This page gives each machine the project has
measured on a short id, **M1**, **M2** and so on, and a fixed description. A page names the
machine as "M1 (12-core workstation)" at its first mention and "M1" after that.

The ids name classes of machine, not computers. No host name, address or exact hardware model
appears here, by the operator's decision of 2026-12-03.

## The machines

| Id | Description | Kind | Arch | Cores / threads | RAM | OS | Core tools |
|---|---|---|---|---|---|---|---|
| M1 | 12-core workstation | physical | x86-64 | 12 / 24 | 30.3 GiB | Ubuntu 26.04 | uutils 0.10.0 |
| M2 | 16-core workstation | physical | x86-64 | 16 / 32 | 246.6 GiB | Ubuntu 26.04 | uutils 0.10.0 |
| M3 | 3-core laptop VM, summer 2026 | VM on a laptop | x86-64 | 3 | 4.8 GiB | Ubuntu 24.04 | not recorded |
| M4 | 3-core laptop VM, now | VM on a laptop | x86-64 | not measured | not measured | not measured | not measured |
| M5 | 3-core desktop | physical | x86-64 | 3 | 8 GB, stated | Ubuntu 26.04 LTS | not measured |

What each one is used for, and since when:

- **M1**, the maintainer's workstation: the drives' gates, the hardware and VM rigs, and the
  reference build times below. First recorded on 2026-08-15 (M446, where it is called "a
  second bench"); in use. Kernel 7.0 now; before its upgrade it ran Ubuntu 24.04, kernel 6.8,
  glibc 2.39. Its core tools are uutils coreutils since 2026-11-29, GNU coreutils before.
- **M2**, a second workstation: reviews, proposals, fuzzing and coverage runs. This
  installation since 2026-06-17; in use. Kernel 7.0. GNU coreutils 9.7 is installed beside
  uutils, under `gnu` names.
- **M3**, the low-resource row of summer 2026: Ubuntu 24.04, kernel 6.8, glibc 2.39. Rows
  written up to 2026-08 use it (for example M229 in [PLATFORMS.md](PLATFORMS.md)). It was
  never designated the development machine.
- **M4**, the same laptop VM as M3, reconfigured since. No figure in the tree comes from it.
- **M5**, a desktop. Its cores and RAM are as the operator stated them, not measured. No
  figure in the tree comes from it yet.

M4 and M5 are listed so that a figure measured on them later gets an id at once. Their empty
cells are filled when someone measures them, with the date.

**Why the core tools have their own column.** Ubuntu 26.04 can ship either GNU coreutils or
the Rust reimplementation, uutils. On 2026-12-03 that difference changed a measurement on M2.
"Ubuntu 26.04" alone does not tell you which tools a script ran.

## The reference build times

`JC_SMOKE_TIMEOUT_MULT` is a ratio: a device's build seconds divided by a reference
machine's build seconds, both for the same commit (see [SESSION_RUNBOOK.md](SESSION_RUNBOOK.md)
§5). The reference side grows with the tree, so each figure is quoted with its machine, its date
and its commit.

The command is `make clean && time make WERROR=1`, run three times, and the median is kept.

| Seconds | Machine | Date | Commit | Source |
|---|---|---|---|---|
| 4.00 | **not recorded** (see below) | 2026-08-17 or earlier | not recorded | rows up to M430 divide by it ([LOW_MEMORY.md](LOW_MEMORY.md)) |
| 4.38 | **not recorded**: the machine of the 4.00 s | 2026-08-17 (M463) | not recorded (runs: 4.441, 4.381, 4.383 s) | the ROADMAP's M463 entry; see the note below |
| 6.19 | M1 | 2026-08-17 or earlier | not recorded | rows from M451 divide by it ([LOW_MEMORY.md](LOW_MEMORY.md)) |
| 8.59 | M1 | 2026-10, on a branch of the master of 2026-10-14 | `7f5ca791` (master `f4cf1a84`) | [PLATFORM_RETEST.md](PLATFORM_RETEST.md) T7 |
| 10.33 | M1 | 2026-11-12 | `7b23e620` | [PLATFORM_RETEST.md](PLATFORM_RETEST.md) T7 |
| 10.43 | M1 | 2026-11-17 | `81f9d35c` (runs: 10.54, 10.43, 10.38 s) | [PLATFORM_RETEST.md](PLATFORM_RETEST.md) T7 |
| 7.92 | M2 | 2026-12-03 | tree `8d820cc69`, not on master (see below) | measured for this page |

**The 4.00 s.** Older pages give its machine only a name, never its hardware, and whether
it is M2 is not known.

**The 7.92 s** was measured at 18:41 +0100 with gcc 15.2.0 (runs: 7.73, 7.92, 7.97 s) on
batch four's twenty-three files on `a12b4743f`, a review branch, not a master commit.

**Why 4.38 s is in the table.** On 2026-08-17 the machine that had published
4.00 s was measured again, and `printf '%.2f'` under a German locale cut 4.574 at the decimal
point and printed `4,00` three times. Measured again under `LC_ALL=C`, the median was 4.38 s
([ANECDOTES.md](ANECDOTES.md), and the analysis
[2026-08-17-instruments-not-systems.md](analysis/2026-08-17-instruments-not-systems.md)).
Whether the 4.00 s of M430 was cut the same way is not recorded.

The M1 and M2 figures are not comparable with each other: different commits, and the tree grew
in between. Divide a device's seconds only by a reference measured on the same commit.

## Other figures whose machine is not recorded

- [SESSION_RUNBOOK.md](SESSION_RUNBOOK.md) §4, written on 2026-08-19 (M482a): unit suite about
  1 min, `make smoke-faults` about 2 min, `make smoke` about 8 min, a BSD row with `--reuse`
  9 to 11 min, a full OpenBSD install about 25 min. The machine was not written down.

## Adding a figure

1. Find your machine's row. If it has none, add one: measure each column, and write "not
   measured" rather than guess.
2. Write the figure with its machine id, the date and the commit:
   "10.43 s on M1 (12-core workstation), 2026-11-17, `81f9d35c`".
3. Do not write "this bench", "here" or "the reference box" for a machine. Those words change
   meaning when the page is read on another computer.

## Read further

- [VOCABULARY.md](VOCABULARY.md), the entry **bench**: the four things that word means in these
  pages.
- [SESSION_RUNBOOK.md](SESSION_RUNBOOK.md) §5, "Moving to another machine": how to measure a
  new reference.
- [PLATFORM_RETEST.md](PLATFORM_RETEST.md) T7: why the reference figure moves with the tree.
- [LOW_MEMORY.md](LOW_MEMORY.md): the hardware rows, and the two denominators they use.
