/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* sigdfl - set SIGPIPE to its default action, then BECOME a command.
 *
 *   sigdfl COMMAND [ARGS...]    run COMMAND with SIGPIPE at its default
 *   sigdfl -p                   print how SIGPIPE stands here, and exit
 *
 * WHY. A process that ignores SIGPIPE hands that on to everything it starts,
 * and a shell cannot take it back: POSIX says a signal that was ignored on
 * entry to a non-interactive shell cannot be trapped or reset. So when the
 * smoke tier is started from a parent that ignores SIGPIPE (a systemd unit
 * without IgnoreSIGPIPE=no; any program that ignores the signal and does not
 * set it back for what it starts), every pipeline in every driver changes
 * its behaviour: a writer whose reader has left is no longer ended by the
 * signal; its write fails with EPIPE and it prints an error, or goes on. A
 * nightly run met exactly this (2026-11-29; docs/SIGPIPE_TUTORIAL.md tells
 * it, with the measurement of how much of the tier it changes). The tier's
 * runner therefore starts each driver through this program, so that a driver
 * sees the default wherever the tier was started.
 *
 * WHY A PROGRAM OF OUR OWN. `env --default-signal=PIPE` does the same, and it
 * is an extension: GNU coreutils has it and uutils has it; the env that POSIX
 * specifies has one option, -i, and BusyBox 1.37.0's env refuses it ("env:
 * unrecognized option", tried 2026-12-03). The tier also runs there.
 *
 * ONLY SIGPIPE. SIGINT and SIGQUIT are ignored in a background job, and
 * SIGHUP under nohup, because someone asked for that; resetting them would
 * undo the request. Nobody asks for an ignored SIGPIPE in a test tier; it
 * arrives by inheritance.
 *
 * IT DOES NOT FORK. It calls execvp(), so the command has the pid the caller
 * started. The runner's deadline (timeout(1), or its own watchdog) signals
 * that pid; a program standing in between would absorb the signal and leave
 * the driver running (run.sh, the M623 note).
 *
 * -p prints one line, "SIGPIPE=ignored" or "SIGPIPE=default", for the
 * process that started it: an exec keeps an ignored signal ignored and sets a
 * caught one to its default, so what this program finds on entry is what any
 * command started from the same place would find. It reads; it changes
 * nothing. A check uses it to prove the condition it claims to test under.
 *
 * Exit status: the command's own, since this process becomes it. 2 for a
 * usage error or when the signal's action cannot be read or set; 126 when
 * the command was found and could not be executed; 127 when it was not
 * found. Test-only; never installed.
 */
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv)
{
    struct sigaction sa;
    int err;

    if (argc < 2) {
        fprintf(stderr, "usage: sigdfl COMMAND [ARGS...]\n"
                        "       sigdfl -p\n");
        return 2;
    }
    if (strcmp(argv[1], "-p") == 0) {
        if (argc != 2) {
            fprintf(stderr, "sigdfl: -p takes no argument\n");
            return 2;
        }
        if (sigaction(SIGPIPE, (const struct sigaction *)0, &sa) != 0) {
            fprintf(stderr, "sigdfl: cannot read SIGPIPE's action: %s\n",
                    strerror(errno));
            return 2;
        }
        printf("SIGPIPE=%s\n", sa.sa_handler == SIG_IGN ? "ignored" : "default");
        return 0;
    }
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = SIG_DFL;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGPIPE, &sa, (struct sigaction *)0) != 0) {
        fprintf(stderr, "sigdfl: cannot set SIGPIPE to its default: %s\n",
                strerror(errno));
        return 2;
    }
    execvp(argv[1], argv + 1);
    err = errno;
    fprintf(stderr, "sigdfl: cannot run %s: %s\n", argv[1], strerror(err));
    return err == ENOENT ? 127 : 126;
}
