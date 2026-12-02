/* chain.c - see chain.h. */

#include "chain.h"

#include <stdio.h>
#include <string.h>

#include "knob.h"
#include "fx_platform.h"
#include "store.h"

#define GAIN_MIN_TENTHS  -345
#define GAIN_MAX_TENTHS   330
#define GAIN_STEP_TENTHS   15
#define VOL_MIN_DB        -73
#define VOL_MAX_DB          6

/* The stored presets' file: "FXP1", a slot count, the slots, then an FNV-1a
 * checksum of everything before it. Effects are kept by name, not id, so a
 * preset survives ids being renumbered. Integers are little-endian. */
#define ST_MAGIC  "FXP1"
#define ST_NAME   16                                   /* an effect name, NUL-padded */
#define ST_STAGE  (ST_NAME + 2 * FX_N_KNOBS + 1)       /* name, knobs, bypass */
#define ST_SLOT   (2 + FX_MAX_STAGES * ST_STAGE)       /* used, n, stages */
#define ST_SIZE   (5 + CHAIN_N_STORED * ST_SLOT + 4)

typedef struct {
    uint8_t used, n;
    struct {
        char     name[ST_NAME];
        uint16_t knobs[FX_N_KNOBS];
        uint8_t  bypass;
    } st[FX_MAX_STAGES];
} stored_t;

_Static_assert(ST_SIZE <= STORE_MAX, "the stored presets outgrew store.h's STORE_MAX");

static unsigned    g_revision;
static int         g_gain_tenths;
static int         g_vol_db;
static stored_t    g_stored[CHAIN_N_STORED];
static int         g_on_card;
static const char *g_stored_note = "";

const char *chain_strerror(chain_result_t r)
{
    switch (r) {
    case CHAIN_OK:           return "ok";
    case CHAIN_NO_AUDIO:     return "no audio: applies when samples flow";
    case CHAIN_NO_STORAGE:   return "saved until power-off: no sd card";
    case CHAIN_E_POS:        return "no such position";
    case CHAIN_E_DUPLICATE:  return "already in the chain";
    case CHAIN_E_FULL:       return "the chain is full";
    case CHAIN_E_RANGE:      return "value out of range";
    case CHAIN_E_UNKNOWN_FX: return "unknown effect id";
    case CHAIN_E_CODEC:      return "the codec did not answer";
    case CHAIN_E_EMPTY:      return "that preset is empty";
    }
    return "?";
}

static uint32_t fnv1a(const uint8_t *b, unsigned n)
{
    uint32_t h = 2166136261u;
    while (n--)
        h = (h ^ *b++) * 16777619u;
    return h;
}

static void put16(uint8_t *b, unsigned v) { b[0] = (uint8_t)v; b[1] = (uint8_t)(v >> 8); }
static unsigned get16(const uint8_t *b) { return b[0] | (unsigned)b[1] << 8; }

static void stored_write(uint8_t *b)
{
    uint32_t h;
    memcpy(b, ST_MAGIC, 4);
    b[4] = CHAIN_N_STORED;
    for (unsigned i = 0; i < CHAIN_N_STORED; ++i) {
        uint8_t *s = b + 5 + i * ST_SLOT;
        s[0] = g_stored[i].used;
        s[1] = g_stored[i].n;
        for (unsigned j = 0; j < FX_MAX_STAGES; ++j) {
            uint8_t *t = s + 2 + j * ST_STAGE;
            memcpy(t, g_stored[i].st[j].name, ST_NAME);
            for (unsigned k = 0; k < FX_N_KNOBS; ++k)
                put16(t + ST_NAME + 2 * k, g_stored[i].st[j].knobs[k]);
            t[ST_NAME + 2 * FX_N_KNOBS] = g_stored[i].st[j].bypass;
        }
    }
    h = fnv1a(b, ST_SIZE - 4);
    put16(b + ST_SIZE - 4, h & 0xFFFFu);
    put16(b + ST_SIZE - 2, h >> 16);
}

static int stored_read(const uint8_t *b, int len)
{
    uint32_t h;
    if (len != ST_SIZE || memcmp(b, ST_MAGIC, 4) != 0 || b[4] != CHAIN_N_STORED)
        return 0;
    h = fnv1a(b, ST_SIZE - 4);
    if (get16(b + ST_SIZE - 4) != (h & 0xFFFFu) || get16(b + ST_SIZE - 2) != h >> 16)
        return 0;
    for (unsigned i = 0; i < CHAIN_N_STORED; ++i) {
        const uint8_t *s = b + 5 + i * ST_SLOT;
        if (s[1] > FX_MAX_STAGES)
            return 0;
        g_stored[i].used = s[0] ? 1 : 0;
        g_stored[i].n = s[1];
        for (unsigned j = 0; j < FX_MAX_STAGES; ++j) {
            const uint8_t *t = s + 2 + j * ST_STAGE;
            memcpy(g_stored[i].st[j].name, t, ST_NAME);
            g_stored[i].st[j].name[ST_NAME - 1] = '\0';
            for (unsigned k = 0; k < FX_N_KNOBS; ++k)
                g_stored[i].st[j].knobs[k] = (uint16_t)get16(t + ST_NAME + 2 * k);
            g_stored[i].st[j].bypass = t[ST_NAME + 2 * FX_N_KNOBS] ? 1 : 0;
        }
    }
    return 1;
}

void chain_init(void)
{
    static uint8_t buf[ST_SIZE];
    int len;

    g_gain_tenths = 0;
    g_vol_db = 0;
    memset(g_stored, 0, sizeof g_stored);
    len = store_load(buf, sizeof buf);
    g_on_card = len != STORE_NO_MEDIA;
    if (len == STORE_NO_MEDIA)
        g_stored_note = "no SD card: saved presets last until power-off";
    else if (len == STORE_NO_FILE)
        g_stored_note = "on the SD card, none saved yet";
    else if (stored_read(buf, len))
        g_stored_note = "on the SD card";
    else {
        memset(g_stored, 0, sizeof g_stored);
        g_stored_note = "the SD card's preset file is unreadable: starting empty";
    }
}

static chain_result_t commit(const patch_t *p)
{
    patch_result_t r = patch_apply(p);
    ++g_revision;
    return r == PATCH_NO_AUDIO ? CHAIN_NO_AUDIO : CHAIN_OK;
}

static int knobs_in_range(const fx_effect_t *fx, const uint16_t *knobs)
{
    for (unsigned i = 0; i < fx->n_knobs; ++i) {
        const fx_knob_t *k = &fx->knobs[i];
        if (knobs[k->slot] < k->min || knobs[k->slot] > k->max)
            return 0;
    }
    return 1;
}

chain_result_t chain_can_add(const fx_effect_t *fx)
{
    const patch_t *p = patch_current();
    if (patch_index_of(p, fx) >= 0)
        return CHAIN_E_DUPLICATE;
    if (p->n >= FX_MAX_STAGES)
        return CHAIN_E_FULL;
    return CHAIN_OK;
}

chain_result_t chain_insert(unsigned pos, const patch_stage_t *s)
{
    patch_t p = *patch_current();
    chain_result_t r;

    if (pos > p.n)
        return CHAIN_E_POS;
    if ((r = chain_can_add(s->fx)) != CHAIN_OK)
        return r;
    if (!knobs_in_range(s->fx, s->knobs))
        return CHAIN_E_RANGE;
    memmove(&p.stage[pos + 1], &p.stage[pos], (p.n - pos) * sizeof p.stage[0]);
    p.stage[pos] = *s;
    p.n++;
    return commit(&p);
}

chain_result_t chain_remove(unsigned i)
{
    patch_t p = *patch_current();
    if (i >= p.n)
        return CHAIN_E_POS;
    memmove(&p.stage[i], &p.stage[i + 1], (p.n - i - 1) * sizeof p.stage[0]);
    p.n--;
    return commit(&p);
}

chain_result_t chain_move(unsigned from, unsigned to)
{
    patch_t p = *patch_current();
    patch_stage_t s;
    if (from >= p.n || to >= p.n)
        return CHAIN_E_POS;
    s = p.stage[from];
    memmove(&p.stage[from], &p.stage[from + 1], (p.n - from - 1) * sizeof s);
    memmove(&p.stage[to + 1], &p.stage[to], (p.n - to - 1) * sizeof s);
    p.stage[to] = s;
    return commit(&p);
}

chain_result_t chain_set_knobs(unsigned i, const uint16_t knobs[FX_N_KNOBS])
{
    patch_t p = *patch_current();
    if (i >= p.n)
        return CHAIN_E_POS;
    if (!knobs_in_range(p.stage[i].fx, knobs))
        return CHAIN_E_RANGE;
    memcpy(p.stage[i].knobs, knobs, sizeof p.stage[i].knobs);
    return commit(&p);
}

chain_result_t chain_set_bypass(unsigned i, int on)
{
    patch_t p = *patch_current();
    if (i >= p.n)
        return CHAIN_E_POS;
    p.stage[i].bypass = on ? 1 : 0;
    return commit(&p);
}

chain_result_t chain_clear(void)
{
    patch_t p;
    memset(&p, 0, sizeof p);
    return commit(&p);
}

chain_result_t chain_load_preset(unsigned idx)
{
    const fx_preset_t *pr;
    patch_t p;

    if (idx >= fx_n_presets)
        return CHAIN_E_POS;
    pr = &fx_presets[idx];
    memset(&p, 0, sizeof p);
    for (unsigned s = 0; s < pr->n_stages; ++s) {
        p.stage[s].fx = fx_by_id(pr->stages[s].id);
        if (!p.stage[s].fx)                 /* tables out of step: never apply half a preset */
            return CHAIN_E_UNKNOWN_FX;
        memcpy(p.stage[s].knobs, pr->stages[s].knobs, sizeof p.stage[s].knobs);
    }
    p.n = pr->n_stages;
    return commit(&p);
}

chain_result_t chain_set_gain(int tenths_db)
{
    if (tenths_db < GAIN_MIN_TENTHS || tenths_db > GAIN_MAX_TENTHS)
        return CHAIN_E_RANGE;
    if (codec_set_line_in_db(tenths_db))
        return CHAIN_E_CODEC;
    /* The step codec_set_line_in_db() picked: the nearest one, ties upward. */
    g_gain_tenths = (tenths_db - GAIN_MIN_TENTHS + GAIN_STEP_TENTHS / 2) / GAIN_STEP_TENTHS
                        * GAIN_STEP_TENTHS + GAIN_MIN_TENTHS;
    ++g_revision;
    return CHAIN_OK;
}

chain_result_t chain_set_vol(int db)
{
    if (db < VOL_MIN_DB || db > VOL_MAX_DB)
        return CHAIN_E_RANGE;
    if (codec_set_headphone_db(db))
        return CHAIN_E_CODEC;
    g_vol_db = db;
    ++g_revision;
    return CHAIN_OK;
}

int chain_gain(void)
{
    return g_gain_tenths;
}

int chain_vol(void)
{
    return g_vol_db;
}

int chain_preset_match(void)
{
    const patch_t *p = patch_current();
    if (p->bypass_all)
        return -1;
    for (unsigned i = 0; i < fx_n_presets; ++i) {
        const fx_preset_t *pr = &fx_presets[i];
        unsigned s;
        if (pr->n_stages != p->n)
            continue;
        for (s = 0; s < p->n; ++s)
            if (p->stage[s].bypass || p->stage[s].fx->id != pr->stages[s].id ||
                memcmp(p->stage[s].knobs, pr->stages[s].knobs, sizeof p->stage[s].knobs) != 0)
                break;
        if (s == p->n)
            return (int)i;
    }
    return -1;
}

chain_result_t chain_set_bypass_all(int on)
{
    patch_t p = *patch_current();
    p.bypass_all = on ? 1 : 0;
    return commit(&p);
}

int chain_bypass_all(void)
{
    return patch_current()->bypass_all;
}

chain_result_t chain_save_stored(unsigned i)
{
    static uint8_t buf[ST_SIZE];
    const patch_t *p = patch_current();
    stored_t s;

    if (i >= CHAIN_N_STORED)
        return CHAIN_E_POS;
    memset(&s, 0, sizeof s);
    s.used = 1;
    s.n = (uint8_t)p->n;
    for (unsigned j = 0; j < p->n; ++j) {
        snprintf(s.st[j].name, sizeof s.st[j].name, "%s", p->stage[j].fx->name);
        memcpy(s.st[j].knobs, p->stage[j].knobs, sizeof s.st[j].knobs);
        s.st[j].bypass = p->stage[j].bypass;
    }
    g_stored[i] = s;
    stored_write(buf);
    g_on_card = store_save(buf, sizeof buf) == 0;
    ++g_revision;                      /* nothing in the chain moved, but the panel shows it */
    return g_on_card ? CHAIN_OK : CHAIN_NO_STORAGE;
}

chain_result_t chain_load_stored(unsigned i)
{
    patch_t p;

    if (i >= CHAIN_N_STORED)
        return CHAIN_E_POS;
    if (!g_stored[i].used)
        return CHAIN_E_EMPTY;
    memset(&p, 0, sizeof p);
    for (unsigned j = 0; j < g_stored[i].n; ++j) {
        const fx_effect_t *fx = fx_find(g_stored[i].st[j].name);
        if (!fx || patch_index_of(&p, fx) >= 0)   /* an effect this build lacks: none of it */
            return CHAIN_E_UNKNOWN_FX;
        if (!knobs_in_range(fx, g_stored[i].st[j].knobs))
            return CHAIN_E_RANGE;
        p.stage[j].fx = fx;
        memcpy(p.stage[j].knobs, g_stored[i].st[j].knobs, sizeof p.stage[j].knobs);
        p.stage[j].bypass = g_stored[i].st[j].bypass;
        p.n = j + 1;
    }
    return commit(&p);
}

int chain_stored_used(unsigned i)
{
    return i < CHAIN_N_STORED && g_stored[i].used;
}

int chain_stored_match(void)
{
    const patch_t *p = patch_current();
    if (p->bypass_all)
        return -1;
    for (unsigned i = 0; i < CHAIN_N_STORED; ++i) {
        const stored_t *s = &g_stored[i];
        unsigned j;
        if (!s->used || s->n != p->n)
            continue;
        for (j = 0; j < p->n; ++j)
            if (strcmp(s->st[j].name, p->stage[j].fx->name) != 0 || s->st[j].bypass != p->stage[j].bypass ||
                memcmp(s->st[j].knobs, p->stage[j].knobs, sizeof s->st[j].knobs) != 0)
                break;
        if (j == p->n)
            return (int)i;
    }
    return -1;
}

void chain_stored_describe(unsigned i, char *buf, size_t size)
{
    size_t n = 0;
    buf[0] = '\0';
    if (!chain_stored_used(i))
        return;
    if (g_stored[i].n == 0) {
        snprintf(buf, size, "empty chain");
        return;
    }
    for (unsigned j = 0; j < g_stored[i].n && n < size; ++j)
        n += (size_t)snprintf(buf + n, size - n, "%s%s%s", j ? " > " : "", g_stored[i].st[j].name,
                              g_stored[i].st[j].bypass ? " (bypassed)" : "");
}

int chain_stored_on_card(void)
{
    return g_on_card;
}

const char *chain_stored_note(void)
{
    return g_stored_note;
}

unsigned chain_revision(void)
{
    return g_revision;
}
