/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* jc_config.c - JSON configuration loading (see jc_config.h). */

#include "jc_config.h"
#include "jc_jsonc.h"
#include "jc_json.h"
#include "jc_eventlog.h"
#include "jc_http.h"     /* JC_HTTP_*_DEFAULT: the built-in timeout tier */
#include "jc_snprintf.h"
#include "jc_log.h"
#include "jc_perm.h"
#include "jc_proc.h"           /* M1043-a: jc_proc_secret_env_add's charset rule */
#include "jc_str.h"
#include "jc_config_trust.h"   /* M851 */
#include "jc_path.h"
#include "jc_sha256.h"

#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <sys/stat.h>   /* M1114: the config path's follow-stat guard */

/* def-415: read a FENCE key (the operator's decision of 2026-11-17, "an
 * unreadable value on a fence key closes the fence, and jichi says so").
 *
 *   absent      -> *field is left as it is (the caller's "auto").
 *   readable    -> 0 or 1, by the lenient reader (true/false, 1/0, yes/no,
 *                  on/off), as before.
 *   unreadable  -> 1, the fence ON, in every mode; `bad` keeps the value as
 *                  written and one warning names the key, the value and the
 *                  reading.
 *
 * Until 2026-11-26 the third case took the lenient reader's fallback, 0, behind
 * a presence test: `"pathFence": "ture"` turned the fence OFF in every mode,
 * where leaving the key out means "on under --auto". A typo meant as `true`
 * opened a boundary. Not built here, and still owed by def-415: the strictness
 * key (`refuse`), the telemetry event, the lint, and the other fence keys
 * (`readonly` in spawn_subagent, the agent-profile keys). */
static void cfg_read_fence_key(const cJSON *root, const char *key, int *field,
                               char *bad, jc_size badcap)
{
    cJSON *item = cJSON_GetObjectItem(root, key);
    char *txt;
    jc_size i = 0;
    int v;

    if (item == NULL) {
        return;
    }
    v = jc_json_get_bool_lenient(root, key, -2);
    if (v != -2) {
        *field = v ? 1 : 0;
        bad[0] = '\0';
        return;
    }
    *field = 1;
    txt = cJSON_PrintUnformatted(item);
    if (txt != NULL) {
        /* ASCII only into the note: a cut can then never split a character. */
        for (i = 0; txt[i] != '\0' && i + 1 < badcap; i++) {
            bad[i] = ((unsigned char)txt[i] >= 0x20 && (unsigned char)txt[i] < 0x7f)
                         ? txt[i] : '?';
        }
        free(txt);
    }
    if (i == 0) {
        bad[i++] = '?';
    }
    bad[i] = '\0';
    jc_logf(JC_LOG_WARN,
            "config: \"%s\" has a value jichi cannot read as true or false "
            "(%s); it is read as ON, the safe side. Write true or false.",
            key, bad);
}

/* The same decision for a key that is a MARK on one entry of a list: `kinetic`
 * on a user tool or an MCP server. The mark is what puts the kinetic gate in
 * front of the tool, so:
 *   absent      -> 0, not marked
 *   readable    -> the value
 *   unreadable  -> 1, MARKED, and one warning names the entry and the key.
 * Until 2026-11-28 the third case was the lenient reader's fallback, 0:
 * `"kinetic": "ture"` on a motor tool ran the motor under --auto, with no
 * prompt and no audit line (tests/smoke/kinetic.sh scenario J). */
static int cfg_read_guard_key(const cJSON *o, const char *key,
                              const char *what, const char *name)
{
    int v;

    if (cJSON_GetObjectItem(o, key) == NULL) {
        return 0;
    }
    v = jc_json_get_bool_lenient(o, key, -2);
    if (v != -2) {
        return v ? 1 : 0;
    }
    jc_logf(JC_LOG_WARN,
            "config: %s \"%s\": \"%s\" has a value jichi cannot read as true "
            "or false; it is read as true, the guarded side. Write true or "
            "false.", what, (name != NULL && name[0] != '\0') ? name : "?", key);
    return 1;
}


/* JICHI NAMES NO COMPANY'S HOST (the operator's decision of 2026-11-28).
 *
 * Until M709 a model entry with no address got api.anthropic.com, whatever it
 * said. M709 kept an address for a provider the user NAMED, "a convenience for
 * a decision already taken": `"provider": "openai"` without "apiBase" went to
 * that vendor's own host. But "provider" is the wire dialect, and most
 * endpoints that speak "openai" are not that company's. The function that did
 * it, jc_config_default_base, is gone: an entry states its "apiBase", and
 * jc_config_provider_problem below says so on every surface when it does not.
 * Measured before the removal: 0 of 58 entries in the tree's configuration
 * files and 0 of 37 in the operator's own relied on it. */

/* NO HOUSE KEY (M718, plan D4). Until M718, `resolve_key` fell back to
 * OPENAI_API_KEY for "openai" and to ANTHROPIC_API_KEY for EVERYTHING ELSE -- an
 * unset provider and an unrecognised one included -- and sent it to whatever
 * endpoint the entry named. The M713 review read that from the code and could not
 * reproduce it (its loopback probe was refused); tests/smoke/no_house_key.sh did:
 * an entry naming no provider sent `x-api-key: <ANTHROPIC_API_KEY>` to the mock.
 * The operator's decision (2026-09-23) is the strict one: a vendor's variable
 * goes to that vendor's own endpoint and nowhere else unless the config says so.
 * A refused request costs one config line and can be undone; a key sent to the
 * wrong host cannot. */
const char *jc_config_vendor_key_env(const char *provider)
{
    if (provider == NULL) {
        return NULL;
    }
    if (strcmp(provider, "openai") == 0) {
        return "OPENAI_API_KEY";
    }
    if (strcmp(provider, "anthropic") == 0) {
        return "ANTHROPIC_API_KEY";
    }
    return NULL;
}

const char *jc_config_vendor_host(const char *provider)
{
    if (provider == NULL) {
        return NULL;
    }
    if (strcmp(provider, "openai") == 0) {
        return "api.openai.com";
    }
    if (strcmp(provider, "anthropic") == 0) {
        return "api.anthropic.com";
    }
    return NULL;
}

/* 1 when `url` is https://HOST[:443][/...] with HOST equal to `host` (ASCII
 * case-insensitive) and no userinfo. Deliberately narrower than a URL parser:
 * anything unusual -- another scheme, a userinfo part, another port, a trailing
 * dot -- reads as "not the vendor's endpoint", because the cost of a false "no"
 * is one config line and the cost of a false "yes" is a key sent somewhere. The
 * authority ends at '/', '?' or '#', so `https://api.openai.com@evil.example/`
 * is refused for its '@' and `https://api.openai.com.evil.example` for its host. */
static int is_vendor_endpoint(const char *url, const char *host)
{
    const char *p;
    const char *end;
    const char *colon = NULL;
    const char *q;
    jc_size hlen;
    jc_size i;

    if (url == NULL || host == NULL) {
        return 0;
    }
    for (i = 0; i < 8; i++) {                /* "https://" */
        if (url[i] == '\0' ||
            tolower((unsigned char)url[i]) != (unsigned char)"https://"[i]) {
            return 0;
        }
    }
    p = url + 8;
    end = p;
    while (*end != '\0' && *end != '/' && *end != '?' && *end != '#') {
        end++;
    }
    for (q = p; q < end; q++) {
        if (*q == '@') {
            return 0;
        }
        if (*q == ':') {
            colon = q;
        }
    }
    if (colon != NULL) {
        if ((jc_size)(end - colon) != 4 || strncmp(colon, ":443", 4) != 0) {
            return 0;
        }
        end = colon;
    }
    hlen = strlen(host);
    if ((jc_size)(end - p) != hlen) {
        return 0;
    }
    for (i = 0; i < hlen; i++) {
        if (tolower((unsigned char)p[i]) != tolower((unsigned char)host[i])) {
            return 0;
        }
    }
    return 1;
}

int jc_config_is_vendor_endpoint(const char *vendor, const char *api_base)
{
    const char *host = jc_config_vendor_host(vendor);
    return host != NULL && is_vendor_endpoint(api_base, host);
}

/* The sentence for a config that names no model at all -- doctor's FAIL, the
 * refused turn and `config validate` print this one text (M709; shared at M718
 * so the three cannot drift apart). */
const char *jc_config_no_model_advice_cfg(const struct jc_config *c)
{
    jc_size i;
    if (c != NULL && c->project_trust == JC_PROJ_TRUST_UNTRUSTED) {
        for (i = 0; i < c->project_ignored.len; i++) {
            const char *s =
                *(char **)jc_vec_at((struct jc_vec *)&c->project_ignored, i);
            if (s != NULL && (strncmp(s, "models:", 7) == 0 ||
                              strncmp(s, "model:", 6) == 0)) {
                return "this directory's project config names a model, but it "
                       "is not trusted, so its models are not applied -- run "
                       "`jichi doctor` to see what it would do, then "
                       "`jichi trust` here to apply it";
            }
        }
    }
    return jc_config_no_model_advice();
}

const char *jc_config_no_model_advice(void)
{
    return "jichi chooses no provider and no model for you. Run `jichi setup`, "
           "or set \"provider\", \"model\" and \"apiBase\" on a model entry. Any "
           "OpenAI-compatible endpoint works, a local server included -- "
           "docs/CONFIG_TUTORIAL.md walks through it.";
}

/* NO HOUSE DIALECT (M718). `jc_provider_create` used to guess the wire dialect
 * from the model id ("gpt" or "openai" in it => OpenAI) and default to
 * Anthropic's -- so `"provider": "ollama"`, Continue's own word and the one
 * jichi's audience brings, spoke the Anthropic dialect to an Ollama server. It
 * now refuses, and this is the sentence it refuses with, written once so the run,
 * doctor and `config validate` cannot drift apart (the M688 argument). */
int jc_config_provider_problem(const struct jc_model_cfg *m, char *buf,
                               jc_size cap)
{
    const char *name;
    const char *fix = "\"provider\" is the wire dialect, and jichi does not "
                      "guess it: \"openai\" for any OpenAI-compatible server "
                      "(a local server, LM Studio, Ollama, vLLM, a gateway), "
                      "\"anthropic\" for the Anthropic Messages API.";
    name = (m == NULL) ? "(none)"
         : (m->name != NULL && m->name[0] != '\0') ? m->name
         : (m->model != NULL && m->model[0] != '\0') ? m->model : "(unnamed)";
    if (m != NULL && m->provider != NULL &&
        (strcmp(m->provider, "openai") == 0 ||
         strcmp(m->provider, "anthropic") == 0)) {
        /* The dialect is one jichi speaks. It still needs somewhere to speak
         * it (2026-11-28): jichi supplies no company's address. */
        if (m->api_base != NULL && m->api_base[0] != '\0') {
            return 0;
        }
        if (buf != NULL && cap > 0) {
            jc_snprintf(buf, cap, "model \"%s\" states no \"apiBase\". jichi "
                        "names no company's address: add the address of your "
                        "endpoint to the entry, for example \"apiBase\": "
                        "\"http://localhost:1234/v1\" for a server on this "
                        "machine, or your gateway's.", name);
        }
        return 1;
    }
    if (buf != NULL && cap > 0) {
        if (m == NULL || m->provider == NULL || m->provider[0] == '\0') {
            jc_snprintf(buf, cap, "model \"%s\" names no provider. %s", name,
                        fix);
        } else {
            jc_snprintf(buf, cap, "model \"%s\" has provider \"%s\", which is "
                        "not a wire dialect jichi speaks. %s", name,
                        m->provider, fix);
        }
    }
    return 1;
}

/* NO MODEL IS EVER SUBSTITUTED. A model id names what a run will spend money
 * on, and a hardcoded fallback is a stale claim by construction -- newer ids
 * exist already, and the one this function used to return was a priced frontier
 * model. If the config names no model, the config names no model, and every
 * surface says so instead of inventing one (M709). */

/* Resolve the API key: a literal "apiKey", else the variable "apiKeyEnv"
 * names. Nothing else. */
static char *resolve_key(const cJSON *model, struct jc_arena *a)
{
    const char *literal;
    const char *env_name;
    const char *val;

    literal = jc_json_get_str(model, "apiKey", NULL);
    if (literal != NULL && literal[0] != '\0') {
        return jc_arena_strdup(a, literal);
    }
    env_name = jc_json_get_str(model, "apiKeyEnv", NULL);
    if (env_name != NULL) {
        val = getenv(env_name);
        if (val != NULL && val[0] != '\0') {
            return jc_arena_strdup(a, val);
        }
    }
    /* NO KEY BY CONVENTION (the operator's decision of 2026-11-28). Until
     * M718 this was `openai ? OPENAI_API_KEY : ANTHROPIC_API_KEY`, sent
     * wherever the entry pointed; M718 kept it for the named vendor's own
     * endpoint only. It is gone: an environment variable is a key when the
     * configuration NAMES it, and never because of what it is called. */
    return NULL;
}

/* Determine the config path per the documented resolution order. */
static jc_status resolve_path(const char *path_or_null, char *buf, jc_size cap)
{
    const char *env;

    if (path_or_null != NULL && path_or_null[0] != '\0') {
        jc_snprintf(buf, cap, "%s", path_or_null);
        return JC_OK;
    }
    env = getenv("JC_CONFIG");
    if (env != NULL && env[0] != '\0') {
        jc_snprintf(buf, cap, "%s", env);
        return JC_OK;
    }
    /* Project-local dev config (git-ignored under local/), picked up
     * automatically when running inside a project that has one. */
    if (jc_file_exists("local/config.json")) {
        jc_snprintf(buf, cap, "%s", "local/config.json");
        return JC_OK;
    }
    jc_snprintf(buf, cap, "%s/.jichi", jc_home_dir());
    return JC_OK;
}

/* Deep-copy a cJSON node using only the in-tree subset's public API (the stub
 * has no cJSON_Duplicate). Handles the value types a config uses. */
static cJSON *config_json_dup(const cJSON *n)
{
    if (n == NULL) {
        return NULL;
    }
    if (cJSON_IsObject(n)) {
        cJSON *o = cJSON_CreateObject();
        const cJSON *it;
        for (it = n->child; it != NULL; it = it->next) {
            if (it->string != NULL) {
                cJSON_AddItemToObject(o, it->string, config_json_dup(it));
            }
        }
        return o;
    }
    if (cJSON_IsArray(n)) {
        cJSON *arr = cJSON_CreateArray();
        const cJSON *it;
        for (it = n->child; it != NULL; it = it->next) {
            cJSON_AddItemToArray(arr, config_json_dup(it));
        }
        return arr;
    }
    if (cJSON_IsString(n)) {
        return cJSON_CreateString(n->valuestring != NULL ? n->valuestring : "");
    }
    if (cJSON_IsNumber(n)) {
        return cJSON_CreateNumber(n->valuedouble);
    }
    if (cJSON_IsBool(n)) {
        return cJSON_CreateBool(cJSON_IsTrue(n) ? 1 : 0);
    }
    return cJSON_CreateNull();
}

/* Overlay `overlay` onto `base` in place (project overlays global). For each
 * overlay key: two arrays are UNIONED with overlay (project) items first (so a
 * project model/alias/doc takes precedence and index-0/active resolution
 * prefers it), then the base (global) items; any other value REPLACES the base
 * key (project scalars win). `overlay` is left intact (items are deep-copied).
 * Public (declared in jc_config.h) so it can be unit-tested directly. */
void jc_config_merge_json(cJSON *base, const cJSON *overlay)
{
    const cJSON *ov;
    if (base == NULL || overlay == NULL) {
        return;
    }
    for (ov = overlay->child; ov != NULL; ov = ov->next) {
        cJSON *ex;
        if (ov->string == NULL) {
            continue;
        }
        ex = cJSON_GetObjectItemCaseSensitive(base, ov->string);
        if (ex != NULL && cJSON_IsArray(ex) && cJSON_IsArray(ov)) {
            cJSON *merged = cJSON_CreateArray();
            const cJSON *it;
            if (merged == NULL) {
                continue;
            }
            for (it = ov->child; it != NULL; it = it->next) {
                cJSON_AddItemToArray(merged, config_json_dup(it));
            }
            for (it = ex->child; it != NULL; it = it->next) {
                cJSON_AddItemToArray(merged, config_json_dup(it));
            }
            cJSON_ReplaceItemInObject(base, ov->string, merged);
        } else if (ex != NULL) {
            cJSON_ReplaceItemInObject(base, ov->string, config_json_dup(ov));
        } else {
            cJSON_AddItemToObject(base, ov->string, config_json_dup(ov));
        }
    }
}

/* Parse the config JSON from `path` (arena-read). NULL on missing/unreadable/
 * malformed (logged); caller owns the returned cJSON. */
static cJSON *config_parse_file(const char *path, struct jc_arena *a)
{
    char *text;
    jc_size text_len = 0;
    cJSON *root;
    struct stat st;
    if (!jc_file_exists(path)) {
        return NULL; /* absent is not an error: the caller falls back */
    }
    /* M1114 (SV:2220 #1, D-33 at the CONFIG choke): a non-regular file at
     * the config path would block jc_read_file's fopen until the run's
     * deadline; the lead measured rc=124 with a planted FIFO at
     * local/config.json. Same following-stat idiom as M1108/M1110-b: stat
     * (not lstat), so a SYMLINK that resolves to a regular config still
     * reads, and a symlink to a FIFO is caught; a missing or broken link
     * gives stat != 0 and falls through, unchanged. This one site covers
     * BOTH chokes -- the project (local/config.json) and the global
     * (~/.jichi) read through here. NULL, so the project/global caller
     * falls back (to the other file or the built-in defaults) and an
     * explicit --config takes the config-load error path -- never a hang.
     *
     * M1114-b (the M1108-b pattern, at the config choke): give each shape
     * its TRUE text. The M1114 message's parenthetical "(FIFO/device/
     * socket)" is FALSE for a directory -- a directory is neither a FIFO
     * nor a device nor a socket. So a directory keeps the M198 message it
     * always had ("config path is a directory, not a file"), and a
     * FIFO/device/socket (the M1114 case) gets the non-regular text. This
     * guard now owns ALL non-regular shapes (a directory is caught here,
     * before jc_read_file); the M198 jc_is_dir re-check that used to live in
     * the jc_read_file-failure branch below is dead for a directory and was
     * removed (that branch now names a present-but-unreadable REGULAR file).
     */
    if (stat(path, &st) == 0 && !S_ISREG(st.st_mode)) {
        if (S_ISDIR(st.st_mode)) {
            jc_logf(JC_LOG_ERROR,
                    "config path is a directory, not a file: %s", path);
        } else {
            jc_logf(JC_LOG_ERROR,
                    "config path is a non-regular file (FIFO/device/socket); "
                    "not read: %s",
                    path);
        }
        return NULL;
    }
    if (jc_read_file(path, &text, &text_len, a) != JC_OK) {
        /* Present but unreadable: name the cause here, at the chokepoint that
         * knows it (a regular config jc_read_file refused -- permission, over
         * JC_READ_FILE_MAX, a simulated JC_FAULT_READ -- since the DIRECTORY
         * shape is now caught by the M1114-b guard above, before the read).
         * M198 made jc_read_file REJECT a directory rather than return an
         * empty string -- turning a silent wrong answer into an error -- and
         * this branch used to name that cause by re-checking jc_is_dir; the
         * M1114-b guard now owns every non-regular shape (and a directory
         * keeps M198's message, emitted there), so that re-check is dead and
         * was removed rather than left as an unreachable fallback. */
        jc_logf(JC_LOG_ERROR, "config file unreadable: %s", path);
        return NULL;
    }
    /* A 0-byte config is not malformed JSON, it is empty, and the message
     * says which (card [115]). The operator decided in SV:1128 that the
     * refusal and the exit code STAY -- an empty global config keeps
     * refusing and is not read as absent -- and only the text changes: the
     * M1114-b pattern, each shape its true text. A file of whitespace or
     * comments only has bytes, so it is still "malformed" below. */
    if (text_len == 0) {
        jc_logf(JC_LOG_ERROR, "config file is empty (0 bytes): %s -- write {} "
                "or remove it", path);
        return NULL;
    }
    /* JSONC, because that is what the documentation has always shown. Fifteen
     * config examples across docs/ and README.md carry // comments inside a
     * ```jsonc fence -- CONFIG_TUTORIAL.md twice -- and every one of them was
     * unpasteable: the parser rejects a comment and the reader got only
     * "malformed config JSON" with nothing naming the comment (M459).
     *
     * The machinery already existed and was already trusted: jc_jsonc_strip is
     * unit-tested and is what jichi uses to read Claude Code configs and
     * workflow files. Only jichi's OWN config never got it, which is the
     * awkward shape -- lenient with other tools' files, strict with its own.
     *
     * A strict widening: every config that parsed before still parses, since
     * stripping comments and trailing commas from a file that has neither is
     * the identity. */
    {
        char *clean = jc_jsonc_strip(text, a);
        if (clean != NULL) {
            text = clean;
        }
    }
    root = jc_json_parse(text);
    if (root == NULL) {
        jc_logf(JC_LOG_ERROR, "malformed config JSON: %s", path);
    }
    return root;
}

unsigned jc_config_role_flag(const char *name)
{
    if (name == NULL) {
        return 0u;
    }
    if (strcmp(name, "chat") == 0) {
        return JC_ROLE_CHAT;
    }
    if (strcmp(name, "edit") == 0) {
        return JC_ROLE_EDIT;
    }
    if (strcmp(name, "autocomplete") == 0) {
        return JC_ROLE_AUTOCOMPLETE;
    }
    if (strcmp(name, "embed") == 0) {
        return JC_ROLE_EMBED;
    }
    if (strcmp(name, "rerank") == 0) {
        return JC_ROLE_RERANK;
    }
    if (strcmp(name, "summarize") == 0) {
        return JC_ROLE_SUMMARIZE;
    }
    if (strcmp(name, "apply") == 0) {
        return JC_ROLE_APPLY;
    }
    if (strcmp(name, "image") == 0) {
        return JC_ROLE_IMAGE;
    }
    if (strcmp(name, "audio") == 0) {
        return JC_ROLE_AUDIO;
    }
    if (strcmp(name, "transcribe") == 0) {
        return JC_ROLE_TRANSCRIBE;
    }
    return 0u;
}

/* OR together the role flags named in a JSON "roles" string array. */
static unsigned parse_roles(const cJSON *model)
{
    cJSON *roles = cJSON_GetObjectItem(model, "roles");
    cJSON *r;
    unsigned mask = 0u;

    if (!cJSON_IsArray(roles)) {
        return 0u;
    }
    cJSON_ArrayForEach(r, roles) {
        if (cJSON_IsString(r) && r->valuestring != NULL) {
            mask |= jc_config_role_flag(r->valuestring);
        }
    }
    return mask;
}

/* Normalise a raw timeout value: any negative becomes -1 (unset); 0 stays
 * (explicitly disabled); otherwise the whole number of seconds. */
static long clamp_timeout(double v)
{
    /* A config can say 1e300. The conversion of such a double to long is
     * undefined (finding F28 of the review of 2026-11-24): a sanitizer build
     * reported it here for timeouts.connect, and on x86-64 the value became
     * LONG_MIN, read as "unset". The clamp makes it LONG_MAX, a timeout that
     * never fires, which is what a number that large asks for. */
    long n = jc_json_clamp_long(v);
    return n < 0 ? -1 : n;
}

/* M1006: case-insensitive whole-string equality with a lowercase literal.
 * The strictness dial is read leniently, so "Refuse" and "refuse" mean the
 * same mode; the comparison must not depend on the operator's case. */
static int jc_ci_eq(const char *s, const char *lit)
{
    while (*s != '\0' && *lit != '\0') {
        char c = *s;
        if (c >= 'A' && c <= 'Z') {
            c = (char)(c - 'A' + 'a');
        }
        if (c != *lit) {
            return 0;
        }
        s++;
        lit++;
    }
    return *s == '\0' && *lit == '\0';
}

/* Parse a "timeouts" object (connect/stall/request, in seconds) into `t`,
 * resetting it first so an absent block/key leaves -1 (unset). */
static void parse_timeouts(const cJSON *obj, struct jc_timeouts_cfg *t)
{
    t->connect = -1;
    t->stall = -1;
    t->request = -1;
    if (!cJSON_IsObject(obj)) {
        return;
    }
    t->connect = clamp_timeout(jc_json_get_num(obj, "connect", -1.0));
    t->stall = clamp_timeout(jc_json_get_num(obj, "stall", -1.0));
    t->request = clamp_timeout(jc_json_get_num(obj, "request", -1.0));
}

/* Parse one model object (from "model" or an element of "models"). When
 * `model` is NULL a sensible default model is produced. */
static void parse_model(const cJSON *model, struct jc_model_cfg *out,
                        struct jc_arena *a)
{
    const char *prov;
    const char *s;

    memset(out, 0, sizeof(*out));

    prov = jc_json_get_str(model, "provider", NULL);
    if (prov == NULL) {
        prov = getenv("JC_PROVIDER");
    }
    /* M709: no house vendor. An unset provider stays unset, and the surfaces
     * that need one say so rather than picking. */
    out->provider = (prov != NULL && prov[0] != '\0')
                        ? jc_arena_strdup(a, prov) : NULL;

    s = jc_json_get_str(model, "model", NULL);
    out->model_defaulted = (s == NULL) ? 1 : 0;      /* M505; M709: no id is substituted */
    out->model = (s != NULL) ? jc_arena_strdup(a, s) : NULL;

    s = jc_json_get_str(model, "apiBase", NULL);
    out->api_base = (s != NULL && s[0] != '\0') ? jc_arena_strdup(a, s) : NULL;

    s = jc_json_get_str(model, "name", NULL);
    out->name = (s != NULL) ? jc_arena_strdup(a, s) : NULL;

    s = jc_json_get_str(model, "description", NULL);
    out->description = (s != NULL) ? jc_arena_strdup(a, s) : NULL;

    out->api_key = resolve_key(model, a);
    {
        const char *lit = jc_json_get_str(model, "apiKey", NULL);
        const char *envn = jc_json_get_str(model, "apiKeyEnv", NULL);
        out->api_key_literal = (lit != NULL && lit[0] != '\0');
        out->api_key_env = (envn != NULL && envn[0] != '\0')
                           ? jc_arena_strdup(a, envn) : NULL;
    }
    out->temperature = jc_json_get_num(model, "temperature", -1.0);
    out->max_tokens = jc_json_clamp_long(jc_json_get_num(model, "maxTokens", 0.0));
    out->input_cost = jc_json_get_num(model, "inputCostPer1M", 0.0);
    out->output_cost = jc_json_get_num(model, "outputCostPer1M", 0.0);
    out->cache_read_cost = jc_json_get_num(model, "cacheReadCostPer1M", 0.0);
    out->cache_write_cost = jc_json_get_num(model, "cacheWriteCostPer1M", 0.0);
    out->context_limit = jc_json_clamp_long(jc_json_get_num(model, "contextLength", 0.0));
    out->roles = parse_roles(model);
    out->vision = jc_json_get_bool_lenient(model, "vision", 0);
    /* M949: per-model opt-in for the text-call recovery pass. Model-written
     * JSON, read leniently like every other human/model config boolean. */
    out->text_tool_calls =
        jc_json_get_bool_lenient(model, "textToolCalls", 0);
    /* M149: tool-calling capability. "native" (default) | "none" | "text"
     * (M949: the reserved value, now live -- tools are advertised and the
     * recovery pass runs; equivalent to "textToolCalls": true). */
    {
        const char *tc = jc_json_get_str(model, "toolCalling", "native");
        if (strcmp(tc, "none") == 0) {
            out->tool_calling = 1;
        } else {
            if (strcmp(tc, "text") == 0) {
                out->tool_calling = 0;
                out->text_tool_calls = 1;
            } else {
                if (strcmp(tc, "native") != 0) {
                    jc_logf(JC_LOG_WARN, "config: toolCalling \"%s\" is "
                            "unknown; treating as \"native\"", tc);
                }
                out->tool_calling = 0;
            }
        }
    }
    /* Per-model "promptCache" is a raw override: -1 unset (inherit the global)
     * / 0 off / 1 on. The effective prompt_cache is resolved later by
     * jc_config_resolve_prompt_cache (M31d). Provisional effective = on. */
    out->prompt_cache_cfg =
        (jc_json_get_obj(model, "promptCache") != NULL)
            ? (jc_json_get_bool_lenient(model, "promptCache", 1) ? 1 : 0)
            : -1;
    out->prompt_cache = 1;
    s = jc_json_get_str(model, "fallback", NULL);
    out->fallback = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    parse_timeouts(jc_json_get_obj(model, "timeouts"), &out->timeouts);
}

static void push_model(struct jc_config *out, const cJSON *model,
                       struct jc_arena *a)
{
    struct jc_model_cfg cfg;
    parse_model(model, &cfg, a);
    jc_vec_push(&out->models, &cfg);
}

/* Append the strings of a JSON string array to `vec` (of char*), each copied
 * into the arena. A non-array `item` leaves `vec` empty. */
static void parse_str_array(const cJSON *item, struct jc_vec *vec,
                            struct jc_arena *a)
{
    cJSON *e;
    if (!cJSON_IsArray(item)) {
        return;
    }
    cJSON_ArrayForEach(e, item) {
        if (cJSON_IsString(e) && e->valuestring != NULL) {
            char *copy = jc_arena_strdup(a, e->valuestring);
            jc_vec_push(vec, &copy);
        }
    }
}

/* Append "KEY=VALUE" entries from a JSON object's string members to `vec`. */
static void parse_env_object(const cJSON *obj, struct jc_vec *vec,
                             struct jc_arena *a)
{
    cJSON *e;
    if (!cJSON_IsObject(obj)) {
        return;
    }
    cJSON_ArrayForEach(e, obj) {
        if (cJSON_IsString(e) && e->valuestring != NULL && e->string != NULL) {
            jc_size n = strlen(e->string) + 1 + strlen(e->valuestring) + 1;
            char *kv = (char *)jc_arena_alloc(a, n);
            if (kv != NULL) {
                jc_snprintf(kv, n, "%s=%s", e->string, e->valuestring);
                jc_vec_push(vec, &kv);
            }
        }
    }
}

/* Parse an approval-policy field, which is either a string array of tool
 * names, the string "*", or a boolean (the latter two meaning "all").
 *
 * M843 (PAR-3): the boolean is read LENIENTLY -- 1, "true", "on" and "yes"
 * mean all -- because a human writes the config (CLAUDE.md's M519 rule). It
 * used to accept only a JSON `true`, so `"deny": 1` read as absent and the
 * fence did not apply: with a real model and --auto, write_file wrote. This
 * reader also serves the widening fields (`permissions.allow`,
 * `autoApprove`); the rule is who wrote the JSON, not which way it points, so
 * `"allow": 1` now means allow-all, as its writer meant. Prose still reads as
 * "not all". */
static void parse_policy_field(const cJSON *srv, const char *key,
                               struct jc_vec *list, int *all,
                               struct jc_arena *a)
{
    cJSON *item = jc_json_get_obj(srv, key);
    *all = 0;
    if (cJSON_IsArray(item)) {
        parse_str_array(item, list, a);
    } else if (cJSON_IsString(item) && item->valuestring != NULL &&
               strcmp(item->valuestring, "*") == 0) {
        *all = 1;
    } else if (item != NULL) {
        *all = jc_json_get_bool_lenient(srv, key, 0);
    }
}

/* Parse one element of the "mcpServers" array. Unnamed entries are skipped. */
static void push_mcp_server(struct jc_config *out, const cJSON *srv,
                            struct jc_arena *a)
{
    struct jc_mcp_server_cfg cfg;
    const char *s;

    if (!cJSON_IsObject(srv)) {
        return;
    }
    memset(&cfg, 0, sizeof(cfg));
    jc_vec_init(&cfg.args, sizeof(char *));
    jc_vec_init(&cfg.env, sizeof(char *));
    jc_vec_init(&cfg.headers, sizeof(char *));
    jc_vec_init(&cfg.auto_approve, sizeof(char *));
    jc_vec_init(&cfg.deny, sizeof(char *));

    s = jc_json_get_str(srv, "name", NULL);
    cfg.name = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    s = jc_json_get_str(srv, "command", NULL);
    cfg.command = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    s = jc_json_get_str(srv, "url", NULL);
    cfg.url = (s != NULL) ? jc_arena_strdup(a, s) : NULL;

    s = jc_json_get_str(srv, "type", NULL);
    if (s == NULL) {
        s = (cfg.url != NULL) ? "http" : "stdio";
    }
    cfg.type = jc_arena_strdup(a, s);

    parse_str_array(jc_json_get_obj(srv, "args"), &cfg.args, a);
    parse_env_object(jc_json_get_obj(srv, "env"), &cfg.env, a);
    parse_str_array(jc_json_get_obj(srv, "headers"), &cfg.headers, a);
    parse_policy_field(srv, "autoApprove", &cfg.auto_approve,
                       &cfg.auto_approve_all, a);
    parse_policy_field(srv, "deny", &cfg.deny, &cfg.deny_all, a);
    /* M163a; def-415: an unreadable mark is read as kinetic. */
    cfg.kinetic = cfg_read_guard_key(srv, "kinetic", "MCP server", cfg.name);

    if (cfg.name == NULL || cfg.name[0] == '\0') {
        jc_logf(JC_LOG_WARN, "mcpServers: skipping entry with no name");
        jc_vec_free(&cfg.args);
        jc_vec_free(&cfg.env);
        jc_vec_free(&cfg.headers);
        jc_vec_free(&cfg.auto_approve);
        jc_vec_free(&cfg.deny);
        return;
    }
    jc_vec_push(&out->mcp_servers, &cfg);
}

/* Parse one element of the "docs" array (M34a): {name, path} or {name, url}
 * (M51), the url source optionally carrying type "rss"/"atom"/"feed" to read it
 * as an RSS/Atom feed (W4). An entry needs a name and exactly one of path/url; it
 * is skipped with a warning otherwise. */
static void push_docs(struct jc_config *out, const cJSON *d, struct jc_arena *a)
{
    struct jc_docs_cfg cfg;
    const char *name = jc_json_get_str(d, "name", NULL);
    const char *path = jc_json_get_str(d, "path", NULL);
    const char *url = jc_json_get_str(d, "url", NULL);

    if (!cJSON_IsObject(d)) {
        return;
    }
    if (name == NULL || name[0] == '\0' ||
        ((path == NULL || path[0] == '\0') && (url == NULL || url[0] == '\0'))) {
        jc_logf(JC_LOG_WARN, "docs: skipping entry with no name/path or url");
        return;
    }
    cfg.name = jc_arena_strdup(a, name);
    cfg.path = (path != NULL && path[0] != '\0') ? jc_arena_strdup(a, path)
                                                 : NULL;
    cfg.url = (url != NULL && url[0] != '\0') ? jc_arena_strdup(a, url) : NULL;
    {
        const char *type = jc_json_get_str(d, "type", NULL);
        cfg.feed = (type != NULL &&
                    (strcmp(type, "rss") == 0 || strcmp(type, "atom") == 0 ||
                     strcmp(type, "feed") == 0)) ? 1 : 0;
    }
    jc_vec_push(&out->docs, &cfg);
}

/* Parse one element of the "aliases" array (#6): {name, type, value|path|url|
 * host|env|cmd|text}. The value is read from the type-appropriate key (falling
 * back to a generic "value"). key/token entries are secrets (env or cmd). */
static void push_alias(struct jc_config *out, const cJSON *d, struct jc_arena *a)
{
    struct jc_alias_cfg cfg;
    const char *name = jc_json_get_str(d, "name", NULL);
    const char *type = jc_json_get_str(d, "type", NULL);
    const char *env = jc_json_get_str(d, "env", NULL);
    const char *cmd = jc_json_get_str(d, "cmd", NULL);
    const char *val;

    if (!cJSON_IsObject(d) || name == NULL || name[0] == '\0' ||
        type == NULL || type[0] == '\0') {
        jc_logf(JC_LOG_WARN, "aliases: skipping entry with no name/type");
        return;
    }
    memset(&cfg, 0, sizeof cfg);
    cfg.name = jc_arena_strdup(a, name);
    cfg.type = jc_arena_strdup(a, type);
    cfg.is_secret = (strcmp(type, "key") == 0 || strcmp(type, "token") == 0);
    if (cfg.is_secret) {
        if (cmd != NULL && cmd[0] != '\0') {
            cfg.value = jc_arena_strdup(a, cmd);
            cfg.is_cmd = 1;
        } else if (env != NULL && env[0] != '\0') {
            cfg.value = jc_arena_strdup(a, env);
        } else {
            jc_logf(JC_LOG_WARN, "aliases: secret '%s' has no env/cmd", name);
            return;
        }
    } else {
        /* type-specific key, else a generic "value" */
        val = jc_json_get_str(d, "path", NULL);
        if (val == NULL) val = jc_json_get_str(d, "url", NULL);
        if (val == NULL) val = jc_json_get_str(d, "host", NULL);
        if (val == NULL) val = jc_json_get_str(d, "text", NULL);
        if (val == NULL) val = jc_json_get_str(d, "value", NULL);
        if (val == NULL || val[0] == '\0') {
            jc_logf(JC_LOG_WARN, "aliases: '%s' has no value", name);
            return;
        }
        cfg.value = jc_arena_strdup(a, val);
    }
    jc_vec_push(&out->aliases, &cfg);
}

/* Parse one element of the "lspServers" array. Unnamed/command-less entries are
 * skipped. */
static void push_lsp_server(struct jc_config *out, const cJSON *srv,
                            struct jc_arena *a)
{
    struct jc_lsp_server_cfg cfg;
    const char *s;

    if (!cJSON_IsObject(srv)) {
        return;
    }
    memset(&cfg, 0, sizeof(cfg));
    jc_vec_init(&cfg.args, sizeof(char *));
    jc_vec_init(&cfg.extensions, sizeof(char *));

    s = jc_json_get_str(srv, "name", NULL);
    cfg.name = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    s = jc_json_get_str(srv, "command", NULL);
    cfg.command = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    parse_str_array(jc_json_get_obj(srv, "args"), &cfg.args, a);
    parse_str_array(jc_json_get_obj(srv, "extensions"), &cfg.extensions, a);

    if (cfg.name == NULL || cfg.command == NULL || cfg.command[0] == '\0') {
        jc_logf(JC_LOG_WARN,
                "lspServers: skipping entry with no name/command");
        jc_vec_free(&cfg.args);
        jc_vec_free(&cfg.extensions);
        return;
    }
    jc_vec_push(&out->lsp_servers, &cfg);
}

/* Parse one element of the "tools" array (a user-defined tool). Entries with no
 * name, or with neither command nor shell, are skipped. */
static void push_user_tool(struct jc_config *out, const cJSON *t,
                           struct jc_arena *a)
{
    struct jc_user_tool_cfg cfg;
    const char *s;
    cJSON *schema;

    if (!cJSON_IsObject(t)) {
        return;
    }
    memset(&cfg, 0, sizeof(cfg));
    jc_vec_init(&cfg.args, sizeof(char *));
    jc_vec_init(&cfg.env, sizeof(char *));

    s = jc_json_get_str(t, "name", NULL);
    cfg.name = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    s = jc_json_get_str(t, "description", NULL);
    cfg.description = jc_arena_strdup(a, s != NULL ? s : "");
    s = jc_json_get_str(t, "command", NULL);
    cfg.command = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    s = jc_json_get_str(t, "shell", NULL);
    cfg.shell = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    parse_str_array(jc_json_get_obj(t, "args"), &cfg.args, a);
    parse_env_object(jc_json_get_obj(t, "env"), &cfg.env, a);
    cfg.timeout = jc_json_clamp_long(jc_json_get_num(t, "timeout", 0.0));
    cfg.readonly = jc_json_get_bool_lenient(t, "readonly", 0);
    cfg.kinetic = cfg_read_guard_key(t, "kinetic", "tool", cfg.name);
    if (cfg.kinetic && cfg.readonly) {
        /* A tool that actuates hardware is never a safe read. (M163a) */
        jc_logf(JC_LOG_WARN, "config: tool \"%s\" is kinetic; ignoring "
                "readonly:true (a kinetic tool is always mutating)",
                cfg.name != NULL ? cfg.name : "?");
        cfg.readonly = 0;
    }

    schema = jc_json_get_obj(t, "schema");
    if (cJSON_IsObject(schema)) {
        char *txt = jc_json_print(schema);
        if (txt != NULL) {
            cfg.schema_json = jc_arena_strdup(a, txt);
            free(txt);
        }
    }

    if (cfg.name == NULL || cfg.name[0] == '\0' ||
        (cfg.command == NULL && cfg.shell == NULL)) {
        jc_logf(JC_LOG_WARN,
                "tools: skipping entry with no name or no command/shell");
        jc_vec_free(&cfg.args);
        jc_vec_free(&cfg.env);
        return;
    }
    jc_vec_push(&out->user_tools, &cfg);
}

/* Map a hook event name to its enum, or -1. */
static int hook_event_index(const char *name)
{
    if (name == NULL) return -1;
    if (strcmp(name, "PreToolUse") == 0) return JC_HOOK_PRE_TOOL;
    if (strcmp(name, "PostToolUse") == 0) return JC_HOOK_POST_TOOL;
    if (strcmp(name, "UserPromptSubmit") == 0) return JC_HOOK_USER_PROMPT;
    if (strcmp(name, "Stop") == 0) return JC_HOOK_STOP;
    if (strcmp(name, "SessionStart") == 0) return JC_HOOK_SESSION_START;
    return -1;
}

/* Parse one command object ({command,args,shell,timeout}) into `cmds`. */
static void push_hook_cmd(struct jc_vec *cmds, const cJSON *c,
                          struct jc_arena *a)
{
    struct jc_hook_cmd_cfg cfg;
    const char *s;

    if (!cJSON_IsObject(c)) return;
    memset(&cfg, 0, sizeof(cfg));
    jc_vec_init(&cfg.args, sizeof(char *));
    s = jc_json_get_str(c, "command", NULL);
    cfg.command = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    s = jc_json_get_str(c, "shell", NULL);
    cfg.shell = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    parse_str_array(jc_json_get_obj(c, "args"), &cfg.args, a);
    cfg.timeout = jc_json_clamp_long(jc_json_get_num(c, "timeout", 0.0));
    if (cfg.command == NULL && cfg.shell == NULL) {
        jc_logf(JC_LOG_WARN, "hooks: skipping command with no command/shell");
        jc_vec_free(&cfg.args);
        return;
    }
    jc_vec_push(cmds, &cfg);
}

/* Parse one matcher object ({matcher,commands:[...]}) into the event vector. */
static void push_hook_matcher(struct jc_vec *ev, const cJSON *m,
                              struct jc_arena *a)
{
    struct jc_hook_matcher_cfg cfg;
    const char *s;
    cJSON *cmds;
    cJSON *c;

    if (!cJSON_IsObject(m)) return;
    memset(&cfg, 0, sizeof(cfg));
    jc_vec_init(&cfg.commands, sizeof(struct jc_hook_cmd_cfg));
    s = jc_json_get_str(m, "matcher", NULL);
    cfg.matcher = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
    cmds = jc_json_get_obj(m, "commands");
    if (cJSON_IsArray(cmds)) {
        cJSON_ArrayForEach(c, cmds) {
            push_hook_cmd(&cfg.commands, c, a);
        }
    }
    if (cfg.commands.len == 0) {
        jc_vec_free(&cfg.commands);
        return;
    }
    jc_vec_push(ev, &cfg);
}

/* Parse the top-level "hooks" object: { "<Event>": [ {matcher,commands}... ] }. */
static void parse_hooks(struct jc_config *out, const cJSON *hooks,
                        struct jc_arena *a)
{
    cJSON *ev;
    if (!cJSON_IsObject(hooks)) return;
    cJSON_ArrayForEach(ev, hooks) {
        int idx = hook_event_index(ev->string);
        cJSON *m;
        if (idx < 0 || !cJSON_IsArray(ev)) {
            if (idx < 0 && ev->string != NULL) {
                jc_logf(JC_LOG_WARN, "hooks: unknown event '%s' ignored",
                        ev->string);
            }
            continue;
        }
        cJSON_ArrayForEach(m, ev) {
            push_hook_matcher(&out->hooks.events[idx], m, a);
        }
    }
}

int jc_config_find_parent_project(char *out, jc_size cap)
{
    char dir[1024];
    char probe[1100];
    const char *home = jc_home_dir();
    int level;

    if (out == NULL || cap == 0) {
        return 0;
    }
    out[0] = '\0';
    if (jc_path_resolve(".", dir, sizeof dir) != JC_OK) {
        return 0;
    }
    for (level = 0; level < 40; level++) {
        char *slash = strrchr(dir, '/');
        static const char *const NAMES[] = { "local/config.json",
                                             ".jichi/config.json" };
        int k;

        if (slash == NULL || slash == dir) {
            return 0;                       /* the root: nothing above */
        }
        *slash = '\0';                      /* one directory up */
        if (home != NULL && strcmp(dir, home) == 0) {
            return 0;                       /* the home directory is no project */
        }
        for (k = 0; k < 2; k++) {
            int w = jc_snprintf(probe, sizeof probe, "%s/%s", dir, NAMES[k]);
            if (w > 0 && w < (int)sizeof probe && jc_file_exists(probe)) {
                w = jc_snprintf(out, cap, "%s", probe);
                if (w < 0 || w >= (int)cap) {
                    out[0] = '\0';          /* a cut path is another path */
                    return 0;
                }
                return 1;
            }
        }
    }
    return 0;
}

/* --- `config origin` ---------------------------------------------------------- */

/* Does this key's NAME say that its value is a secret? */
static int origin_key_is_secret(const char *key)
{
    static const char *const WORDS[] = { "key", "token", "secret", "password" };
    char low[96];
    jc_size n = strlen(key);
    jc_size i;

    if (n >= sizeof low) {
        n = sizeof low - 1;
    }
    for (i = 0; i < n; i++) {
        low[i] = (char)tolower((unsigned char)key[i]);
    }
    low[n] = '\0';
    if (n >= 3 && strcmp(low + n - 3, "env") == 0) {
        return 0;   /* apiKeyEnv: a variable's name, not a key */
    }
    for (i = 0; i < sizeof WORDS / sizeof WORDS[0]; i++) {
        if (strstr(low, WORDS[i]) != NULL) {
            return 1;
        }
    }
    return 0;
}

/* A value, short enough for one line. ASCII only, so a cut never splits a
 * character. */
static void origin_value(struct jc_sb *out, const char *key, const cJSON *v)
{
    if (v == NULL) {
        jc_sb_append(out, "(nothing)");
    } else if (cJSON_IsString(v) && v->valuestring != NULL) {
        const char *s = v->valuestring;
        char buf[72];
        jc_size i = 0;

        if (origin_key_is_secret(key)) {
            jc_sb_append(out, "(set, not shown)");
            return;
        }
        for (; s[i] != '\0' && i + 1 < sizeof buf - 3; i++) {
            buf[i] = ((unsigned char)s[i] >= 0x20 && (unsigned char)s[i] < 0x7f)
                         ? s[i] : '?';
        }
        buf[i] = '\0';
        jc_sb_append(out, "\"");
        jc_sb_append(out, buf);
        jc_sb_append(out, s[i] != '\0' ? "...\"" : "\"");
    } else if (cJSON_IsBool(v)) {
        jc_sb_append(out, cJSON_IsTrue(v) ? "true" : "false");
    } else if (cJSON_IsNumber(v)) {
        char *txt = cJSON_PrintUnformatted(v);
        jc_sb_append(out, txt != NULL ? txt : "?");
        free(txt);
    } else if (cJSON_IsArray(v)) {
        const cJSON *it;
        int n = cJSON_GetArraySize(v);
        int shown = 0;

        jc_sb_append_fmt(out, "[%d", n);
        /* The entries' names, where they have one (models, docs, ...). */
        for (it = v->child; it != NULL && shown < 8; it = it->next) {
            const char *nm = cJSON_IsObject(it) ? jc_json_get_str(it, "name", NULL)
                                                : NULL;
            if (nm == NULL) {
                break;
            }
            jc_sb_append(out, shown == 0 ? ": " : ", ");
            jc_sb_append(out, nm);
            shown++;
        }
        jc_sb_append(out, (shown > 0 && shown < n) ? ", ...]" : "]");
    } else if (cJSON_IsObject(v)) {
        jc_sb_append_fmt(out, "{%d setting(s)}", cJSON_GetArraySize(v));
    } else {
        jc_sb_append(out, "null");
    }
}

static void origin_line(struct jc_sb *out, const char *key, const cJSON *v,
                        const char *from)
{
    jc_sb_append_fmt(out, "  %s = ", key);
    origin_value(out, key, v);
    jc_sb_append(out, "   <- ");
    jc_sb_append(out, from);
    jc_sb_append(out, "\n");
}

jc_status jc_config_origins(const char *path_or_null, const char *only_key,
                            struct jc_sb *out, struct jc_arena *a)
{
    char path[1024];
    char ppath[1024];
    const char *jcenv = getenv("JC_CONFIG");
    int explicit_path = (path_or_null != NULL && path_or_null[0] != '\0') ||
                        (jcenv != NULL && jcenv[0] != '\0');
    cJSON *g = NULL;        /* the global file, or the one explicit file      */
    cJSON *p = NULL;        /* the project file as written                    */
    cJSON *pa = NULL;       /* ... and what of it applies (== p when trusted) */
    cJSON *narrow = NULL;   /* an untrusted file's tighten-only settings      */
    struct jc_vec ignored;
    int trusted = 1;
    int printed = 0;
    const cJSON *it;

    if (out == NULL) {
        return JC_ERR_INVALID;
    }
    ppath[0] = '\0';
    jc_vec_init(&ignored, sizeof(char *));

    if (explicit_path) {
        resolve_path(path_or_null, path, sizeof path);
        g = config_parse_file(path, a);
        jc_sb_append_fmt(out, "files read:\n  %s   (given with --config or "
                         "$JC_CONFIG)\n  the global file (~/.jichi) and a "
                         "project file are NOT read: an explicit file replaces "
                         "both.\n", path);
    } else {
        jc_snprintf(path, sizeof path, "%s/.jichi", jc_home_dir());
        if (jc_file_exists("local/config.json")) {
            jc_snprintf(ppath, sizeof ppath, "%s", "local/config.json");
        } else if (jc_file_exists(".jichi/config.json")) {
            jc_snprintf(ppath, sizeof ppath, "%s", ".jichi/config.json");
        }
        g = jc_file_exists(path) ? config_parse_file(path, a) : NULL;
        p = (ppath[0] != '\0') ? config_parse_file(ppath, a) : NULL;
        if (p != NULL) {
            char abs[1024];
            char sha[JC_SHA256_HEX_LEN + 1];
            char *raw = NULL;
            jc_size rawlen = 0;

            sha[0] = '\0';
            if (jc_path_resolve(ppath, abs, sizeof abs) != JC_OK) {
                jc_snprintf(abs, sizeof abs, "%s", ppath);
            }
            if (jc_read_file(ppath, &raw, &rawlen, a) == JC_OK && raw != NULL) {
                jc_sha256_hex(raw, rawlen, sha);
            }
            trusted = (sha[0] != '\0' && jc_cfgtrust_is_trusted(abs, sha));
            pa = config_json_dup(p);
            if (!trusted && pa != NULL) {
                narrow = cJSON_CreateObject();
                jc_cfgtrust_filter(pa, narrow, &ignored, a);
            }
        }
        jc_sb_append(out, "files read:\n");
        if (g != NULL) {
            jc_sb_append_fmt(out, "  global   %s\n", path);
        } else {
            jc_sb_append_fmt(out, "  global   (none: %s is not there or "
                             "could not be read)\n", path);
        }
        if (p != NULL && trusted) {
            jc_sb_append_fmt(out, "  project  %s   (trusted)\n", ppath);
        } else if (p != NULL) {
            jc_sb_append_fmt(out, "  project  %s   (NOT trusted: only its safe "
                             "settings apply; `jichi trust` applies the rest)"
                             "\n", ppath);
        } else {
            char up[1024];
            jc_sb_append(out, "  project  (none in this directory: "
                         "local/config.json or .jichi/config.json)\n");
            if (jc_config_find_parent_project(up, sizeof up)) {
                jc_sb_append_fmt(out, "  a parent directory has a project "
                                 "file, %s -- it is NOT read from here; start "
                                 "jichi in that directory to use it.\n", up);
            }
        }
        if (strcmp(ppath, "local/config.json") == 0 &&
            jc_file_exists(".jichi/config.json")) {
            jc_sb_append(out, "  .jichi/config.json is not read: "
                         "local/config.json is there and is used instead.\n");
        }
    }
    jc_sb_append(out, "keys set by a file (the value in effect <- where it "
                 "comes from):\n");

    /* The global file's keys, in its order ... */
    for (it = (g != NULL) ? g->child : NULL; it != NULL; it = it->next) {
        const cJSON *pv;
        const cJSON *pr;
        if (it->string == NULL ||
            (only_key != NULL && strcmp(only_key, it->string) != 0)) {
            continue;
        }
        printed++;
        if (explicit_path) {
            origin_line(out, it->string, it, "the file given with --config");
            continue;
        }
        pv = (pa != NULL) ? cJSON_GetObjectItemCaseSensitive(pa, it->string) : NULL;
        pr = (p != NULL) ? cJSON_GetObjectItemCaseSensitive(p, it->string) : NULL;
        if (pv != NULL && cJSON_IsArray(pv) && cJSON_IsArray(it)) {
            cJSON *both = cJSON_CreateArray();
            const cJSON *e;
            char from[160];
            int w;

            for (e = pv->child; e != NULL && both != NULL; e = e->next) {
                cJSON_AddItemToArray(both, config_json_dup(e));
            }
            for (e = it->child; e != NULL && both != NULL; e = e->next) {
                cJSON_AddItemToArray(both, config_json_dup(e));
            }
            w = jc_snprintf(from, sizeof from, "both: the project's %d first, "
                            "then the global file's %d",
                            cJSON_GetArraySize(pv), cJSON_GetArraySize(it));
            if (w < 0 || w >= (int)sizeof from) {
                jc_snprintf(from, sizeof from, "%s", "both");
            }
            origin_line(out, it->string, both, from);
            cJSON_Delete(both);
        } else if (pv != NULL) {
            struct jc_sb from;
            jc_sb_init(&from);
            jc_sb_append(&from, "project (replaces the global file's ");
            origin_value(&from, it->string, it);
            jc_sb_append(&from, ")");
            origin_line(out, it->string, pv, from.data);
            jc_sb_free(&from);
        } else if (pr != NULL && narrow != NULL &&
                   cJSON_GetObjectItemCaseSensitive(narrow, it->string) != NULL) {
            origin_line(out, it->string, it,
                        "global (the project file is not trusted: its value "
                        "applies only where it is stricter)");
        } else if (pr != NULL) {
            origin_line(out, it->string, it,
                        "global (the project's value is withheld until "
                        "`jichi trust`)");
        } else {
            origin_line(out, it->string, it, "global");
        }
    }
    /* ... then the keys only the project file has. */
    for (it = (p != NULL) ? p->child : NULL; it != NULL; it = it->next) {
        const cJSON *pv;
        if (it->string == NULL ||
            (g != NULL && cJSON_GetObjectItemCaseSensitive(g, it->string) != NULL) ||
            (only_key != NULL && strcmp(only_key, it->string) != 0)) {
            continue;
        }
        printed++;
        pv = (pa != NULL) ? cJSON_GetObjectItemCaseSensitive(pa, it->string) : NULL;
        if (pv != NULL) {
            origin_line(out, it->string, pv, "project");
        } else if (narrow != NULL &&
                   cJSON_GetObjectItemCaseSensitive(narrow, it->string) != NULL) {
            origin_line(out, it->string, it,
                        "project, only where it is stricter than the default "
                        "(the file is not trusted)");
        } else {
            origin_line(out, it->string, NULL,
                        "not applied: in the project file, withheld until "
                        "`jichi trust`");
        }
    }
    if (only_key != NULL && printed == 0) {
        jc_sb_append_fmt(out, "  %s is in no file that was read: its built-in "
                         "default is in effect.\n", only_key);
    } else if (only_key == NULL) {
        jc_sb_append(out, "A key that is not listed is in no file: its "
                     "built-in default is in effect.\n");
    }
    jc_sb_append(out, "This reports the FILES. A flag on the command line, or "
                 "a preset such as lowResource, can change a value after they "
                 "are read; `jichi doctor` shows what a run would use.\n");

    if (g != NULL) cJSON_Delete(g);
    if (p != NULL) cJSON_Delete(p);
    if (pa != NULL) cJSON_Delete(pa);
    if (narrow != NULL) cJSON_Delete(narrow);
    jc_vec_free(&ignored);
    return JC_OK;
}

/* Shared loader for jc_config_load (file-based) and jc_config_load_json
 * (inline text). When `inline_json` is non-NULL it is parsed as THE config --
 * a single explicit source, no global/project merge -- and the file-discovery
 * path is skipped; otherwise `path_or_null` drives the usual file logic. */
/* M851 (CFG-1): the trust step for the project file the implicit discovery
 * merges. Records the file's absolute path and content hash; when the store
 * does not hold that pair, filters `proj` IN PLACE to its safe keys and returns
 * the parked narrowing keys for after the parse (NULL when the file is
 * trusted). */
static cJSON *project_trust_gate(struct jc_config *out, const char *ppath,
                                 cJSON *proj, struct jc_arena *a)
{
    char *raw = NULL;
    jc_size rawlen = 0;
    cJSON *narrow;

    if (jc_path_resolve(ppath, out->project_config_path,
                        sizeof out->project_config_path) != JC_OK) {
        jc_snprintf(out->project_config_path, sizeof out->project_config_path,
                    "%s", ppath);
    }
    if (jc_read_file(ppath, &raw, &rawlen, a) == JC_OK && raw != NULL) {
        jc_sha256_hex(raw, rawlen, out->project_config_sha256);
    }
    if (out->project_config_sha256[0] != '\0' &&
        jc_cfgtrust_is_trusted(out->project_config_path,
                               out->project_config_sha256)) {
        out->project_trust = JC_PROJ_TRUST_TRUSTED;
        return NULL;
    }
    out->project_trust = JC_PROJ_TRUST_UNTRUSTED;
    narrow = cJSON_CreateObject();
    jc_cfgtrust_filter(proj, narrow, &out->project_ignored, a);
    return narrow;
}

static jc_status config_load_impl(const char *path_or_null,
                                  const char *inline_json, int low_resource,
                                  struct jc_config *out, struct jc_arena *a)
{
    char path[1024];
    cJSON *root;
    cJSON *models;
    cJSON *model;
    int explicit_path = 0;
    cJSON *trust_narrow = NULL;   /* M851: an untrusted project's parked keys */
    /* Did the config TEXT carry a contextLimit, or is the number below
     * lite's default? The audibility check at the end of this function
     * must not warn an operator about a cap they chose themselves. */
    int ctx_limit_explicit = 0;
    /* Provisional: ON and AUTO shape the pre-parse struct defaults; the final
     * resolution (flag > config key > auto) happens once the key is parsed. */
    int lite = (low_resource == JC_LITE_HINT_ON ||
                low_resource == JC_LITE_HINT_AUTO);

    memset(out, 0, sizeof(*out));
    jc_vec_init(&out->models, sizeof(struct jc_model_cfg));
    jc_vec_init(&out->mcp_servers, sizeof(struct jc_mcp_server_cfg));
    jc_vec_init(&out->lsp_servers, sizeof(struct jc_lsp_server_cfg));
    jc_vec_init(&out->user_tools, sizeof(struct jc_user_tool_cfg));
    jc_vec_init(&out->docs, sizeof(struct jc_docs_cfg));
    jc_vec_init(&out->aliases, sizeof(struct jc_alias_cfg));
    jc_vec_init(&out->shell_fence_allow, sizeof(char *));
    jc_vec_init(&out->project_ignored, sizeof(char *));   /* M851 */
    {
        int hi;
        for (hi = 0; hi < JC_HOOK_EVENT_COUNT; hi++) {
            jc_vec_init(&out->hooks.events[hi],
                        sizeof(struct jc_hook_matcher_cfg));
        }
    }
    out->hooks_enabled = 0;
    out->config_editable = 0;
    out->mem_budget_mb = 0;
    out->run_timeout = 0;
    out->run_timeout_cli = 0;
    out->accessible = 0;
    jc_vec_init(&out->permissions.allow, sizeof(char *));
    jc_vec_init(&out->permissions.deny, sizeof(char *));
    jc_vec_init(&out->privileged_allow, sizeof(char *)); /* M153 */
    out->privileged_commands = JC_PRIVPOL_ASK;           /* M153 default */
    out->privileged_audit = 1;                           /* M154 default on */
    jc_vec_init(&out->kinetic_allow, sizeof(char *));    /* M163a */
    jc_vec_init(&out->kinetic_prefixes, sizeof(char *)); /* M163a */
    out->kinetic_commands = JC_PRIVPOL_ASK;              /* M163a default */
    out->kinetic_audit = 1;                              /* M163a default on */
    jc_vec_init(&out->sound.play_args, sizeof(char *));  /* M163b */
    jc_vec_init(&out->sound.record_args, sizeof(char *));
    jc_vec_init(&out->instructions, sizeof(char *));
    jc_vec_init(&out->commit_trailers, sizeof(char *));
    jc_vec_init(&out->commit_trailers_unique, sizeof(char *));
    jc_vec_init(&out->edit_scope, sizeof(char *));
    jc_vec_init(&out->ignore_dirs, sizeof(char *));
    jc_vec_init(&out->design_docs, sizeof(char *));
    jc_vec_init(&out->reference_roots, sizeof(char *));
    jc_vec_init(&out->secret_env, sizeof(char *));      /* M1043-a */
    out->verify = NULL;
    out->verify_kind = NULL;
    out->test_command = NULL;
    out->time_format = NULL;
    out->group_sep = jc_locale_group_sep(); /* locale sep; "numberFormat" refines */
    if (out->group_sep == 0) {
        out->group_sep = '.'; /* readable default when the locale has none (C) */
    }
    out->notify = NULL;
    out->notify_bell = 0;
    /* Lean mode (--lite) shifts the resource-heavy defaults; these struct
     * defaults cover the no-config-file path, and the jc_json_get_* defaults
     * below cover the config-file path (where explicit keys still win). The
     * single source of truth for each lean value is the `lite ? lean : normal`
     * expression duplicated in both places. */
    out->repo_map = lite ? 0 : 1;
    out->repo_map_limit = 0;
    out->references = lite ? 0 : 1;
    out->markdown = lite ? 0 : 1;
    out->type_ahead = 0;
    out->wisdom = 1;
    out->board = 0;
    out->input_history = 1;   /* M763 */
    out->fuzzy_edit = 1; /* cheap + pure, so on even in lite */
    out->assignments = 0; /* opt-in: off unless the user enables it */
    out->self_review = -1; /* default: on in AUTO mode only */
    out->path_fence = -1;  /* default: on in autonomous postures only */
    out->shell_fence = -1; /* default: on where Landlock is available (M831) */
    /* M338: -1 = unset. Interactive destroys (undo/rewind/revert) then preserve
     * and the envelope's rollback does not -- the two have different risk, and
     * one key with per-mechanism defaults beats two keys that can contradict. */
    out->preserve_discarded = -1;
    out->prompt_cache = -1; /* default: auto (=on); resolved per model (M31d) */
    out->prompt_cache_1h = 0; /* default cache TTL: 5 minutes (M31e) */
    out->cost_model = -1;   /* auto: on only when prompt caching is off (M440) */
    out->max_parallel_agents = lite ? 1 : 0;
    out->parallel_task_timeout = 0; /* 0 => built-in watchdog default (M62) */
    /* def-377 W3.3 (M1194): the `parallelSupervise` defaults, in SECONDS (the
     * note's unit decision, run 0059): R1 3600 s == the measured 60 min; R2 two
     * placeholders; action report (observe only); graceSec 60 (the W3.3b fence).
     * Distinct from parallel_task_timeout above (W3.4). */
    out->parallel_sup_no_edit_sec = JC_PAR_SUP_NO_EDIT_SEC;
    out->parallel_sup_placeholders = JC_PAR_SUP_PLACEHOLDERS;
    out->parallel_sup_action = JC_PAR_SUP_REPORT;
    out->parallel_sup_grace_sec = JC_PAR_SUP_GRACE_SEC;
    out->daemon_workers = 0;        /* 0 => auto (min(cpu,4)) */
    out->daemon_worker_timeout = 0; /* 0 => built-in 300s watchdog */
    out->low_resource = lite;
    memset(&out->routing, 0, sizeof(out->routing));
    out->routing.enabled = 1;            /* inert until fast+strong resolve */
    out->routing.escalate_on_verify = 1; /* highest-value trigger */
    out->routing.escalate_on_error = 0;
    out->routing.escalate_on_stall = 1;  /* a stall => this model can't serve */
    out->routing.escalate_on_context = JC_ROUTE_CONTEXT_PCT; /* M288: run out of
                                          * room => prefer a wider window over
                                          * discarding history */
    /* Retrieval (M60): hybrid fusion is pure/local/fast, so on even in lite;
     * query rewrite costs a model call, so off by default. */
    out->retrieval.hybrid = -1;          /* -1 auto (=on); explicit key wins  */
    out->retrieval.query_rewrite = JC_QR_OFF;
    out->retrieval.rrf_k = 0;            /* 0 => built-in 60                  */
    /* Tool profile (M74): auto => core when the context is small or lite. */
    out->tool_profile = -1;
    /* Auto-context (M61): opt-in, off by default (conservative). */
    out->auto_context = 0;
    out->auto_context_top_k = 0;         /* 0 => default 5                    */
    out->auto_context_max_tokens = 0;    /* 0 => built-in default             */
    out->auto_context_sources = JC_ACTX_BOTH;
    out->learn_on_stop = 0;              /* opt-in (M71)                      */
    /* Timeout tiers default to "unset" (-1) so the built-in defaults apply
     * unless the config/CLI sets them; memset would leave 0 (= disabled). */
    out->timeouts.connect = out->timeouts.stall = out->timeouts.request = -1;
    out->timeouts_cli.connect = out->timeouts_cli.stall =
        out->timeouts_cli.request = -1;
    /* M1006: the dirty-tree dispatch guard's mode. Provisional `warn` -- visible
     * in every write dispatch, but no hard stop (see the enum's comment). */
    out->strictness.dirty_dispatch = JC_DIRTYDISPATCH_WARN;
    out->dead_stream_secs = 900;         /* M-L2: the dead-stream fence default */
    out->disk_floor_mb = 10.0;           /* M813: the disk fence (provisional) */
    out->disk_floor_files = 0.0;         /* M813: inode floor off by default   */
    out->permissions.allow_all = 0;
    out->permissions.deny_all = 0;
    out->default_mode = JC_MODE_CHAT;
    out->system_prompt_extra = NULL;
    out->max_tool_iters = lite ? 12 : 25;
    out->max_retries = lite ? 2 : 4;
    out->max_subagent_depth = lite ? 0 : 2;
    out->max_subagent_iters = lite ? 12 : 25;
    out->auto_compact = 1;
    out->craft = lite ? 0 : 1;  /* M299 on; M318 measured it off under lite */
    out->voice = 0;             /* M303: opt-in (needs a TTS backend) */
    out->budget_panel = 0;      /* M431f: opt-in, so M347's decision is measured */
    out->budget_panel_every = 5;/* cadence; 0 would silently disable the feature */
    out->context_limit = lite ? 16384 : 0;
    out->snapshots = lite ? 0 : 1;
    out->snapshot_limit = 100;
    out->constraints_auto_adopt = 1;   /* M874: on unless a config says otherwise */
    out->parallel_test_edits = JC_TESTEDITS_HOLD;   /* M875: M865's hold */
    out->parallel_metric_higher = 1;
    jc_vec_init(&out->parallel_metric_pins, sizeof(char *));
    /* M599: metrics ON by default -- the operator's decision (2026-08-27): "a
     * learner forgets otherwise". Measured that day: no telemetry existed for
     * jichi's own workspace, so `learn analyze` had nothing to read. `metrics`
     * carries no prompt, response or code (TELEMETRY.md), so the privacy posture
     * does not move; `full` stays opt-in and `--log-level off` / `--log -` /
     * `"logging":{"level":"off"}` turn it off. */
    out->log_level = JC_EVENTLOG_METRICS;
    out->log_path = NULL;
    /* Tool output caps: 0 => the tool's built-in default; lite shrinks them. */
    out->read_max_bytes = lite ? 65536 : 0;
    out->run_max_bytes = lite ? 16384 : 0;
    out->fetch_max_bytes = lite ? 32768 : 0;
    out->search_max_bytes = lite ? 16384 : 0;
    out->git_max_bytes = lite ? 8192 : 0;
    out->image_gen_max_bytes = 0; /* 0 => the tool's built-in cap (M32) */
    out->audio_gen_max_bytes = 0;
    out->transcribe_max_bytes = 0; /* 0 => the tool's built-in cap (M33) */
    out->active = 0;
    out->from_defaults = 0;

    if (inline_json != NULL) {
        /* Inline config (--config-json): parse the given text as THE config;
         * a single explicit source, no global/project merge (like --config). */
        root = jc_json_parse(inline_json);
        if (root == NULL) {
            jc_logf(JC_LOG_ERROR, "--config-json: invalid JSON");
            return JC_ERR_PARSE;
        }
        jc_snprintf(out->config_sources, sizeof out->config_sources,
                    "inline (--config-json)");
    } else {
    /* File-based discovery: explicit --config/$JC_CONFIG, else global+project. */
    {
        const char *jcenv = getenv("JC_CONFIG");
        explicit_path = (path_or_null != NULL && path_or_null[0] != '\0') ||
                        (jcenv != NULL && jcenv[0] != '\0');
    }

    if (explicit_path) {
        /* Explicit --config / $JC_CONFIG: exactly one file, no global+project
         * merge (a predictable, self-contained override). */
        resolve_path(path_or_null, path, sizeof(path));
        if (!jc_file_exists(path)) {
            jc_logf(JC_LOG_ERROR, "config file not found: %s", path);
            return JC_ERR_NOTFOUND;
        }
        root = config_parse_file(path, a);
        if (root == NULL) {
            return JC_ERR_PARSE;
        }
        jc_snprintf(out->config_sources, sizeof out->config_sources,
                    "%s", path);
    } else {
        /* Merge the global config (~/.jichi) with a project config
         * (local/config.json, else .jichi/config.json): the project overlays the
         * global -- scalar keys win, list keys (models/docs/aliases/...) union
         * with project entries first (so a project model/alias takes
         * precedence). Either file alone works; neither => built-in defaults. */
        char ppath[1024];
        cJSON *proj = NULL;
        int have_g;
        int have_p = 0;
        jc_snprintf(path, sizeof(path), "%s/.jichi", jc_home_dir());
        if (jc_file_exists("local/config.json")) {
            jc_snprintf(ppath, sizeof ppath, "%s", "local/config.json");
            have_p = 1;
        } else if (jc_file_exists(".jichi/config.json")) {
            jc_snprintf(ppath, sizeof ppath, "%s", ".jichi/config.json");
            have_p = 1;
        }
        have_g = jc_file_exists(path);
        if (!have_p) {
            /* G2: say (elsewhere) when a parent directory has the file. */
            (void)jc_config_find_parent_project(out->parent_project_config,
                                                sizeof out->parent_project_config);
        }
        if (!have_g && !have_p) {
            jc_logf(JC_LOG_DEBUG, "no config file; using defaults");
            out->from_defaults = 1;
            push_model(out, NULL, a);
            jc_config_set_active(out, 0);
            jc_snprintf(out->config_sources, sizeof out->config_sources,
                        "built-in defaults");
            return JC_OK;
        }
        root = have_g ? config_parse_file(path, a) : NULL;
        proj = have_p ? config_parse_file(ppath, a) : NULL;
        /* M851 (CFG-1): a project file is merged only after the trust step.
         * Untrusted, it keeps its safe keys; the narrowing ones are parked
         * and applied after the parse, where they can only tighten. */
        if (proj != NULL) {
            trust_narrow = project_trust_gate(out, ppath, proj, a);
        }
        if (root != NULL && proj != NULL) {
            jc_config_merge_json(root, proj);
            cJSON_Delete(proj);
            jc_snprintf(out->config_sources, sizeof out->config_sources,
                        "%s + %s (merged)", path, ppath);
        } else if (root == NULL && proj != NULL) {
            root = proj;
            jc_snprintf(out->config_sources, sizeof out->config_sources,
                        "%s", ppath);
        } else if (root != NULL) {
            jc_snprintf(out->config_sources, sizeof out->config_sources,
                        "%s", path);
        }
        if (root == NULL) {
            /* Present but none usable: malformed JSON, unreadable, or a
             * directory where a file must be. config_parse_file has already
             * named which, per path. */
            if (trust_narrow != NULL) {
                cJSON_Delete(trust_narrow);
            }
            return JC_ERR_PARSE;
        }
    }
    } /* end of file-based acquisition (inline_json == NULL) */

    /* A "models" array takes precedence; otherwise a singular "model"; failing
     * both, a built-in default. */
    models = jc_json_get_obj(root, "models");
    if (cJSON_IsArray(models) && cJSON_GetArraySize(models) > 0) {
        cJSON_ArrayForEach(model, models) {
            push_model(out, model, a);
        }
    } else {
        model = jc_json_get_obj(root, "model");
        push_model(out, model, a); /* model may be NULL => default */
    }

    /* Lean-profile resolution (M272): an explicit CLI flag wins outright
     * (JC_LITE_HINT_ON/_OFF), else an explicit config "lowResource" key, else
     * the auto-detection hint (JC_LITE_HINT_AUTO, main.c's low-RAM check).
     * The key used to be OR-ed with the hint, so "lowResource": false could
     * not veto auto-lite -- a heuristic overriding the user's explicit word.
     * From here on, `lite` shifts each resource-heavy key's *default* while
     * an explicitly-set key still wins (jc_json_get_* returns the explicit
     * value). */
    {
        int key = jc_json_get_bool_lenient(root, "lowResource", -1);
        if (low_resource == JC_LITE_HINT_ON) {
            lite = 1;
        } else if (low_resource == JC_LITE_HINT_OFF) {
            lite = 0;
        } else if (key != -1) {
            lite = key;
        } else {
            lite = (low_resource == JC_LITE_HINT_AUTO);
        }
    }
    out->low_resource = lite;

    {
        const char *extra = jc_json_get_str(root, "systemPrompt", NULL);
        if (extra != NULL) {
            out->system_prompt_extra = jc_arena_strdup(a, extra);
        }
    }
    out->max_tool_iters = jc_json_clamp_int(jc_json_get_num(root, "maxToolIters",
                                               lite ? 12.0 : 25.0));
    if (out->max_tool_iters <= 0) {
        out->max_tool_iters = lite ? 12 : 25;
    }
    /* D6 scoped edit check (M975): N = 2, configurable, 0 = off. */
    out->scoped_edit_max = jc_json_clamp_int(jc_json_get_num(root, "scopedEditMax", 2.0));
    if (out->scoped_edit_max < 0) {
        out->scoped_edit_max = 2;
    }
    out->max_retries = jc_json_clamp_int(jc_json_get_num(root, "maxRetries", lite ? 2.0 : 4.0));
    if (out->max_retries < 0) {
        out->max_retries = 0;
    }
    out->auto_compact = jc_json_get_bool_lenient(root, "autoCompact", 1);
    /* M920: the relay's off-by-default switch. A human writes 1, so lenient.
     * M920 ships the DECISION (the pure core in src/util/jc_relay.c) and the
     * honest exit (stop_reason "handover"); the baton and the next leg are
     * the follow-up milestone, which is why this stays off: a handover
     * without notes is a stop reason, not a handover. */
    out->relay = jc_json_get_bool_lenient(root, "relay", 0);
    /* M921: the baton's byte budget (6.4: "at most relayNotesBytes, 8 KB by
     * default"). The mechanical part of the notes is bounded by construction
     * (top-N lists), so the cap only ever bites the model's account; the call
     * site derives the account's room from it (the header's formula in
     * jc_relay.h). A human writes 1, so lenient; the floor-clamp idiom of
     * contextLimit -- a 0 or negative value would silently cut every account
     * to nothing, which is not what a bare key means. */
    out->relay_notes_bytes =
        jc_json_clamp_long(jc_json_get_num(root, "relayNotesBytes", 8192.0));
    if (out->relay_notes_bytes <= 0) {
        /* the max_tool_iters idiom: a bare or negative key reverts to the
         * documented default rather than meaning "no cap" -- 0 would cut every
         * account to nothing, which is not what an operator typing the key
         * means. */
        out->relay_notes_bytes = 8192;
    }
    /* M952 (topology B): the in-process leg loop's opt-in. Lenient, like the
     * other relay keys: config files are operator- or model-typed JSON. */
    out->relay_in_process =
        jc_json_get_bool_lenient(root, "relayInProcess", 0);
    /* M952 (topology B): the in-process leg ceiling. Same floor-clamp idiom as
     * relayNotesBytes: a bare or 0 key means the documented default (5), not
     * "one leg". The 32 ceiling is a guard against a typo (a relayMaxLegs of
     * 32000000000 would loop a process for hours) -- the value is a process
     * bound, and a mis-keyed one should not be a runaway. */
    out->relay_max_legs = jc_json_clamp_long(jc_json_get_num(root, "relayMaxLegs", 5.0));
    if (out->relay_max_legs < 1) {
        out->relay_max_legs = 5;
    }
    if (out->relay_max_legs > 32) {
        out->relay_max_legs = 32;
    }
    /* M318: OFF under --lite, measured. The M299 section costs 329-386 tokens on
     * EVERY model call (4-6% of a small prompt), and an 18-run A/B on a 31B local
     * model found ZERO difference: same pass rate on three graded tasks (18/18
     * both ways, including the design task), and on an under-specified probe no
     * design note, no named alternative, no behavioural difference in either
     * condition -- while costing +15% to +69% per run. The claimed value is about
     * larger models and larger tasks, neither of which a lite run is doing, so
     * this joins repoMap/references/markdown as a resource-heavy default the lean
     * tier drops. An explicit `craft` key still wins, in both directions.
     * See docs/analysis/2026-08-06-craft-ab.md. */
    out->craft = jc_json_get_bool_lenient(root, "craft", lite ? 0 : 1);
    out->voice = jc_json_get_bool_lenient(root, "voice", 0);
    out->repo_map = jc_json_get_bool_lenient(root, "repoMap", lite ? 0 : 1);
    out->references = jc_json_get_bool_lenient(root, "references", lite ? 0 : 1);
    out->markdown = jc_json_get_bool_lenient(root, "markdown", lite ? 0 : 1);
    /* M257: OFF by default, and the reason is a user-experience judgement, not
     * a resource one. While the agent works jichi cannot guarantee your typing
     * is visible in every window (see docs/TYPE_AHEAD.md) -- and input you
     * cannot see is input you cannot correct or compose against. Opt in per
     * project with `typeAhead: true`, or per run with --type-ahead. */
    out->type_ahead = jc_json_get_bool_lenient(root, "typeAhead", 0);
    /* M763: typed input kept across TUI runs, in ~/.jichi.d/input_history (0600;
     * a line holding a secret jichi can recognise is never written). */
    out->input_history = jc_json_get_bool_lenient(root, "inputHistory", 1);
    out->wisdom = jc_json_get_bool_lenient(root, "wisdom", 1);
    out->board = jc_json_get_bool_lenient(root, "board", 0);
    out->fuzzy_edit = jc_json_get_bool_lenient(root, "fuzzyEdit", 1);
    out->assignments = jc_json_get_bool_lenient(root, "assignments", 0);
    cfg_read_fence_key(root, "selfReview", &out->self_review,
                       out->self_review_unreadable,
                       sizeof(out->self_review_unreadable));
    cfg_read_fence_key(root, "pathFence", &out->path_fence,
                       out->path_fence_unreadable,
                       sizeof(out->path_fence_unreadable));
    if (jc_json_get_obj(root, "shellFence") != NULL) {
        out->shell_fence = jc_json_get_bool_lenient(root, "shellFence", 1) ? 1 : 0;
    }
    parse_str_array(jc_json_get_obj(root, "shellFenceAllow"),
                    &out->shell_fence_allow, a);
    if (jc_json_get_obj(root, "promptCache") != NULL) {
        out->prompt_cache = jc_json_get_bool_lenient(root, "promptCache", 1) ? 1 : 0;
    }
    if (jc_json_get_obj(root, "costModel") != NULL) {
        out->cost_model = jc_json_get_bool_lenient(root, "costModel", 1) ? 1 : 0;
    }
    {
        const char *ttl = jc_json_get_str(root, "promptCacheTtl", NULL);
        out->prompt_cache_1h = (ttl != NULL && strcmp(ttl, "1h") == 0) ? 1 : 0;
    }
    out->repo_map_limit = jc_json_clamp_long(jc_json_get_num(root, "repoMapLimit", 0.0));
    if (out->repo_map_limit < 0) {
        out->repo_map_limit = 0;
    }
    out->context_limit = jc_json_clamp_long(jc_json_get_num(root, "contextLimit",
                                               lite ? 16384.0 : 0.0));
    ctx_limit_explicit = (cJSON_GetObjectItem(root, "contextLimit") != NULL);
    if (out->context_limit < 0) {
        out->context_limit = 0;
    }
    out->snapshots = jc_json_get_bool_lenient(root, "snapshots", lite ? 0 : 1);
    out->snapshot_limit = jc_json_clamp_int(jc_json_get_num(root, "snapshotLimit", 100.0));
    if (out->snapshot_limit < 0) {
        out->snapshot_limit = 0;
    }
    /* Tool output caps (0 => the tool's built-in default); lite shrinks them. */
    out->read_max_bytes =
        jc_json_clamp_long(jc_json_get_num(root, "readMaxBytes", lite ? 65536.0 : 0.0));
    out->run_max_bytes =
        jc_json_clamp_long(jc_json_get_num(root, "runMaxBytes", lite ? 16384.0 : 0.0));
    out->fetch_max_bytes =
        jc_json_clamp_long(jc_json_get_num(root, "fetchMaxBytes", lite ? 32768.0 : 0.0));
    out->search_max_bytes =
        jc_json_clamp_long(jc_json_get_num(root, "searchMaxBytes", lite ? 16384.0 : 0.0));
    out->git_max_bytes =
        jc_json_clamp_long(jc_json_get_num(root, "gitMaxBytes", lite ? 8192.0 : 0.0));
    out->image_gen_max_bytes =
        jc_json_clamp_long(jc_json_get_num(root, "imageGenMaxBytes", 0.0));
    out->audio_gen_max_bytes =
        jc_json_clamp_long(jc_json_get_num(root, "audioGenMaxBytes", 0.0));
    out->transcribe_max_bytes =
        jc_json_clamp_long(jc_json_get_num(root, "transcribeMaxBytes", 0.0));
    if (out->read_max_bytes < 0) { out->read_max_bytes = 0; }
    if (out->run_max_bytes < 0) { out->run_max_bytes = 0; }
    if (out->fetch_max_bytes < 0) { out->fetch_max_bytes = 0; }
    if (out->search_max_bytes < 0) { out->search_max_bytes = 0; }
    if (out->git_max_bytes < 0) { out->git_max_bytes = 0; }
    if (out->image_gen_max_bytes < 0) { out->image_gen_max_bytes = 0; }
    if (out->audio_gen_max_bytes < 0) { out->audio_gen_max_bytes = 0; }
    if (out->transcribe_max_bytes < 0) { out->transcribe_max_bytes = 0; }

    /* Optional event-logging / telemetry sink (M21): "logging":{level,path}. */
    {
        cJSON *lg = jc_json_get_obj(root, "logging");
        if (cJSON_IsObject(lg)) {
            const char *lvl = jc_json_get_str(lg, "level", NULL);
            const char *lpath = jc_json_get_str(lg, "path", NULL);
            if (lvl != NULL) {
                int v = jc_eventlog_level_parse(lvl);
                out->log_level = (v >= 0) ? v : 0;
            }
            if (lpath != NULL) {
                out->log_path = jc_arena_strdup(a, lpath);
            }
        }
    }
    out->max_subagent_depth =
        jc_json_clamp_int(jc_json_get_num(root, "maxSubagentDepth", lite ? 0.0 : 2.0));
    if (out->max_subagent_depth < 0) {
        out->max_subagent_depth = 0;
    }
    out->max_subagent_iters = jc_json_clamp_int(jc_json_get_num(root, "maxSubagentIters",
                                                   (double)out->max_tool_iters));
    if (out->max_subagent_iters <= 0) {
        out->max_subagent_iters = out->max_tool_iters;
    }

    {
        cJSON *servers = jc_json_get_obj(root, "mcpServers");
        cJSON *srv;
        if (cJSON_IsArray(servers)) {
            cJSON_ArrayForEach(srv, servers) {
                push_mcp_server(out, srv, a);
            }
        } else if (servers != NULL) {
            /* M395: an ARRAY of entries, each with a "name". Claude Code and
             * Continue use an OBJECT keyed by server name, so that is what a
             * user copies from the internet -- and it used to be ignored in
             * silence: no servers, no tools, no warning, nothing to search for.
             * A configured-but-ignored server is worse than an absent one. */
            jc_logf(JC_LOG_WARN,
                    "mcpServers must be an ARRAY of {name, command, ...} "
                    "entries; got %s -- no MCP servers were configured (see "
                    "docs/MCP.md)",
                    cJSON_IsObject(servers) ? "an object (the Claude Code / "
                                              "Continue shape)" : "another type");
        }
    }

    {
        cJSON *servers = jc_json_get_obj(root, "lspServers");
        cJSON *srv;
        if (cJSON_IsArray(servers)) {
            cJSON_ArrayForEach(srv, servers) {
                push_lsp_server(out, srv, a);
            }
        } else if (servers != NULL) {
            /* M395: same trap, same silence -- see the mcpServers note above. */
            jc_logf(JC_LOG_WARN,
                    "lspServers must be an ARRAY of {language, command, ...} "
                    "entries -- no LSP servers were configured (see docs/LSP.md)");
        }
    }

    {
        cJSON *arr = jc_json_get_obj(root, "docs");
        cJSON *d;
        if (cJSON_IsArray(arr)) {
            cJSON_ArrayForEach(d, arr) {
                push_docs(out, d, a);
            }
        }
    }

    {
        cJSON *arr = jc_json_get_obj(root, "aliases");
        cJSON *d;
        if (cJSON_IsArray(arr)) {
            cJSON_ArrayForEach(d, arr) {
                push_alias(out, d, a);
            }
        }
    }

    {
        cJSON *tools = jc_json_get_obj(root, "tools");
        cJSON *t;
        if (cJSON_IsArray(tools)) {
            cJSON_ArrayForEach(t, tools) {
                push_user_tool(out, t, a);
            }
        }
    }

    parse_hooks(out, jc_json_get_obj(root, "hooks"), a);
    out->hooks_enabled = jc_json_get_bool_lenient(root, "hooksEnabled", 0);
    out->config_editable = jc_json_get_bool_lenient(root, "configEditable", 0);
    out->mem_budget_mb = jc_json_clamp_long(jc_json_get_num(root, "memBudgetMb", 0.0));
    out->run_timeout = jc_json_clamp_long(jc_json_get_num(root, "runTimeout", 0.0));
    if (out->run_timeout < 0) { out->run_timeout = 0; }
    out->run_timeout_cli = 0; /* set from --run-timeout in main */
    out->accessible = jc_json_get_bool_lenient(root, "accessible", 0);
    out->output_style = jc_json_dup_str(root, "outputStyle", a);
    out->language = jc_json_dup_str(root, "language", a);
    /* C-15 (M1133): the CA bundle. dup so the config owns the string on the
     * session arena (the process-global read in jc_http's apply_common holds a
     * pointer into it and must outlive every transfer). An empty value is
     * treated as absent -- the doctor then reports the library default, and
     * main.c does not arm CURLOPT_CAINFO. */
    {
        char *ca = jc_json_dup_str(root, "caBundle", a);
        out->ca_bundle = (ca != NULL && ca[0] != '\0') ? ca : NULL;
    }

    {
        cJSON *search = jc_json_get_obj(root, "search");
        if (cJSON_IsObject(search)) {
            const char *s = jc_json_get_str(search, "url", NULL);
            const char *lit;
            const char *envn;
            out->search.url = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
            s = jc_json_get_str(search, "provider", NULL);
            out->search.provider = (s != NULL) ? jc_arena_strdup(a, s) : NULL;
            out->search.max_results =
                jc_json_clamp_long(jc_json_get_num(search, "maxResults", 0.0));
            /* Key: literal apiKey, else getenv(apiKeyEnv). */
            lit = jc_json_get_str(search, "apiKey", NULL);
            if (lit != NULL && lit[0] != '\0') {
                out->search.api_key = jc_arena_strdup(a, lit);
            } else {
                envn = jc_json_get_str(search, "apiKeyEnv", NULL);
                if (envn != NULL) {
                    const char *v = getenv(envn);
                    out->search.api_key_env = jc_arena_strdup(a, envn);
                    if (v != NULL && v[0] != '\0') {
                        out->search.api_key = jc_arena_strdup(a, v);
                    }
                }
            }
        }
    }

    {
        cJSON *perm = jc_json_get_obj(root, "permissions");
        const char *mode_s;
        enum jc_agent_mode m;
        if (cJSON_IsObject(perm)) {
            parse_policy_field(perm, "allow", &out->permissions.allow,
                               &out->permissions.allow_all, a);
            parse_policy_field(perm, "deny", &out->permissions.deny,
                               &out->permissions.deny_all, a);
        }
        mode_s = jc_json_get_str(root, "mode", NULL);
        if (mode_s != NULL && jc_agent_mode_parse(mode_s, &m)) {
            out->default_mode = (int)m;
        }
        parse_str_array(jc_json_get_obj(root, "instructions"),
                        &out->instructions, a);
        /* P89: the commit tool's trailers; absent = empty = nothing added. */
        parse_str_array(jc_json_get_obj(root, "commitTrailers"),
                        &out->commit_trailers, a);
        parse_str_array(jc_json_get_obj(root, "commitTrailersUnique"),
                        &out->commit_trailers_unique, a);
        out->verify = jc_json_dup_str(root, "verify", a);
        out->verify_kind = jc_json_dup_str(root, "verifyKind", a);
        out->test_command = jc_json_dup_str(root, "testCommand", a);
        out->pdf_command = jc_json_dup_str(root, "pdfCommand", a);
        out->format_command = jc_json_dup_str(root, "formatCommand", a);
        out->time_format = jc_json_dup_str(root, "timeFormat", a);
        {
            /* numberFormat: "off"/"none" => no grouping; "auto"/absent => the OS
             * locale's separator (else '.'); any other value => its first char
             * (".", ",", " "). Keeps token counts readable + locale-aware. */
            const char *nf = jc_json_get_str(root, "numberFormat", NULL);
            if (nf == NULL || strcmp(nf, "auto") == 0) {
                char loc = jc_locale_group_sep();
                out->group_sep = (loc != 0) ? loc : '.';
            } else if (strcmp(nf, "off") == 0 || strcmp(nf, "none") == 0) {
                out->group_sep = 0;
            } else {
                out->group_sep = nf[0];
            }
        }
        out->notify = jc_json_dup_str(root, "notify", a);
        out->notify_bell = jc_json_get_bool_lenient(root, "notifyBell",
                                            out->notify_bell);
        parse_str_array(jc_json_get_obj(root, "editScope"),
                        &out->edit_scope, a);
        parse_str_array(jc_json_get_obj(root, "ignoreDirs"),
                        &out->ignore_dirs, a);
        out->revert_out_of_scope =
            jc_json_get_bool_lenient(root, "revertOutOfScope", 0); /* M142 */
        out->budget_panel =
            jc_json_get_bool_lenient(root, "budgetPanel", 0);      /* M431f: OFF */
        out->budget_panel_every =
            jc_json_clamp_int(jc_json_get_num(root, "budgetPanelEvery", 5.0)); /* M431f */
        out->strict_green =
            jc_json_get_bool_lenient(root, "strictGreen", 0);      /* M332 */
        out->constraints_auto_adopt =
            jc_json_get_bool_lenient(root, "constraintsAutoAdopt", 1); /* M874 */
        /* M338: tri-state, following pathFence/promptCache/selfReview. Unset
         * (-1) is NOT "off": it means each mechanism takes its own default,
         * because the risk differs. See jc_config.h. */
        if (jc_json_get_obj(root, "preserveDiscarded") != NULL) {
            out->preserve_discarded =
                jc_json_get_bool_lenient(root, "preserveDiscarded", 0) ? 1 : 0;
        }
        parse_str_array(jc_json_get_obj(root, "referenceRoots"),
                        &out->reference_roots, a);
        /* M1043-a (plan 2026-10-03, 4.2): "secretEnv" -- a list of env-var
         * NAMES, each removed from every child jichi forks, on top of the
         * configured apiKeyEnv names and the built-in list. Unlike the plain
         * string arrays, an entry that is not a valid variable NAME is a
         * WARN and a SKIP, not a parse error: a typo'd name must not take the
         * run down, and the scrub is best-effort per name. Validation is the
         * same rule jc_proc_secret_env_add applies (jc_envvar_name_valid), so
         * the config and the registry cannot disagree about a name's shape.
         * Missing key or empty array adds nothing (default off). */
        {
            const cJSON *se = jc_json_get_obj(root, "secretEnv");
            if (se != NULL && !cJSON_IsArray(se)) {
                jc_logf(JC_LOG_WARN,
                        "config: \"secretEnv\" must be an array of "
                        "environment-variable names; ignoring the value");
            } else if (se != NULL) {
                cJSON *en;
                cJSON_ArrayForEach(en, se) {
                    const char *nm = NULL;
                    if (cJSON_IsString(en) && en->valuestring != NULL) {
                        nm = en->valuestring;
                    }
                    if (nm == NULL || nm[0] == '\0' ||
                        !jc_envvar_name_valid(nm)) {
                        jc_logf(JC_LOG_WARN,
                                "config: secretEnv entry \"%s\" is not a "
                                "valid environment-variable name; skipping it",
                                nm != NULL ? nm : "(not a string)");
                        continue;
                    }
                    {
                        char *copy = jc_arena_strdup(a, nm);
                        jc_vec_push(&out->secret_env, &copy);
                    }
                }
            }
        }
        /* M462: `design` is a LIST, and the CLI appends to it rather than
         * replacing it -- see docs/DESIGN_INPUT.md for why replacement would
         * silently drop a project's pinned doc while still labelling the
         * section authoritative. */
        parse_str_array(jc_json_get_obj(root, "design"), &out->design_docs, a);
        /* M153/M154: privileged-command policy + allowlist + audit toggle. */
        {
            const char *pc = jc_json_get_str(root, "privilegedCommands",
                                             "ask");
            if (strcmp(pc, "deny") == 0) {
                out->privileged_commands = JC_PRIVPOL_DENY;
            } else if (strcmp(pc, "allow") == 0) {
                out->privileged_commands = JC_PRIVPOL_ALLOW;
            } else {
                if (strcmp(pc, "ask") != 0) {
                    jc_logf(JC_LOG_WARN, "config: privilegedCommands \"%s\" "
                            "unknown; using \"ask\"", pc);
                }
                out->privileged_commands = JC_PRIVPOL_ASK;
            }
            parse_str_array(jc_json_get_obj(root, "privilegedCommandsAllow"),
                            &out->privileged_allow, a);
            out->privileged_audit =
                jc_json_get_bool_lenient(root, "privilegedAudit", 1);
        }
        /* M875: the metric gate (docs/proposals/2026-10-metric-gate.md). An
         * unknown mode, or "metric" without a command or pins, holds -- said
         * once, here, since a gate that silently does not apply looks applied. */
        {
            const char *te = jc_json_get_str(root, "parallelTestEdits", "hold");
            const cJSON *pm = jc_json_get_obj(root, "parallelMetric");
            if (strcmp(te, "metric") == 0) {
                out->parallel_test_edits = JC_TESTEDITS_METRIC;
            } else {
                if (strcmp(te, "hold") != 0) {
                    jc_logf(JC_LOG_WARN, "config: parallelTestEdits \"%s\" "
                            "unknown; using \"hold\"", te);
                }
                out->parallel_test_edits = JC_TESTEDITS_HOLD;
            }
            if (pm != NULL && cJSON_IsObject(pm)) {
                const char *s = jc_json_get_str(pm, "command", NULL);
                if (s != NULL && s[0] != '\0') {
                    out->parallel_metric_cmd = jc_arena_strdup(a, s);
                }
                s = jc_json_get_str(pm, "label", NULL);
                if (s != NULL && s[0] != '\0') {
                    out->parallel_metric_label = jc_arena_strdup(a, s);
                }
                s = jc_json_get_str(pm, "better", "higher");
                if (strcmp(s, "lower") == 0) {
                    out->parallel_metric_higher = 0;
                } else {
                    if (strcmp(s, "higher") != 0) {
                        jc_logf(JC_LOG_WARN, "config: parallelMetric.better \"%s\" "
                                "unknown; using \"higher\"", s);
                    }
                    out->parallel_metric_higher = 1;
                }
                parse_str_array(jc_json_get_obj(pm, "pins"),
                                &out->parallel_metric_pins, a);
                out->parallel_metric_timeout =
                    jc_json_clamp_long(jc_json_get_num_lenient(pm, "timeoutSecs", 0.0));
                if (out->parallel_metric_timeout < 0) {
                    out->parallel_metric_timeout = 0;
                }
            }
            if (out->parallel_test_edits == JC_TESTEDITS_METRIC &&
                (out->parallel_metric_cmd == NULL ||
                 out->parallel_metric_pins.len == 0)) {
                jc_logf(JC_LOG_WARN, "config: parallelTestEdits is \"metric\" but "
                        "parallelMetric declares no %s; a moved test assertion "
                        "is held, as with \"hold\"",
                        out->parallel_metric_cmd == NULL ? "command" : "pins");
            }
        }
        /* M859 (N42 (d), the operator's choice of 2026-10-02; M965: when nothing
         * is set, the default becomes headless semantics in a headless top-level
         * run): one continuation after a reply cut at the output ceiling -- for
         * delegates (the default when nothing is set and headless_run is false),
         * also for a headless top-level run, or never. */
        {
            const char *cc = jc_json_get_str(root, "continueCutReply",
                                             "delegates");
            if (cJSON_GetObjectItem(root, "continueCutReply") != NULL) {
                out->has_continue_cut_reply = 1;
            }
            if (strcmp(cc, "headless") == 0) {
                out->continue_cut_reply = JC_CUTCONT_HEADLESS;
            } else if (strcmp(cc, "off") == 0) {
                out->continue_cut_reply = JC_CUTCONT_OFF;
            } else {
                if (strcmp(cc, "delegates") != 0) {
                    jc_logf(JC_LOG_WARN, "config: continueCutReply \"%s\" "
                            "unknown; using \"delegates\"", cc);
                }
                out->continue_cut_reply = JC_CUTCONT_DELEGATES;
            }
        }
        /* M163a: kinetic (physical-actuation) posture -- mirrors the M153
         * privileged block. Default ask => an unattended run refuses. */
        {
            const char *kc = jc_json_get_str(root, "kineticCommands", "ask");
            if (strcmp(kc, "deny") == 0) {
                out->kinetic_commands = JC_PRIVPOL_DENY;
            } else if (strcmp(kc, "allow") == 0) {
                out->kinetic_commands = JC_PRIVPOL_ALLOW;
            } else {
                if (strcmp(kc, "ask") != 0) {
                    jc_logf(JC_LOG_WARN, "config: kineticCommands \"%s\" "
                            "unknown; using \"ask\"", kc);
                }
                out->kinetic_commands = JC_PRIVPOL_ASK;
            }
            parse_str_array(jc_json_get_obj(root, "kineticCommandsAllow"),
                            &out->kinetic_allow, a);
            parse_str_array(jc_json_get_obj(root, "kineticShellPrefixes"),
                            &out->kinetic_prefixes, a);
            out->kinetic_audit = jc_json_get_bool_lenient(root, "kineticAudit", 1);
        }
        /* M163b: sound I/O backends (config "sound"). */
        {
            const cJSON *snd = jc_json_get_obj(root, "sound");
            if (cJSON_IsObject(snd)) {
                const cJSON *pl = jc_json_get_obj(snd, "play");
                const cJSON *rc = jc_json_get_obj(snd, "record");
                if (cJSON_IsObject(pl)) {
                    const char *s = jc_json_get_str(pl, "command", NULL);
                    out->sound.play_command =
                        (s != NULL) ? jc_arena_strdup(a, s) : NULL;
                    s = jc_json_get_str(pl, "shell", NULL);
                    out->sound.play_shell =
                        (s != NULL) ? jc_arena_strdup(a, s) : NULL;
                    parse_str_array(jc_json_get_obj(pl, "args"),
                                    &out->sound.play_args, a);
                }
                if (cJSON_IsObject(rc)) {
                    const char *s = jc_json_get_str(rc, "command", NULL);
                    out->sound.record_command =
                        (s != NULL) ? jc_arena_strdup(a, s) : NULL;
                    s = jc_json_get_str(rc, "shell", NULL);
                    out->sound.record_shell =
                        (s != NULL) ? jc_arena_strdup(a, s) : NULL;
                    parse_str_array(jc_json_get_obj(rc, "args"),
                                    &out->sound.record_args, a);
                }
                out->sound.play_timeout =
                    jc_json_clamp_long(jc_json_get_num(snd, "playTimeoutSeconds", 0.0));
                out->sound.record_max =
                    jc_json_clamp_long(jc_json_get_num(snd, "recordMaxSeconds", 0.0));
            }
        }
        /* M159: `control` opens the mid-run control socket -- boolean true
         * (default path) or a string socket path. Off by default.
         * M843: the boolean is read leniently. A `1` used to be ignored, and
         * an "on" or "off" became a socket PATH of that name -- "off" turned
         * the socket on. A string that is a bool word is the bool; any other
         * string is still a path. */
        {
            const cJSON *cv = jc_json_get_obj(root, "control");
            int word = 0;
            if (cJSON_IsString(cv) && cv->valuestring != NULL &&
                cv->valuestring[0] != '\0' &&
                !jc_bool_from_word(cv->valuestring, &word)) {
                out->control_on = 1;
                out->control_path = jc_arena_strdup(a, cv->valuestring);
            } else if (cv != NULL) {
                out->control_on = jc_json_get_bool_lenient(root, "control", 0);
            }
        }
        out->max_parallel_agents =
            jc_json_clamp_int(jc_json_get_num(root, "maxParallelAgents", lite ? 1.0 : 0.0));
        out->parallel_verify =
            jc_json_get_bool_lenient(root, "parallelVerify", 0); /* M144 */
        if (out->max_parallel_agents < 0) {
            out->max_parallel_agents = 0;
        }
        out->parallel_task_timeout =
            jc_json_clamp_long(jc_json_get_num(root, "parallelTaskTimeout", 0.0));
        if (out->parallel_task_timeout < 0) {
            out->parallel_task_timeout = 0;
        }
        /* def-377 W3.3/W4.4 (M1194): the `parallelSupervise` object, read
         * LENIENT (config a person writes -- a number as a string is read, prose
         * falls to the default, per the CLAUDE.md bool/num rule). All members in
         * SECONDS (the note's unit decision, run 0059). W3.4: its own object,
         * NOT parallelTaskTimeout's name or path. An unknown `action` is a NAMED
         * config error (the value, the knob and the fallback) and runs as report
         * -- not a silent default. */
        {
            cJSON *sup = jc_json_get_obj(root, "parallelSupervise");
            if (cJSON_IsObject(sup)) {
                out->parallel_sup_no_edit_sec =
                    jc_json_clamp_long(jc_json_get_num_lenient(sup, "noEditSec",
                        (double)JC_PAR_SUP_NO_EDIT_SEC));
                if (out->parallel_sup_no_edit_sec < 0) {
                    out->parallel_sup_no_edit_sec = JC_PAR_SUP_NO_EDIT_SEC;
                }
                out->parallel_sup_placeholders =
                    jc_json_clamp_int(jc_json_get_num_lenient(sup, "placeholders",
                        (double)JC_PAR_SUP_PLACEHOLDERS));
                if (out->parallel_sup_placeholders < 0) {
                    out->parallel_sup_placeholders = JC_PAR_SUP_PLACEHOLDERS;
                }
                out->parallel_sup_grace_sec =
                    jc_json_clamp_long(jc_json_get_num_lenient(sup, "graceSec",
                        (double)JC_PAR_SUP_GRACE_SEC));
                if (out->parallel_sup_grace_sec < 0) {
                    out->parallel_sup_grace_sec = JC_PAR_SUP_GRACE_SEC;
                }
                {
                    const char *act = jc_json_get_str(sup, "action", "report");
                    if (strcmp(act, "report") == 0) {
                        out->parallel_sup_action = JC_PAR_SUP_REPORT;
                    } else if (strcmp(act, "wrapup") == 0) {
                        out->parallel_sup_action = JC_PAR_SUP_WRAPUP;
                    } else if (strcmp(act, "stop") == 0) {
                        out->parallel_sup_action = JC_PAR_SUP_STOP;
                    } else {
                        /* W4.4: name the value, the knob and the fallback -- the
                         * jichi tone of parallelTestEdits/privilegedCommands. */
                        jc_logf(JC_LOG_WARN,
                                "config: parallelSupervise.action \"%s\" "
                                "unknown; using \"report\"", act);
                        out->parallel_sup_action = JC_PAR_SUP_REPORT;
                    }
                }
            }
        }
        out->daemon_workers =
            jc_json_clamp_int(jc_json_get_num(root, "daemonWorkers", 0.0));
        if (out->daemon_workers < 0) {
            out->daemon_workers = 0;
        }
        out->daemon_worker_timeout =
            jc_json_clamp_long(jc_json_get_num(root, "daemonWorkerTimeout", 0.0));
        if (out->daemon_worker_timeout < 0) {
            out->daemon_worker_timeout = 0;
        }
        {
            cJSON *route = jc_json_get_obj(root, "routing");
            if (cJSON_IsObject(route)) {
                out->routing.enabled =
                    jc_json_get_bool_lenient(route, "enabled", 1);
                out->routing.fast = jc_json_dup_str(route, "fast", a);
                out->routing.strong = jc_json_dup_str(route, "strong", a);
                out->routing.escalate_on_verify =
                    jc_json_get_bool_lenient(route, "escalateOnVerify", 1);
                out->routing.escalate_on_error =
                    jc_json_get_bool_lenient(route, "escalateOnError", 0);
                out->routing.escalate_on_stall =
                    jc_json_get_bool_lenient(route, "escalateOnStall", 1);
                /* M288: accepts a percentage, or a bool for convenience --
                 * `false` disables, `true` selects the default threshold.
                 * M843: the bool in any lenient spelling. A "false" used to
                 * fall to the number reader, which returned the DEFAULT
                 * percentage -- escalation on. A number is still a
                 * percentage. */
                {
                    cJSON *ec = cJSON_GetObjectItem(route,
                                                    "escalateOnContext");
                    int word = 0;
                    if (cJSON_IsBool(ec) ||
                        (cJSON_IsString(ec) && ec->valuestring != NULL &&
                         jc_bool_from_word(ec->valuestring, &word))) {
                        out->routing.escalate_on_context =
                            jc_json_get_bool_lenient(route, "escalateOnContext",
                                                     0)
                                ? JC_ROUTE_CONTEXT_PCT : 0;
                    } else if (ec != NULL) {
                        out->routing.escalate_on_context =
                            jc_json_clamp_int(jc_json_get_num_lenient(route,
                                                         "escalateOnContext",
                                                         JC_ROUTE_CONTEXT_PCT));
                    }
                }
            }
        }
        /* Retrieval tuning (M60): hybrid lexical+dense fusion + query rewrite. */
        {
            cJSON *ret = jc_json_get_obj(root, "retrieval");
            if (cJSON_IsObject(ret)) {
                if (jc_json_get_obj(ret, "hybrid") != NULL) {
                    out->retrieval.hybrid =
                        jc_json_get_bool_lenient(ret, "hybrid", 1) ? 1 : 0;
                }
                out->retrieval.rrf_k =
                    jc_json_clamp_int(jc_json_get_num(ret, "rrfK", 0.0));
                {
                    const char *qr = jc_json_get_str(ret, "queryRewrite", NULL);
                    if (qr != NULL) {
                        if (strcmp(qr, "hyde") == 0) {
                            out->retrieval.query_rewrite = JC_QR_HYDE;
                        } else if (strcmp(qr, "multiquery") == 0) {
                            out->retrieval.query_rewrite = JC_QR_MULTIQUERY;
                        } else {
                            out->retrieval.query_rewrite = JC_QR_OFF;
                        }
                    }
                }
            }
        }
        /* Tool profile (M74): "auto" (default) / "core" / "full". */
        {
            const char *tp = jc_json_get_str(root, "toolProfile", NULL);
            if (tp != NULL) {
                if (strcmp(tp, "core") == 0) {
                    out->tool_profile = 1;
                } else if (strcmp(tp, "full") == 0) {
                    out->tool_profile = 0;
                } else {
                    out->tool_profile = -1; /* "auto" or anything else */
                }
            }
        }
        /* Auto-context injection (M61): opt-in auto-RAG. */
        out->auto_context = jc_json_get_bool_lenient(root, "autoContext", 0);
        out->auto_context_top_k =
            jc_json_clamp_int(jc_json_get_num(root, "autoContextTopK", 0.0));
        out->auto_context_max_tokens =
            jc_json_clamp_long(jc_json_get_num(root, "autoContextMaxTokens", 0.0));
        {
            const char *src = jc_json_get_str(root, "autoContextSources", NULL);
            if (src != NULL) {
                if (strcmp(src, "codebase") == 0) {
                    out->auto_context_sources = JC_ACTX_CODEBASE;
                } else if (strcmp(src, "docs") == 0) {
                    out->auto_context_sources = JC_ACTX_DOCS;
                } else {
                    out->auto_context_sources = JC_ACTX_BOTH;
                }
            }
        }
        out->learn_on_stop = jc_json_get_bool_lenient(root, "learnOnStop", 0);
        /* Global model-call timeouts (M22); per-model blocks override this. */
        parse_timeouts(jc_json_get_obj(root, "timeouts"), &out->timeouts);
        /* M1006: the strictness dials -- the dirty-tree dispatch guard's mode.
         * `jc_json_get_obj(root, "strictness")` is the read the config-trust
         * lint holds against the table. The value is read LENIENTLY: a real
         * `off`/`warn`/`refuse` string (case-insensitive) wins; anything else --
         * a number, prose, a typo, a missing key or a non-object -- falls
         * through to the init default (WARN). That is the M519/M168 rule: a
         * typo must never silently tighten OR loosen a fence. */
        {
            const cJSON *st = jc_json_get_obj(root, "strictness");
            if (cJSON_IsObject(st)) {
                const char *dm = jc_json_get_str(st, "dirtyDispatch", NULL);
                if (dm != NULL && dm[0] != '\0') {
                    if (jc_ci_eq(dm, "off")) {
                        out->strictness.dirty_dispatch = JC_DIRTYDISPATCH_OFF;
                    } else if (jc_ci_eq(dm, "warn")) {
                        out->strictness.dirty_dispatch = JC_DIRTYDISPATCH_WARN;
                    } else if (jc_ci_eq(dm, "refuse")) {
                        out->strictness.dirty_dispatch = JC_DIRTYDISPATCH_REFUSE;
                    } else {
                        /* M1006-a: the typo must be LOUD, not just keep the
                         * fence. The M519 fall-through stands (a typo does not
                         * tighten or loosen the guard -- `warn` stays in
                         * effect), but a present-but-unrecognised value is an
                         * operator mistake nobody can see until a dirty
                         * dispatch is refused or never refused. Name it at
                         * load, in the tree's unknown-value idiom (the
                         * continueCutReply / kineticCommands `unknown; using`
                         * notices). `jichi doctor` prints the effective mode
                         * from the config file, so the operator checks the
                         * drive by effect. */
                        jc_logf(JC_LOG_WARN,
                                "config: strictness.dirtyDispatch \"%s\" is "
                                "unknown (expect \"off\", \"warn\" or "
                                "\"refuse\"); \"warn\" is in effect", dm);
                    }
                }
                /* def-415: strictness.unreadableFence, warn (the default) or
                 * refuse. Read as dirtyDispatch is: a real word wins, and a
                 * word that is neither is said aloud while warn stays in
                 * effect. There is no "off": the reading of an unreadable
                 * fence value is strict in every case, and a report that can
                 * be switched off is the silence the decision ended. */
                {
                    const char *uf = jc_json_get_str(st, "unreadableFence",
                                                     NULL);
                    if (uf != NULL && uf[0] != '\0') {
                        if (jc_ci_eq(uf, "warn")) {
                            out->strictness.unreadable_fence = 0;
                        } else if (jc_ci_eq(uf, "refuse")) {
                            out->strictness.unreadable_fence = 1;
                        } else {
                            jc_logf(JC_LOG_WARN,
                                    "config: strictness.unreadableFence "
                                    "\"%s\" is unknown (expect \"warn\" or "
                                    "\"refuse\"); \"warn\" is in effect", uf);
                        }
                    }
                }
            }
        }
        /* M-L2: the dead-stream fence lives in the same "timeouts" block but is
         * NOT a -1-unset precedence tier -- it has a real default (900) and stays
         * on. Absent key => keep the 900 set at init; a present value wins. */
        {
            const cJSON *to = jc_json_get_obj(root, "timeouts");
            double ds = jc_json_get_num(to, "deadStream", -1.0);
            if (ds >= 0.0) {   /* key present (absent => keep the 900 default) */
                out->dead_stream_secs = clamp_timeout(ds);
                if (out->dead_stream_secs < 0) {
                    out->dead_stream_secs = 0;   /* explicit off */
                }
            }
        }
        /* M813 (P4b): the disk-fence floors. Absent => keep the defaults. */
        {
            double fm = jc_json_get_num(root, "diskFloorMb", -1.0);
            double ff = jc_json_get_num(root, "diskFloorFiles", -1.0);
            if (fm >= 0.0) {
                out->disk_floor_mb = fm;
            }
            if (ff >= 0.0) {
                out->disk_floor_files = ff;
            }
        }
    }

    /* M851: an untrusted project file's narrowing keys, applied now that the
     * user's own values (and the machine-aware defaults) are parsed -- each
     * only where it is stricter; the rest are listed as ignored. */
    if (trust_narrow != NULL) {
        jc_cfgtrust_apply_narrowing(out, trust_narrow, &out->project_ignored,
                                    a);
        cJSON_Delete(trust_narrow);
        trust_narrow = NULL;
    }
    cJSON_Delete(root);
    jc_config_set_active(out, 0);
    /* Lite CAPS the context budget at 16384 and that is deliberate:
     * LOW_MEMORY.md publishes the number as part of the tier, and the
     * 965 MB Archos row and the Pi boards depend on it. But
     * effective_limit() (jc_compact.c) prefers this top-level number over
     * the active model's contextLength, so a model DECLARING a larger
     * window was budgeted small with nothing said -- a DEFAULT outranking
     * an EXPLICIT declaration, silently. The cap stays; the silence goes
     * (M458). Only warn when the cap came from lite's default: an
     * explicit contextLimit is the operator's own decision.
     */
    if (lite && !ctx_limit_explicit && out->context_limit > 0 &&
        out->model.context_limit > out->context_limit) {
        jc_logf(JC_LOG_WARN,
                "config: lite caps the context budget at %ld tokens, but "
                "the active model declares contextLength %ld -- budgeting "
                "for %ld. Set \"contextLimit\" explicitly to raise it "
                "(see LOW_MEMORY.md).",
                out->context_limit, out->model.context_limit,
                out->context_limit);
    }
    return JC_OK;
}

jc_status jc_config_load(const char *path_or_null, int low_resource,
                         struct jc_config *out, struct jc_arena *a)
{
    return config_load_impl(path_or_null, NULL, low_resource, out, a);
}

jc_status jc_config_load_json(const char *json_text, int low_resource,
                              struct jc_config *out, struct jc_arena *a)
{
    if (json_text == NULL || json_text[0] == '\0') {
        return JC_ERR_INVALID;
    }
    return config_load_impl(NULL, json_text, low_resource, out, a);
}

void jc_config_free(struct jc_config *c)
{
    jc_size i;
    jc_vec_free(&c->project_ignored);   /* M851: the strings are on the arena */
    for (i = 0; i < c->mcp_servers.len; i++) {
        struct jc_mcp_server_cfg *s =
            (struct jc_mcp_server_cfg *)jc_vec_at(&c->mcp_servers, i);
        jc_vec_free(&s->args);
        jc_vec_free(&s->env);
        jc_vec_free(&s->headers);
        jc_vec_free(&s->auto_approve);
        jc_vec_free(&s->deny);
    }
    jc_vec_free(&c->mcp_servers);
    for (i = 0; i < c->lsp_servers.len; i++) {
        struct jc_lsp_server_cfg *s =
            (struct jc_lsp_server_cfg *)jc_vec_at(&c->lsp_servers, i);
        jc_vec_free(&s->args);
        jc_vec_free(&s->extensions);
    }
    jc_vec_free(&c->lsp_servers);
    for (i = 0; i < c->user_tools.len; i++) {
        struct jc_user_tool_cfg *t =
            (struct jc_user_tool_cfg *)jc_vec_at(&c->user_tools, i);
        jc_vec_free(&t->args);
        jc_vec_free(&t->env);
    }
    jc_vec_free(&c->user_tools);
    jc_vec_free(&c->docs); /* entries are arena strings; just free the vec (M34a) */
    jc_vec_free(&c->shell_fence_allow); /* arena strings; free the vec only (M831) */
    {
        int hi;
        for (hi = 0; hi < JC_HOOK_EVENT_COUNT; hi++) {
            struct jc_vec *ev = &c->hooks.events[hi];
            jc_size mi;
            for (mi = 0; mi < ev->len; mi++) {
                struct jc_hook_matcher_cfg *mc =
                    (struct jc_hook_matcher_cfg *)jc_vec_at(ev, mi);
                jc_size ci;
                for (ci = 0; ci < mc->commands.len; ci++) {
                    struct jc_hook_cmd_cfg *cc =
                        (struct jc_hook_cmd_cfg *)jc_vec_at(&mc->commands, ci);
                    jc_vec_free(&cc->args);
                }
                jc_vec_free(&mc->commands);
            }
            jc_vec_free(ev);
        }
    }
    jc_vec_free(&c->privileged_allow); /* M153 */
    jc_vec_free(&c->kinetic_allow);    /* M163a */
    jc_vec_free(&c->kinetic_prefixes);
    jc_vec_free(&c->sound.play_args);  /* M163b */
    jc_vec_free(&c->sound.record_args);
    jc_vec_free(&c->permissions.allow);
    jc_vec_free(&c->permissions.deny);
    jc_vec_free(&c->instructions);
    jc_vec_free(&c->commit_trailers);
    jc_vec_free(&c->commit_trailers_unique);
    jc_vec_free(&c->edit_scope);
    jc_vec_free(&c->ignore_dirs);
    jc_vec_free(&c->parallel_metric_pins);   /* M875 */
    jc_vec_free(&c->design_docs);
    jc_vec_free(&c->reference_roots);
    jc_vec_free(&c->secret_env);        /* M1043-a: arena strings; free the vec */
    jc_vec_free(&c->models);
}

int jc_config_model_count(const struct jc_config *c)
{
    return (int)c->models.len;
}

/* F44: how many entries NAME a model. The built-in configuration holds one
 * empty entry (no name, no model id, no address), which is a slot and not a
 * model: a listing or a count that includes it describes a model that does
 * not exist. */
int jc_config_named_model_count(const struct jc_config *c)
{
    jc_size i;
    int n = 0;
    for (i = 0; i < c->models.len; i++) {
        const struct jc_model_cfg *m =
            (const struct jc_model_cfg *)jc_vec_at(
                (struct jc_vec *)&c->models, i);
        if (m->model != NULL && m->model[0] != '\0') {
            n++;
        }
    }
    return n;
}

struct jc_model_cfg *jc_config_model_at(struct jc_config *c, int i)
{
    if (i < 0 || (jc_size)i >= c->models.len) {
        return NULL;
    }
    return (struct jc_model_cfg *)jc_vec_at(&c->models, (jc_size)i);
}

int jc_config_cost_model_on(int cfg, int prompt_cache_on)
{
    if (cfg == 0 || cfg == 1) {
        return cfg;             /* an explicit choice wins outright */
    }
    return prompt_cache_on ? 0 : 1;
}

void jc_config_resolve_prompt_cache(struct jc_config *c)
{
    jc_size i;
    int g = c->prompt_cache; /* global tri-state */
    if (c == NULL) {
        return;
    }
    for (i = 0; i < c->models.len; i++) {
        struct jc_model_cfg *m =
            (struct jc_model_cfg *)jc_vec_at(&c->models, i);
        m->prompt_cache = (m->prompt_cache_cfg != -1) ? m->prompt_cache_cfg
                        : (g != -1 ? g : 1);
        m->prompt_cache_1h = c->prompt_cache_1h; /* global TTL choice (M31e) */
    }
    c->model.prompt_cache = (c->model.prompt_cache_cfg != -1)
                          ? c->model.prompt_cache_cfg
                          : (g != -1 ? g : 1);
    c->model.prompt_cache_1h = c->prompt_cache_1h;
}

jc_status jc_config_set_active(struct jc_config *c, int i)
{
    struct jc_model_cfg *m = jc_config_model_at(c, i);
    if (m == NULL) {
        return JC_ERR_INVALID;
    }
    c->active = i;
    c->model = *m; /* shallow copy; strings are arena-owned and shared */
    jc_config_resolve_prompt_cache(c); /* keep effective prompt_cache current */
    return JC_OK;
}

/* Case-insensitive substring test. */
static int ci_contains(const char *hay, const char *needle)
{
    jc_size hn, nn, i, j;
    if (hay == NULL || needle == NULL) {
        return 0;
    }
    hn = strlen(hay);
    nn = strlen(needle);
    if (nn == 0) {
        return 1;
    }
    if (nn > hn) {
        return 0;
    }
    for (i = 0; i + nn <= hn; i++) {
        for (j = 0; j < nn; j++) {
            int a = tolower((unsigned char)hay[i + j]);
            int b = tolower((unsigned char)needle[j]);
            if (a != b) {
                break;
            }
        }
        if (j == nn) {
            return 1;
        }
    }
    return 0;
}

const struct jc_alias_cfg *jc_config_find_alias(const struct jc_config *c,
                                                const char *name)
{
    jc_size i;
    if (c == NULL || name == NULL) {
        return NULL;
    }
    for (i = 0; i < c->aliases.len; i++) {
        const struct jc_alias_cfg *al =
            (const struct jc_alias_cfg *)jc_vec_at((struct jc_vec *)&c->aliases,
                                                   i);
        if (al->name != NULL && strcmp(al->name, name) == 0) {
            return al;
        }
    }
    return NULL;
}

/* An all-decimal selector is read as a 1-based index. Shared by
 * jc_config_find_model and jc_config_selector_check so the lint cannot drift
 * from the resolver it is meant to predict. */
static int sel_all_digits(const char *s)
{
    const char *p = s;
    if (p == NULL || *p == '\0') {
        return 0;
    }
    while (*p != '\0') {
        if (*p < '0' || *p > '9') {
            return 0;
        }
        p++;
    }
    return 1;
}

int jc_config_find_model(const struct jc_config *c, const char *selector)
{
    int i;
    int n = jc_config_model_count(c);

    if (selector == NULL || selector[0] == '\0') {
        return -1;
    }
    /* All-decimal selector => 1-based index. */
    if (sel_all_digits(selector)) {
        int idx = atoi(selector) - 1;
        if (idx >= 0 && idx < n) {
            return idx;
        }
        return -1;
    }
    /* Otherwise match a substring of the name or model id. */
    for (i = 0; i < n; i++) {
        struct jc_model_cfg *m =
            (struct jc_model_cfg *)jc_vec_at((struct jc_vec *)&c->models,
                                             (jc_size)i);
        if (ci_contains(m->name, selector) ||
            ci_contains(m->model, selector)) {
            return i;
        }
    }
    return -1;
}

enum jc_selector_status jc_config_selector_check(const struct jc_config *c,
                                                const char *selector,
                                                int *nmatch)
{
    int i;
    int n;
    int hits = 0;
    unsigned role;

    if (nmatch != NULL) {
        *nmatch = 0;
    }
    /* An absent selector means "use the active model": always valid. */
    if (selector == NULL || selector[0] == '\0') {
        return JC_SEL_OK;
    }
    n = jc_config_model_count(c);
    if (sel_all_digits(selector)) {
        int idx = atoi(selector) - 1;
        return (idx >= 0 && idx < n) ? JC_SEL_OK : JC_SEL_NONE;
    }
    for (i = 0; i < n; i++) {
        struct jc_model_cfg *m =
            (struct jc_model_cfg *)jc_vec_at((struct jc_vec *)&c->models,
                                             (jc_size)i);
        if (ci_contains(m->name, selector) ||
            ci_contains(m->model, selector)) {
            hits++;
        }
    }
    if (nmatch != NULL) {
        *nmatch = hits;
    }
    if (hits == 1) {
        return JC_SEL_OK;
    }
    if (hits > 1) {
        return JC_SEL_AMBIGUOUS;
    }
    /* No name/id match: the resolvers fall back to reading it as a role. */
    role = jc_config_role_flag(selector);
    if (role != 0u) {
        return (jc_config_find_by_role(c, role) >= 0) ? JC_SEL_OK
                                                      : JC_SEL_ROLE_EMPTY;
    }
    return JC_SEL_NONE;
}

int jc_config_find_by_role(const struct jc_config *c, unsigned role)
{
    int i;
    int n = jc_config_model_count(c);
    for (i = 0; i < n; i++) {
        struct jc_model_cfg *m =
            (struct jc_model_cfg *)jc_vec_at((struct jc_vec *)&c->models,
                                             (jc_size)i);
        if ((m->roles & role) != 0u) {
            return i;
        }
    }
    return -1;
}

void jc_config_models_for_role_list(const struct jc_config *c, unsigned role,
                                    struct jc_sb *sb)
{
    int i;
    int n = jc_config_model_count(c);
    for (i = 0; i < n; i++) {
        struct jc_model_cfg *m =
            (struct jc_model_cfg *)jc_vec_at((struct jc_vec *)&c->models,
                                             (jc_size)i);
        const char *id;
        if ((m->roles & role) == 0u) {
            continue;
        }
        id = (m->name != NULL && m->name[0] != '\0') ? m->name : m->model;
        jc_sb_append(sb, id != NULL ? id : "(unnamed)");
        if (m->description != NULL && m->description[0] != '\0') {
            jc_sb_append(sb, " \xe2\x80\x94 "); /* em dash */
            jc_sb_append(sb, m->description);
        }
        jc_sb_append_char(sb, '\n');
    }
}

/* Resolve a routing selector (name/index, else a role name) to a model index. */
static int routing_resolve_one(const struct jc_config *c, const char *sel)
{
    int idx;
    unsigned role;

    if (sel == NULL || sel[0] == '\0') {
        return -1;
    }
    idx = jc_config_find_model(c, sel);
    if (idx >= 0) {
        return idx;
    }
    role = jc_config_role_flag(sel);
    if (role != 0u) {
        return jc_config_find_by_role(c, role);
    }
    return -1;
}

int jc_config_tool_profile_core(const struct jc_config *c, long context_limit)
{
    if (c == NULL) {
        return 0;
    }
    if (c->tool_profile == 1) {
        return 1;                /* explicit core */
    }
    if (c->tool_profile == 0) {
        return 0;                /* explicit full */
    }
    /* auto: core when lite, or when the budget is known and small. */
    if (c->low_resource) {
        return 1;
    }
    return (context_limit > 0 && context_limit < JC_TOOL_PROFILE_AUTO_BELOW)
           ? 1 : 0;
}

long jc_config_effective_max_tokens(long configured, long context_limit)
{
    long v;
    if (configured > 0) {
        return configured;
    }
    if (context_limit > 0) {
        /* ~1/5 of the window: stays under the ~80% compaction target, so
         * max_tokens + prompt still fits and the proxy won't 400. Bounded so a
         * huge context doesn't request an absurd cap and a tiny one still gets a
         * usable amount. */
        v = context_limit / 5;
        if (v > 16384) {
            v = 16384;
        }
        if (v < 512) {
            v = 512;
        }
        return v;
    }
    return JC_DEFAULT_MAX_TOKENS;
}

int jc_config_context_escalate(long est_tokens, long fast_limit,
                               long strong_limit, int pct)
{
    if (pct <= 0 || fast_limit <= 0 || strong_limit <= 0) {
        return 0;                       /* disabled, or a window is unknown */
    }
    if (strong_limit <= fast_limit) {
        return 0;                       /* no room to gain: never escalate */
    }
    /* Compare in tokens*100 to stay in integer arithmetic. Both sides are
     * bounded by real context windows (~1e6 at the extreme), so the products
     * cannot overflow a 32-bit long. */
    return (est_tokens * 100L >= fast_limit * (long)pct) ? 1 : 0;
}

int jc_config_context_deescalate(long est_tokens, long fast_limit, int pct)
{
    int down;

    if (pct <= 0 || fast_limit <= 0) {
        return 0;                       /* disabled, or the window is unknown */
    }
    down = pct - JC_ROUTE_DEESCALATE_GAP;
    if (down <= 0) {
        return 0;                       /* gap swallows the threshold: never */
    }
    /* Same integer arithmetic and the same bounds argument as the escalate side,
     * so the two thresholds are directly comparable and 55% really is below 75%. */
    return (est_tokens * 100L <= fast_limit * (long)down) ? 1 : 0;
}

int jc_config_routing_resolve(const struct jc_config *c, int *fast_idx,
                              int *strong_idx)
{
    int f;
    int s;

    if (fast_idx != NULL) {
        *fast_idx = -1;
    }
    if (strong_idx != NULL) {
        *strong_idx = -1;
    }
    if (c == NULL || !c->routing.enabled) {
        return 0;
    }
    f = routing_resolve_one(c, c->routing.fast);
    s = routing_resolve_one(c, c->routing.strong);
    if (f < 0 || s < 0 || f == s) {
        return 0; /* unresolvable or not distinct => routing inert */
    }
    if (fast_idx != NULL) {
        *fast_idx = f;
    }
    if (strong_idx != NULL) {
        *strong_idx = s;
    }
    return 1;
}

int jc_config_fallback_chain(const struct jc_config *c, int idx,
                             const unsigned char *reachable, int *out)
{
    int n = jc_config_model_count(c);
    int cur = idx;
    int hops;

    if (out != NULL) {
        *out = idx;
    }
    if (c == NULL || idx < 0 || idx >= n) {
        return 0;
    }
    /* Bounded by the model count so a fallback cycle can't loop forever. */
    for (hops = 0; hops <= n; hops++) {
        struct jc_model_cfg *m;
        if (cur < 0 || cur >= n) {
            break;
        }
        if (reachable == NULL || reachable[cur]) {
            if (out != NULL) {
                *out = cur;
            }
            return 1;
        }
        m = (struct jc_model_cfg *)jc_vec_at((struct jc_vec *)&c->models,
                                             (jc_size)cur);
        if (m->fallback == NULL || m->fallback[0] == '\0') {
            break;
        }
        cur = routing_resolve_one(c, m->fallback);
    }
    if (out != NULL) {
        *out = idx;
    }
    return 0;
}

struct jc_model_cfg *jc_config_model_for_role(struct jc_config *c,
                                              unsigned role)
{
    int i = jc_config_find_by_role(c, role);
    if (i < 0) {
        return NULL;
    }
    return jc_config_model_at(c, i);
}

double jc_config_cost(const struct jc_model_cfg *m, double in_tok,
                      double out_tok, double cache_read, double cache_write)
{
    double read_rate;
    double write_rate;
    if (m == NULL || (m->input_cost <= 0.0 && m->output_cost <= 0.0 &&
                      m->cache_read_cost <= 0.0 && m->cache_write_cost <= 0.0)) {
        return 0.0;
    }
    /* Cached reads/writes bill at their own rate, falling back to the input
     * rate when unpriced (the common case -- cached tokens are simply input). */
    read_rate = (m->cache_read_cost > 0.0) ? m->cache_read_cost : m->input_cost;
    write_rate = (m->cache_write_cost > 0.0) ? m->cache_write_cost
                                             : m->input_cost;
    return (in_tok / 1000000.0) * m->input_cost +
           (cache_read / 1000000.0) * read_rate +
           (cache_write / 1000000.0) * write_rate +
           (out_tok / 1000000.0) * m->output_cost;
}

jc_size jc_config_cap(long configured, jc_size builtin)
{
    return configured > 0 ? (jc_size)configured : builtin;
}

long jc_config_run_timeout(long per_call, long cli, long cfg)
{
    if (per_call > 0) {
        return per_call;
    }
    if (cli > 0) {
        return cli;
    }
    return cfg > 0 ? cfg : 0;
}

/* First tier that is set (>= 0), else the built-in default. */
static long pick_timeout(long cli, long model_v, long global_v, long builtin)
{
    if (cli >= 0) {
        return cli;
    }
    if (model_v >= 0) {
        return model_v;
    }
    if (global_v >= 0) {
        return global_v;
    }
    return builtin;
}

void jc_config_resolve_timeouts(const struct jc_config *c,
                                const struct jc_model_cfg *m,
                                long *connect, long *stall, long *request)
{
    struct jc_timeouts_cfg cli, glob, mod;

    cli.connect = cli.stall = cli.request = -1;
    glob.connect = glob.stall = glob.request = -1;
    mod.connect = mod.stall = mod.request = -1;
    if (c != NULL) {
        cli = c->timeouts_cli;
        glob = c->timeouts;
    }
    if (m != NULL) {
        mod = m->timeouts;
    }
    if (connect != NULL) {
        *connect = pick_timeout(cli.connect, mod.connect, glob.connect,
                                JC_HTTP_CONNECT_TIMEOUT_DEFAULT);
    }
    if (stall != NULL) {
        *stall = pick_timeout(cli.stall, mod.stall, glob.stall,
                              JC_HTTP_STALL_TIMEOUT_DEFAULT);
    }
    if (request != NULL) {
        /* No hard overall cap by default (0 => unbounded; stall guards hangs). */
        *request = pick_timeout(cli.request, mod.request, glob.request, 0L);
    }
}
