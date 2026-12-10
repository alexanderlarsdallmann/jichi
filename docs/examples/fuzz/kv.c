/* kv.c -- a tiny command parser with one planted defect, for docs/FUZZING.md.
 *
 * Each line is a command:   set NAME VALUE     get NAME     del NAME
 * kv_run() returns the number of lines it understood. It keeps no store; the
 * point is the parsing. C89, no dependencies. */
#include <string.h>
#include "kv.h"

static int is_name_char(int c)
{
    return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
}

static int do_set(const char *p, const char *end)
{
    char name[16];
    const char *q = p;
    while (q < end && is_name_char((unsigned char)*q)) {
        q++;
    }
    if (q == p) {
        return 0;
    }
    if ((size_t)(q - p) <= sizeof name) {      /* THE DEFECT: <= must be < */
        memcpy(name, p, (size_t)(q - p));
        name[q - p] = '\0';                    /* 16 letters: writes name[16] */
        return name[0] != '\0';
    }
    return 0;                                  /* too long: refused */
}

int kv_run(const char *text, size_t len)
{
    const char *p = text;
    const char *end = text + len;
    int ok = 0;
    while (p < end) {
        const char *nl = memchr(p, '\n', (size_t)(end - p));
        const char *le = nl != NULL ? nl : end;
        if (le - p > 4 && memcmp(p, "set ", 4) == 0) {
            ok += do_set(p + 4, le);
        } else if (le - p > 4 && (memcmp(p, "get ", 4) == 0 || memcmp(p, "del ", 4) == 0)) {
            ok += 1;
        }
        p = nl != NULL ? nl + 1 : end;
    }
    return ok;
}
