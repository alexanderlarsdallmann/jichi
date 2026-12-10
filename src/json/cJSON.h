/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Justus-Liebig-Universität Gießen
 * Author: Alexander-Lars Dallmann */
/* cJSON.h - the cJSON-compatible API subset jichi uses.
 *
 * Part of jichi; the licence is the tree's, stated in the SPDX line above.
 *
 * PROVENANCE: NOT upstream cJSON, and not third-party code. This is an original
 * C89 implementation of the subset of the cJSON API that jichi needs; see
 * cJSON.c for the full note. Only the API is shared, with a few extensions of
 * jichi's own, so upstream cJSON (github.com/DaveGamble/cJSON) is no longer a
 * drop-in replacement for this header and cJSON.c.
 *
 * Numbers are stored as double (valuedouble), with valueint as a truncated int,
 * matching upstream behaviour.
 */

#ifndef cJSON__h
#define cJSON__h

#include <stddef.h> /* size_t, for cJSON_jc_string_bytes (M725) */

#ifdef __cplusplus
extern "C" {
#endif

/* Item types. */
#define cJSON_Invalid 0
#define cJSON_False   1
#define cJSON_True    2
#define cJSON_NULL    4
#define cJSON_Number  8
#define cJSON_String  16
#define cJSON_Array   32
#define cJSON_Object  64
#define cJSON_Raw     128

typedef struct cJSON {
    struct cJSON *next;
    struct cJSON *prev;
    struct cJSON *child;   /* for Array/Object: first element */
    struct cJSON *tail;    /* for Array/Object: last element (M1085/F-05), or NULL when empty */

    int type;

    char  *valuestring;    /* for String/Raw */
    int    valueint;       /* deprecated mirror of valuedouble */
    double valuedouble;    /* for Number */

    char  *string;         /* the key, if this item is in an Object */
} cJSON;

/* Parse / free. */
cJSON *cJSON_Parse(const char *value);
void   cJSON_Delete(cJSON *item);

/* Serialise. Returned buffer is malloc'd; free with cJSON_free. */
char *cJSON_Print(const cJSON *item);
char *cJSON_PrintUnformatted(const cJSON *item);
void  cJSON_free(void *ptr);

/* Object / array access. */
cJSON *cJSON_GetObjectItem(const cJSON *object, const char *string);
cJSON *cJSON_GetObjectItemCaseSensitive(const cJSON *object, const char *string);
cJSON *cJSON_GetArrayItem(const cJSON *array, int index);
int    cJSON_GetArraySize(const cJSON *array);

/* Type predicates. */
int cJSON_IsInvalid(const cJSON *item);
int cJSON_IsFalse(const cJSON *item);
int cJSON_IsTrue(const cJSON *item);
int cJSON_IsBool(const cJSON *item);
int cJSON_IsNull(const cJSON *item);
int cJSON_IsNumber(const cJSON *item);
int cJSON_IsString(const cJSON *item);
int cJSON_IsArray(const cJSON *item);
int cJSON_IsObject(const cJSON *item);

/* Constructors. */
cJSON *cJSON_CreateNull(void);
cJSON *cJSON_CreateTrue(void);
cJSON *cJSON_CreateFalse(void);
cJSON *cJSON_CreateBool(int boolean);
cJSON *cJSON_CreateNumber(double num);
cJSON *cJSON_CreateString(const char *string);
cJSON *cJSON_CreateArray(void);
cJSON *cJSON_CreateObject(void);

/* Mutation. Items are owned by their parent after being added. */
int    cJSON_AddItemToArray(cJSON *array, cJSON *item);
int    cJSON_AddItemToObject(cJSON *object, const char *string, cJSON *item);
/* Replace the object member named `string` with `newitem` (which takes over the
 * key) and free the old item; returns 1 if a member was replaced, else 0. */
int    cJSON_ReplaceItemInObject(cJSON *object, const char *string,
                                 cJSON *newitem);

cJSON *cJSON_AddStringToObject(cJSON *object, const char *name, const char *string);
cJSON *cJSON_AddNumberToObject(cJSON *object, const char *name, double number);
cJSON *cJSON_AddBoolToObject(cJSON *object, const char *name, int boolean);
cJSON *cJSON_AddNullToObject(cJSON *object, const char *name);
cJSON *cJSON_AddObjectToObject(cJSON *object, const char *name);
cJSON *cJSON_AddArrayToObject(cJSON *object, const char *name);

/* jichi extension (M725), not part of the cJSON API, exposed for tests: the
 * bytes the parser has allocated for strings -- keys and values -- since the
 * process started. tests/test_json.c holds each string to its own length. */
size_t cJSON_jc_string_bytes(void);

/* jichi extension (M1085/F-05), not part of the cJSON API, exposed for tests:
 * the number of `next` steps cJSON_AddItemToArray's tail search has walked
 * since process start. tests/test_cjson_append_linear.c holds appending an
 * n-element array to O(n): after the tail cache, n appends walk 0 of these,
 * where the old O(n^2) tail search walked ~n(n-1)/2. */
size_t cJSON_jc_append_steps(void);

/* jichi extensions (M1089), not part of the cJSON API, exposed for tests: the
 * per-parse NODE-COUNT cap. A-06: the parser allocates one node per value, so
 * a large-but-valid reply expands ~40x its bytes into tree memory; the cap
 * (JC_JSON_MAX_NODES, default 1,000,000) bounds the allocations one parse
 * makes and, when reached, makes cJSON_Parse refuse the whole document
 * (NULL). A test lowers the cap for the duration of one parse and restores
 * it -- no jichi code path calls cJSON_jc_set_max_nodes. */
void   cJSON_jc_set_max_nodes(size_t n);
size_t cJSON_jc_get_max_nodes(void);

/* jichi extension (M1094/G3), not part of the cJSON API, exposed for the
 * provider dialects: 1 when the MOST RECENT cJSON_Parse call was refused by
 * the per-parse node cap above (its data would exceed JC_JSON_MAX_NODES),
 * else 0. It does not clear itself -- a parse is atomic, so the flag
 * describes the last cJSON_Parse. A parse that failed for any other reason
 * (malformed JSON) reads 0. The public constructors never set it. A parse
 * with a NULL argument is itself the most recent call and reads 0 (M1278). */
int    cJSON_jc_parse_refused_by_cap(void);

/* Iterate the elements of an Array or Object. */
#define cJSON_ArrayForEach(element, array) \
    for ((element) = ((array) != 0 ? (array)->child : 0); \
         (element) != 0; (element) = (element)->next)

#ifdef __cplusplus
}
#endif

#endif /* cJSON__h */
