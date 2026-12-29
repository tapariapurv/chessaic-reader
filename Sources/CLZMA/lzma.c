// Small streaming LZMA1 decoder, written from the public LZMA specification.
#include "lzma.h"
#include <stdlib.h>
#include <string.h>

typedef uint16_t P;
struct RiaLzma {
    RiaLzmaRead read; void *ctx;
    uint8_t in[65536]; size_t ip, in_len; int eof;
    uint32_t range, code;
    uint8_t *dict; size_t dsize, dpos; uint64_t total;
    unsigned lc, lp, pb, state; uint32_t rep[4]; uint32_t pending; int done, bad;
    P lit[0x300 << 4];
    P isMatch[12][16], isRep[12], isRep0[12], isRep1[12], isRep2[12], isRep0Long[12][16];
    P slot[4][64], spec[128], align[16];
    struct Len { P c1, c2, low[16][8], mid[16][8], high[256]; } len, repLen;
};

static inline uint8_t nextb(RiaLzma *s) {
    if (s->ip == s->in_len) {
        s->in_len = s->eof ? 0 : s->read(s->ctx, s->in, sizeof s->in); s->ip = 0;
        if (!s->in_len) { if (s->eof++ > 8) s->bad = 1; return 0; }
    }
    return s->in[s->ip++];
}
static inline void norm(RiaLzma *s) { if (s->range < (1u << 24)) { s->range <<= 8; s->code = s->code << 8 | nextb(s); } }
static inline unsigned bit(RiaLzma *s, P *p) {
    uint32_t bound = (s->range >> 11) * *p; unsigned r;
    if (s->code < bound) { s->range = bound; *p += (2048 - *p) >> 5; r = 0; }
    else { s->range -= bound; s->code -= bound; *p -= *p >> 5; r = 1; }
    norm(s); return r;
}
static unsigned tree(RiaLzma *s, P *p, int n) { unsigned m = 1; for (int i = 0; i < n; i++) m = m << 1 | bit(s, p + m); return m - (1u << n); }
static unsigned rtree(RiaLzma *s, P *p, int n) { unsigned m = 1, v = 0; for (int i = 0; i < n; i++) { unsigned b = bit(s, p + m); m = m << 1 | b; v |= b << i; } return v; }
static unsigned lenDec(RiaLzma *s, struct Len *l, unsigned ps) {
    if (!bit(s, &l->c1)) return tree(s, l->low[ps], 3);
    if (!bit(s, &l->c2)) return 8 + tree(s, l->mid[ps], 3);
    return 16 + tree(s, l->high, 8);
}

RiaLzma *ria_lzma_new(const uint8_t p[5], RiaLzmaRead read, void *ctx) {
    unsigned d = p[0]; if (d >= 225) return NULL;
    RiaLzma *s = calloc(1, sizeof *s); if (!s) return NULL;
    s->lc = d % 9; d /= 9; s->lp = d % 5; s->pb = d / 5;
    s->dsize = p[1] | p[2] << 8 | p[3] << 16 | (size_t)p[4] << 24;
    if (s->dsize < 4096) s->dsize = 4096;
    if (s->lc + s->lp > 4 || s->dsize > (1u << 30) || !(s->dict = malloc(s->dsize))) { free(s); return NULL; }
    s->read = read; s->ctx = ctx; s->range = 0xffffffff;
    for (P *q = s->lit; q < (P *)(&s->repLen + 1); q++) *q = 1024;
    if (nextb(s) != 0) s->bad = 1;
    for (int i = 0; i < 4; i++) s->code = s->code << 8 | nextb(s);
    return s;
}
void ria_lzma_free(RiaLzma *s) { if (s) { free(s->dict); free(s); } }

long ria_lzma_decode(RiaLzma *s, uint8_t *out, size_t n) {
    size_t o = 0;
#define PUT(b) do { uint8_t v_ = (b); s->dict[s->dpos] = v_; if (++s->dpos == s->dsize) s->dpos = 0; out[o++] = v_; s->total++; } while (0)
#define BACK(d) s->dict[s->dpos >= (d) ? s->dpos - (d) : s->dpos + s->dsize - (d)]
    while (o < n && !s->bad) {
        if (s->pending) {
            uint32_t d = s->rep[0] + 1;
            while (s->pending && o < n) { PUT(BACK(d)); s->pending--; }
            continue;
        }
        if (s->done) break;
        unsigned ps = s->total & ((1u << s->pb) - 1), st = s->state;
        if (!bit(s, &s->isMatch[st][ps])) {
            unsigned prev = s->total ? BACK(1) : 0;
            P *p = s->lit + 0x300 * (((s->total & ((1u << s->lp) - 1)) << s->lc) + (prev >> (8 - s->lc)));
            unsigned m = 1;
            if (st >= 7) {
                unsigned mb = BACK(s->rep[0] + 1);
                do { unsigned b = mb >> 7 & 1; mb <<= 1; unsigned r = bit(s, p + ((1 + b) << 8) + m); m = m << 1 | r; if (r != b) break; } while (m < 0x100);
            }
            while (m < 0x100) m = m << 1 | bit(s, p + m);
            PUT((uint8_t)m);
            s->state = st < 4 ? 0 : st < 10 ? st - 3 : st - 6;
            continue;
        }
        unsigned len;
        if (bit(s, &s->isRep[st])) {
            if (!s->total) { s->bad = 1; break; }
            if (!bit(s, &s->isRep0[st])) {
                if (!bit(s, &s->isRep0Long[st][ps])) { s->state = st < 7 ? 9 : 11; PUT(BACK(s->rep[0] + 1)); continue; }
            } else {
                uint32_t d;
                if (!bit(s, &s->isRep1[st])) d = s->rep[1];
                else { if (!bit(s, &s->isRep2[st])) d = s->rep[2]; else { d = s->rep[3]; s->rep[3] = s->rep[2]; } s->rep[2] = s->rep[1]; }
                s->rep[1] = s->rep[0]; s->rep[0] = d;
            }
            len = lenDec(s, &s->repLen, ps); s->state = st < 7 ? 8 : 11;
        } else {
            s->rep[3] = s->rep[2]; s->rep[2] = s->rep[1]; s->rep[1] = s->rep[0];
            len = lenDec(s, &s->len, ps); s->state = st < 7 ? 7 : 10;
            unsigned sl = tree(s, s->slot[len < 4 ? len : 3], 6); uint32_t d = sl;
            if (sl >= 4) {
                int nb = (int)(sl >> 1) - 1; d = (2 | (sl & 1)) << nb;
                if (sl < 14) d += rtree(s, s->spec + d - sl, nb);
                else {
                    uint32_t r = 0;
                    for (int i = nb - 4; i > 0; i--) { s->range >>= 1; s->code -= s->range; uint32_t t = 0 - (s->code >> 31); s->code += s->range & t; norm(s); r = (r << 1) + t + 1; }
                    d += r << 4; d += rtree(s, s->align, 4);
                }
            }
            if (d == 0xffffffff) { s->done = 1; break; }
            s->rep[0] = d;
        }
        if (s->rep[0] >= s->dsize || s->rep[0] >= s->total) { s->bad = 1; break; }
        s->pending = len + 2;
    }
    return s->bad ? -1 : (long)o;
}
