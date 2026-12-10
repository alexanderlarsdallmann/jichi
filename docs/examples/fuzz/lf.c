/* lf.c -- the same target for a coverage-guided fuzzer (libFuzzer, part of
 * clang). The fuzzer supplies main() and calls this function with each input. */
#include <stddef.h>
#include "kv.h"

int LLVMFuzzerTestOneInput(const unsigned char *data, size_t len);

int LLVMFuzzerTestOneInput(const unsigned char *data, size_t len)
{
    (void)kv_run((const char *)data, len);
    return 0;
}
