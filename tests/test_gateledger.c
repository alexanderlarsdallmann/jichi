/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* test_gateledger.c - the gate ledger's PURE classification core (M1154,
 * H9b, task 2, wave 1): the reason-ORDER join (ledger.sh's fixed order:
 * author, committer, co-authored-by, Jichi-Build, Jichi-Model,
 * priced-model), the DD11 accept-list decision (a FULL 40-hex id listed
 * AND every reason a missing-trailer one; a wrong address or a priced
 * model keeps the commit bad even when listed), and the priced-model id
 * classifier. The engine is pure (no git, no I/O) and exported from
 * jc_hp_gateledger.c for this table; the smoke driver's L1-L11 cells
 * hold the END-TO-END arms (the real git fixture), and this table pins
 * each half at the boundary.
 *
 * Teeth: inverting the reason order or the accept decision fires the
 * matching checks below (the driver's L5/L10/L11 pin the byte shapes
 * end-to-end). */

#include "jc_test.h"
#include "../src/harness/jc_hp_gateledger.h"
#include "jc_vec.h"

#include <string.h>

/* Local forward declaration (-Wmissing-prototypes; the M1124 idiom -- the
 * runner's declaration in test_main.c is in a different translation unit). */
void test_gateledger(void);

void
test_gateledger(void)
{
    struct jc_hp_gateledger_commit c;
    char why[4096];
    const char *addr = "ops@example.com";
    const char *models = "jlu/";   /* host.ledgerModels (P90): one prefix */
    const char *other = "other@example.com";

    /* A clean commit: every field the address, one good Co-Authored-By,
     * both trailers, an unpriced model. No reasons. */
    {
        const char *co[1] = { "jichi 0.13.0 <ops@example.com>" };
        struct jc_vec colist;
        colist.data = (void *)co;
        colist.len = 1;
        colist.cap = 1;
        colist.elem = sizeof (const char *);
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = &colist;
        c.jb = "53a1ef4e";
        c.jm = "jlu/qwen3-coder-next";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, "");
        JC_CHECK(jc_hp_gateledger_all_missing_trailers(&c, addr) == 1);
    }

    /* (1) REASON ORDER: a commit that is wrong in EVERY way carries the
     *     six reasons in ledger.sh's order (author, committer,
     *     co-authored-by, Jichi-Build, Jichi-Model, priced-model) --
     *     joined with a leading space per reason. */
    {
        const char *co[1] = { "jichi 0.13.0 <other@example.com>" };
        struct jc_vec colist;
        colist.data = (void *)co;
        colist.len = 1;
        colist.cap = 1;
        colist.elem = sizeof (const char *);
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = other;
        c.ce = other;
        c.co_list = &colist;
        c.jb = "";
        c.jm = "anthropic/claude-x";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why,
                     " author=other@example.com"
                     " committer=other@example.com"
                     " co-authored-by=[jichi 0.13.0 <other@example.com>]"
                     " no-Jichi-Build"
                     " model-not-allowed=anthropic/claude-x");
        /* Not a missing-trailer-only shape: the address + the priced
         * model disqualify the accept list. */
        JC_CHECK(jc_hp_gateledger_all_missing_trailers(&c, addr) == 0);
    }

    /* (2) A Jichi-Model absent is the no-Jichi-Model reason, NOT a priced
     *     one (the reference's :23 case only runs when jm is present). */
    {
        const char *co[1] = { "jichi 0.13.0 <other@example.com>" };
        struct jc_vec colist;
        colist.data = (void *)co;
        colist.len = 1;
        colist.cap = 1;
        colist.elem = sizeof (const char *);
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = &colist;
        c.jb = "53a1ef4e";
        c.jm = "";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " co-authored-by=[jichi 0.13.0 <other@example.com>] no-Jichi-Model");
    }

    /* (3) The co-authored-by join is the VALUES with | between them
     *     (ledger.sh:18's tr '\n' '|' over the valueonly,unfold list) --
     *     two wrong values, in order, no trailing | (the reference's
     *     bytes, measured). */
    {
        const char *co[2] = { "a <x@example.com>", "b <q@example.com>" };
        struct jc_vec colist;
        colist.data = (void *)co;
        colist.len = 2;
        colist.cap = 2;
        colist.elem = sizeof (const char *);
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = &colist;
        c.jb = "53a1ef4e";
        c.jm = "jlu/qwen3-coder-next";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " co-authored-by=[a <x@example.com>|b <q@example.com>]");
    }

    /* (4) One good + one bad Co-Authored-By: the reason names ONLY the bad
     *     line (the host's ledger.sh since 2026-11-27: "only the bad lines
     *     are named"; before P88 the join listed both). */
    {
        const char *co[2] =
            { "jichi 0.13.0 <ops@example.com>",
              "jichi 0.13.0 <other@example.com>" };
        struct jc_vec colist;
        colist.data = (void *)co;
        colist.len = 2;
        colist.cap = 2;
        colist.elem = sizeof (const char *);
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = &colist;
        c.jb = "53a1ef4e";
        c.jm = "jlu/qwen3-coder-next";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why,
                     " co-authored-by=[jichi 0.13.0 <other@example.com>]");
    }

    /* (5) MISSING-TRAILER-ONLY: no Co-Authored-By + no Jichi-Build + no
     *     Jichi-Model, everything else clean -- the DD11 accept shape. */
    {
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = NULL;
        c.jb = "";
        c.jm = "";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " no-Co-Authored-By no-Jichi-Build no-Jichi-Model");
        JC_CHECK(jc_hp_gateledger_all_missing_trailers(&c, addr) == 1);
    }

    /* (6) A wrong ADDRESS + missing trailers: still NOT missing-trailer-
     *     only (the L11 arm -- the accept list cannot exempt it). */
    {
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = other;
        c.ce = addr;
        c.co_list = NULL;
        c.jb = "53a1ef4e";
        c.jm = "jlu/qwen3-coder-next";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " author=other@example.com no-Co-Authored-By");
        JC_CHECK(jc_hp_gateledger_all_missing_trailers(&c, addr) == 0);
    }

    /* (7) A PRICED model + missing Jichi-Build: still not missing-trailer-
     *     only. */
    {
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = NULL;
        c.jb = "";
        c.jm = "openai/gpt-x";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " no-Co-Authored-By no-Jichi-Build model-not-allowed=openai/gpt-x");
        JC_CHECK(jc_hp_gateledger_all_missing_trailers(&c, addr) == 0);
    }

    /* (8) THE ALLOWED MODELS (P90). The rule is a list of model-id prefixes
     *     from the host's config, one per line here; a model is allowed when
     *     its id BEGINS with one of them. Until P90 it was six vendor names
     *     in the source (anthropic/, openai/, ...), a forbidden list: it
     *     missed a bare alias that is billed and every prefix nobody had
     *     thought of, and it was one gateway's list in a published file. */
    JC_CHECK(jc_hp_gateledger_model_allowed("jlu/qwen3-coder-next", "jlu/") == 1);
    JC_CHECK(jc_hp_gateledger_model_allowed("jlu/azure-like-name", "jlu/") == 1);
    JC_CHECK(jc_hp_gateledger_model_allowed("anthropic/claude-x", "jlu/") == 0);
    JC_CHECK(jc_hp_gateledger_model_allowed("openai/gpt-4", "jlu/") == 0);
    /* a bare alias holds no vendor's name; the old list let it pass. */
    JC_CHECK(jc_hp_gateledger_model_allowed("tts-1-hd", "jlu/") == 0);
    /* a prefix nobody thought of. */
    JC_CHECK(jc_hp_gateledger_model_allowed("gwdg/some-model", "jlu/") == 0);
    /* the prefix is a PREFIX: not anywhere in the id, and not shorter. */
    JC_CHECK(jc_hp_gateledger_model_allowed("proxy/jlu/x", "jlu/") == 0);
    JC_CHECK(jc_hp_gateledger_model_allowed("jlu", "jlu/") == 0);
    /* several prefixes, one per line; an exact id is a prefix of itself. */
    JC_CHECK(jc_hp_gateledger_model_allowed("local/gemma-4-e4b", "jlu/\nlocal/gemma-4-e4b") == 1);
    JC_CHECK(jc_hp_gateledger_model_allowed("local/gemma-4-e4b-other", "jlu/\nlocal/gemma-4-e4b") == 1);
    JC_CHECK(jc_hp_gateledger_model_allowed("local/other", "jlu/\nlocal/gemma-4-e4b") == 0);
    /* "*" allows any id, and the config says so in so many characters. */
    JC_CHECK(jc_hp_gateledger_model_allowed("anthropic/claude-x", "*") == 1);
    JC_CHECK(jc_hp_gateledger_model_allowed("anything", "jlu/\n*") == 1);
    /* nothing allows nothing: a forgotten list is not "everything". */
    JC_CHECK(jc_hp_gateledger_model_allowed("jlu/x", NULL) == 0);
    JC_CHECK(jc_hp_gateledger_model_allowed("jlu/x", "") == 0);
    JC_CHECK(jc_hp_gateledger_model_allowed("jlu/x", "\n\n") == 0);
    JC_CHECK(jc_hp_gateledger_model_allowed("", "jlu/") == 0);
    JC_CHECK(jc_hp_gateledger_model_allowed(NULL, "jlu/") == 0);
    /* TWO Jichi-Model values on one commit (a lead's and a worker's): each
     * is judged, and each bad one is its own reason. */
    {
        const char *co[1] = { "jichi 0.15.0 <ops@example.com>" };
        struct jc_vec colist;
        colist.data = (void *)co;
        colist.len = 1;
        colist.cap = 1;
        colist.elem = sizeof (const char *);
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = &colist;
        c.jb = "ad7a0d10";
        c.jm = "jlu/qwen3.8-27b\njlu/qwen3-coder-next";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, "");
        c.jm = "jlu/qwen3.8-27b\ngwdg/some-model";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " model-not-allowed=gwdg/some-model");
        c.jm = "tts-1-hd\ngwdg/some-model";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " model-not-allowed=tts-1-hd model-not-allowed=gwdg/some-model");
        JC_CHECK(jc_hp_gateledger_all_missing_trailers(&c, addr) == 0);
        /* a commit struct without the list: no model is allowed. */
        c.models = NULL;
        c.jm = "jlu/qwen3.8-27b";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " model-not-allowed=jlu/qwen3.8-27b");
    }

    /* (9) The accept-list decision, in the host's shape (P88): a line is
     *     `<full 40-hex id> <date> <reason>`; the FIRST line whose first
     *     word is the id decides; the rest of it is the reason, its words
     *     joined by one space (awk); a line with the id alone accepts
     *     nothing (the host's script, measured: 1 commit, 1 bad). An 8-hex
     *     sha8 or a 41-char run is not the id. Before P88 the whole line
     *     was compared with the id, and the host's lines never matched. */
    {
        const char *ids[6] =
            { "abcd1234abcd1234abcd1234abcd1234abcd1234 2026-11-07 the reason",
              "short",
              "  1111111111111111111111111111111111111111\t2026-11-07   two  \twords ",
              "2222222222222222222222222222222222222222",
              "2222222222222222222222222222222222222222 2026-11-07 too late",
              "3333333333333333333333333333333333333333x 2026-11-07 a 41-char word" };
        struct jc_vec acc;
        char reason[64];
        acc.data = (void *)ids;
        acc.len = 6;
        acc.cap = 6;
        acc.elem = sizeof (const char *);
        JC_CHECK(jc_hp_gateledger_accept_listed(
            "abcd1234abcd1234abcd1234abcd1234abcd1234", &acc) == 1);
        JC_CHECK(jc_hp_gateledger_accept_reason(
            "abcd1234abcd1234abcd1234abcd1234abcd1234", &acc, reason,
            sizeof reason) == 1);
        JC_CHECK_STR(reason, "2026-11-07 the reason");
        /* leading blanks, a tab, runs of blanks: one space between words. */
        JC_CHECK(jc_hp_gateledger_accept_reason(
            "1111111111111111111111111111111111111111", &acc, reason,
            sizeof reason) == 1);
        JC_CHECK_STR(reason, "2026-11-07 two words");
        /* the id alone: no reason, no accept -- and the first line decides,
         * so the later line with a reason does not help. */
        JC_CHECK(jc_hp_gateledger_accept_reason(
            "2222222222222222222222222222222222222222", &acc, reason,
            sizeof reason) == 0);
        JC_CHECK_STR(reason, "");
        JC_CHECK(jc_hp_gateledger_accept_listed(
            "2222222222222222222222222222222222222222", &acc) == 0);
        /* a first word that only BEGINS with the id is another word. */
        JC_CHECK(jc_hp_gateledger_accept_listed(
            "3333333333333333333333333333333333333333", &acc) == 0);
        JC_CHECK(jc_hp_gateledger_accept_listed("abcd1234", &acc) == 0);
        JC_CHECK(jc_hp_gateledger_accept_listed(NULL, &acc) == 0);
        JC_CHECK(jc_hp_gateledger_accept_listed(
            "abcd1234abcd1234abcd1234abcd1234abcd1234", NULL) == 0);
        /* a reason longer than the buffer is cut, never written past it. */
        {
            char small[8];
            JC_CHECK(jc_hp_gateledger_accept_reason(
                "abcd1234abcd1234abcd1234abcd1234abcd1234", &acc, small,
                sizeof small) == 1);
            JC_CHECK_STR(small, "2026-11");
        }
    }

    /* (9b) M1178: a gate with NO accept list gets an EMPTY, initialised
     *      vector. Before M1178 the run initialised it only inside the read,
     *      so a run without a list read it in the walk and freed it at the
     *      end (valgrind measured both on the real binary). The vector is
     *      poisoned first, so a loader that skips the init on a NULL or
     *      empty path leaves 0xA5 bytes and fails here on every machine,
     *      not only under valgrind. No arena is needed: no file is read, and
     *      nothing is freed here: an empty vector owns nothing, and freeing
     *      a poisoned one would crash the suite instead of failing a check. */
    {
        struct jc_vec acc;

        memset(&acc, 0xA5, sizeof acc);
        JC_CHECK(jc_hp_gateledger_load_accept(NULL, NULL, &acc) == 0);
        JC_CHECK(acc.len == 0 && acc.data == NULL);
        JC_CHECK(acc.elem == sizeof (const char *));
        memset(&acc, 0xA5, sizeof acc);
        JC_CHECK(jc_hp_gateledger_load_accept("", NULL, &acc) == 0);
        JC_CHECK(acc.len == 0 && acc.data == NULL);
    }

    /* (10) NULL / empty guards: no crash, no reasons. */
    memset(&c, 0, sizeof c);
    c.models = models;
    jc_hp_gateledger_reasons(NULL, addr, why, sizeof why);
    JC_CHECK_STR(why, "");
    jc_hp_gateledger_reasons(&c, NULL, why, sizeof why);
    JC_CHECK_STR(why, "");
    JC_CHECK(jc_hp_gateledger_all_missing_trailers(NULL, addr) == 0);

    /* (11) THE DD6 GUARD (the reference's `[ -z "$why" ] &&
     *      [ "$co" = "$SUP" ]`): author AND committer the operator + the
     *      single Co-Authored-By EXACTLY SUP. A second Co-Authored-By value,
     *      another value, or another author is the fall-through (the normal
     *      co-authored-by reason), never the accept. (C89: the co arrays
     *      initialize from a file-static address, a constant expression.) */
    {
        static const char sup[] = "Claude Opus 5.5 <noreply@anthropic.com>";
        const char *co1[1] = { sup };
        const char *co2[2] = { sup, sup };
        const char *co_other[1] = { "jichi 0.13.0 <other@example.com>" };
        struct jc_vec colist;
        colist.data = (void *)co1;
        colist.len = 1;
        colist.cap = 1;
        colist.elem = sizeof (const char *);
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = &colist;
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 1);
        /* a second Claude line: still Claude alone (the script counts
         * Claude's lines, cn > 0; before P88 a second line failed the
         * byte comparison with one fixed value). */
        colist.data = (void *)co2;
        colist.len = 2;
        colist.cap = 2;
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 1);
        /* another value -> not SUP. */
        colist.data = (void *)co_other;
        colist.len = 1;
        colist.cap = 1;
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 0);
        /* another author: the reference's why is non-empty. */
        colist.data = (void *)co1;
        c.ae = other;
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 0);
        c.ae = addr;
        c.ce = other;   /* another committer. */
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 0);
        /* no Co-Authored-By at all. */
        c.ce = addr;
        c.co_list = NULL;
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 0);
        JC_CHECK(jc_hp_gateledger_dd6_guard(NULL, addr) == 0);
    }

    /* (12) THE DD6 CLASSIFIER: the guard passes and the changed paths decide.
     *      Every path under docs/internal/ -> 1 (the accepted arm); a path
     *      OUTSIDE -> 0 with "" (the fall-through to the normal reasons);
     *      paths unreadable (dd6_paths NULL) -> 0 with the reference's
     *      could-not-read reason. The guard's own arms (another author, a
     *      second Co-Authored-By, a non-SUP value) -> 0 with "" (the
     *      fall-through; nothing is said about paths that were never read). */
    {
        static const char sup[] = "Claude Opus 5.5 <noreply@anthropic.com>";
        const char *co1[1] = { sup };
        const char *paths_in[2] = { "docs/internal/inner.txt", "f" };
        const char *paths_doc[2] = { "docs/internal/inner.txt",
                                     "docs/internal/drive/LOG.md" };
        const char *paths_out[2] = { "docs/internal/inner.txt",
                                     "docs/analysis/dd6.txt" };
        struct jc_vec colist, plist;
        colist.data = (void *)co1;
        colist.len = 1;
        colist.cap = 1;
        colist.elem = sizeof (const char *);
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = &colist;
        /* docs/internal/ only (one NEW file + one MODIFIED under
         * docs/internal/, the driver's cell 30: inner-1.txt + base.txt)
         * -> the accept; the classifier sees exactly what the reference's
         * grep sees, line by line. */
        plist.data = (void *)paths_doc;
        plist.len = 2;
        plist.cap = 2;
        plist.elem = sizeof (const char *);
        c.dd6_paths = &plist;
        JC_CHECK(jc_hp_gateledger_dd6(&c, addr, why, sizeof why) == 1);
        JC_CHECK_STR(why, "");
        /* a path outside docs/internal/ (the driver's cell 31) -> fall
         * through, out stays "" (the normal reasons, computed by the
         * caller). */
        plist.data = (void *)paths_out;
        c.dd6_paths = &plist;
        JC_CHECK(jc_hp_gateledger_dd6(&c, addr, why, sizeof why) == 0);
        JC_CHECK_STR(why, "");
        /* the guard passing is not enough: the paths still decide (a
         * mixed set with an outside path is never the accept). */
        plist.data = (void *)paths_in;
        c.dd6_paths = &plist;
        JC_CHECK(jc_hp_gateledger_dd6(&c, addr, why, sizeof why) == 0);
        JC_CHECK_STR(why, "");
        /* paths UNREADABLE (the reference's `||` arm: a range's first commit
         * with the SUP trailer -- `c^` fails) -> the could-not-read reason,
         * the commit counted bad. */
        c.dd6_paths = NULL;
        JC_CHECK(jc_hp_gateledger_dd6(&c, addr, why, sizeof why) == 0);
        JC_CHECK_STR(why,
                     " the supervisor's trailer, but its changed paths "
                     "could not be read");
        /* the guard's own fall-throughs: another author / a second
         * Co-Authored-By -> 0 with "" (out untouched; the normal reasons
         * apply). */
        c.ae = other;
        JC_CHECK(jc_hp_gateledger_dd6(&c, addr, why, sizeof why) == 0);
        c.ae = addr;
        {
            const char *co2[2] = { sup, sup };   /* sup is file-static: a
                                                   * constant expression (C89) */
            colist.data = (void *)co2;
            colist.len = 2;
            colist.cap = 2;
            /* two Claude lines, the paths unreadable: the guard passes
             * (P88), so the could-not-read reason is said. */
            JC_CHECK(jc_hp_gateledger_dd6(&c, addr, why, sizeof why) == 0);
            JC_CHECK_STR(why,
                         " the supervisor's trailer, but its changed paths "
                         "could not be read");
            colist.data = (void *)co1;
            colist.len = 1;
        }
        JC_CHECK(jc_hp_gateledger_dd6(NULL, addr, why, sizeof why) == 0);
        JC_CHECK(jc_hp_gateledger_dd6(&c, NULL, why, sizeof why) == 0);
    }

    /* (13) THE RULE OF 2026-11-27 (P88; the operator: "If claude is
     *      co-author, then use the anthropic address. If jichi is the
     *      co-author add the model name, and the jichi build, and my email
     *      address."). The host's ledger.sh, per Co-Authored-By value:
     *        "Claude "*" <noreply@anthropic.com>"  Claude's line, good
     *        "Claude "*                            Claude's, another address: bad
     *        *"<ADDR>"*                            anyone else's (jichi's), good
     *        anything else                         bad
     *      and a commit needs at least one <ADDR> line besides Claude's.
     *      Only the bad lines are named. The rows are the fixture's cells
     *      H, I and K (att/0069/ledger-fixture.sh) and the pattern's edges,
     *      each checked against `case` in sh. */
    {
        static const char cl_fable[] = "Claude Fable 5.2 <noreply@anthropic.com>";
        static const char cl_opus[] = "Claude Opus 5.5 <noreply@anthropic.com>";
        static const char cl_addr[] = "Claude Opus 5.5 <ops@example.com>";
        static const char cl_nomodel[] = "Claude <noreply@anthropic.com>";
        static const char cl_tail[] = "Claude X <noreply@anthropic.com> ";
        static const char not_cl[] = "Claudette X <noreply@anthropic.com>";
        static const char ji[] = "jichi 0.15.0 <ops@example.com>";
        const char *co[2];
        struct jc_vec colist;
        colist.data = (void *)co;
        colist.len = 2;
        colist.cap = 2;
        colist.elem = sizeof (const char *);
        memset(&c, 0, sizeof c);
        c.models = models;
        c.ae = addr;
        c.ce = addr;
        c.co_list = &colist;
        c.jb = "ad7a0d10";
        c.jm = "jlu/qwen3.8-27b";
        /* H: Claude's line with the anthropic address beside jichi's. */
        co[0] = cl_fable;
        co[1] = ji;
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, "");
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 0);   /* jn > 0 */
        /* I: Claude's line with the operator's address (the old practice). */
        co[0] = cl_addr;
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " co-authored-by=[Claude Opus 5.5 <ops@example.com>]");
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 0);
        /* K: Claude alone on a commit with jichi's build and model. */
        co[0] = cl_opus;
        colist.len = 1;
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " no-Co-Authored-By");
        /* Claude alone and no trailers: the three missing-trailer reasons,
         * which the accept list can take. */
        c.jb = "";
        c.jm = "";
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " no-Co-Authored-By no-Jichi-Build no-Jichi-Model");
        JC_CHECK(jc_hp_gateledger_all_missing_trailers(&c, addr) == 1);
        /* J's guard: any Claude model name, not one fixed value. */
        co[0] = cl_fable;
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 1);
        /* The pattern's edges. No model name between "Claude " and the
         * address: Claude's line, but not the good shape. */
        c.jb = "ad7a0d10";
        c.jm = "jlu/qwen3.8-27b";
        co[0] = cl_nomodel;
        co[1] = ji;
        colist.len = 2;
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " co-authored-by=[Claude <noreply@anthropic.com>]");
        /* A byte after the address. */
        co[0] = cl_tail;
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " co-authored-by=[Claude X <noreply@anthropic.com> ]");
        /* Not "Claude " at all: an ordinary line without <ADDR>. */
        co[0] = not_cl;
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why, " co-authored-by=[Claudette X <noreply@anthropic.com>]");
        /* Two bad lines and a good one: the two, in order, | between. */
        co[0] = cl_addr;
        co[1] = not_cl;
        jc_hp_gateledger_reasons(&c, addr, why, sizeof why);
        JC_CHECK_STR(why,
                     " co-authored-by=[Claude Opus 5.5 <ops@example.com>|"
                     "Claudette X <noreply@anthropic.com>]");
        /* A bad Claude line is not the supervisor's shape. */
        co[0] = cl_addr;
        colist.len = 1;
        JC_CHECK(jc_hp_gateledger_dd6_guard(&c, addr) == 0);
    }
}
