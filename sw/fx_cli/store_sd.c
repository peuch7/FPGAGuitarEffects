/* store_sd.c - store.h on the board: FXPRESET.BIN on the SD card. Board only.
 *
 * FatFs comes from the BSP's xilffs library, which vitis/create_workspace.py
 * adds to the platform. Without it (ff.h missing) this still builds, and every
 * call reports STORE_NO_MEDIA: the presets then last until power-off.
 *
 * The card is the boot card (FAT32), so the file sits next to BOOT.BIN. A save
 * writes FXPRESET.TMP first and renames it over the old file, so pulling the
 * power mid-save leaves the old presets, not a torn file.
 */

#include "store.h"

#include <string.h>

#if __has_include("ff.h")
#include "ff.h"

#define STORE_PATH  "0:/FXPRESET.BIN"
#define STORE_TMP   "0:/FXPRESET.TMP"

static FATFS g_fs;
static int   g_mounted;
/* The SD driver moves whole cache lines by DMA: keep its buffer on its own lines. */
static unsigned char g_buf[STORE_MAX] __attribute__((aligned(32)));

static int mount(void)
{
    if (!g_mounted)
        g_mounted = f_mount(&g_fs, "0:/", 1) == FR_OK;    /* 1: now, so a missing card shows */
    return g_mounted;
}

int store_load(void *buf, unsigned size)
{
    FIL f;
    UINT n = 0;
    FRESULT r;

    if (size > STORE_MAX)
        size = STORE_MAX;
    if (!mount())
        return STORE_NO_MEDIA;
    r = f_open(&f, STORE_PATH, FA_READ);
    if (r == FR_NO_FILE)
        return STORE_NO_FILE;
    if (r != FR_OK) {
        g_mounted = 0;                 /* card pulled? mount again next time */
        return STORE_NO_MEDIA;
    }
    r = f_read(&f, g_buf, size, &n);
    f_close(&f);
    if (r != FR_OK)
        return STORE_NO_MEDIA;
    memcpy(buf, g_buf, n);
    return (int)n;
}

int store_save(const void *buf, unsigned size)
{
#if defined(FF_FS_READONLY) && FF_FS_READONLY
    (void)buf;
    (void)size;
    return STORE_NO_MEDIA;
#else
    FIL f;
    UINT n = 0;
    FRESULT r;

    if (size > STORE_MAX || !mount())
        return STORE_NO_MEDIA;
    memcpy(g_buf, buf, size);
    if (f_open(&f, STORE_TMP, FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) {
        g_mounted = 0;
        return STORE_NO_MEDIA;
    }
    r = f_write(&f, g_buf, size, &n);
    if (f_close(&f) != FR_OK || r != FR_OK || n != size)
        return STORE_NO_MEDIA;
    f_unlink(STORE_PATH);              /* f_rename() won't replace a file */
    return f_rename(STORE_TMP, STORE_PATH) == FR_OK ? 0 : STORE_NO_MEDIA;
#endif
}

#else  /* no xilffs in the BSP */

int store_load(void *buf, unsigned size)
{
    (void)buf;
    (void)size;
    return STORE_NO_MEDIA;
}

int store_save(const void *buf, unsigned size)
{
    (void)buf;
    (void)size;
    return STORE_NO_MEDIA;
}

#endif
