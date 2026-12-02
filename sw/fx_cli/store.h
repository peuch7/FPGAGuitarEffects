/* store.h - a few hundred bytes that survive power-off: the stored presets.
 *
 * On the board, a file on the SD card (store_sd.c, through FatFs from the BSP's
 * xilffs library). On a PC, the file named by $FX_STORE (sim/host/host_store.c).
 * chain.c owns what the bytes mean; this only keeps them.
 */

#ifndef FX_STORE_H
#define FX_STORE_H

#define STORE_MAX       1024    /* the most store_load()/store_save() will take */

#define STORE_NO_FILE   (-1)    /* storage works, but nothing has been saved yet */
#define STORE_NO_MEDIA  (-2)    /* no SD card, or a build without the file system */

/* Up to size bytes into buf: how many, or STORE_NO_FILE / STORE_NO_MEDIA. */
int store_load(void *buf, unsigned size);

/* Replaces what was saved: 0, or STORE_NO_MEDIA. A failed save leaves the old
 * contents in place. */
int store_save(const void *buf, unsigned size);

#endif /* FX_STORE_H */
