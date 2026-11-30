/* host_store.c - store.h on a PC: the file named by $FX_STORE.
 *
 * Without FX_STORE there is no storage at all, like a board with no SD card:
 * every call reports STORE_NO_MEDIA.
 */

#include <stdio.h>
#include <stdlib.h>

#include "store.h"

int store_load(void *buf, unsigned size)
{
    const char *path = getenv("FX_STORE");
    FILE *f;
    size_t n;
    if (!path)
        return STORE_NO_MEDIA;
    if (!(f = fopen(path, "rb")))
        return STORE_NO_FILE;
    n = fread(buf, 1, size, f);
    fclose(f);
    return (int)n;
}

int store_save(const void *buf, unsigned size)
{
    const char *path = getenv("FX_STORE");
    FILE *f;
    size_t n;
    if (!path || !(f = fopen(path, "wb")))
        return STORE_NO_MEDIA;
    n = fwrite(buf, 1, size, f);
    return fclose(f) == 0 && n == size ? 0 : STORE_NO_MEDIA;
}
