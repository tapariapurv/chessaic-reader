#include "tbprobe.h"
#include "cfathom.h"
unsigned ria_tb_open(const char *path) { return tb_init(path) ? TB_LARGEST : 0; }
int ria_tb_wdl(const uint64_t b[8], unsigned ep, bool white) {
    unsigned r = tb_probe_wdl(b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], 0, 0, ep, white);
    return r == TB_RESULT_FAILED ? -1 : (int)r;
}
int ria_tb_root(const uint64_t b[8], unsigned rule50, unsigned ep, bool white, int *out, int limit) {
    unsigned l[TB_MAX_MOVES], r = tb_probe_root(b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], rule50, 0, ep, white, l);
    if (r == TB_RESULT_FAILED || r == TB_RESULT_CHECKMATE || r == TB_RESULT_STALEMATE) return -1;
    int n = 0;
    for (; n < limit && l[n] != TB_RESULT_FAILED; n++) {
        out[n * 5] = TB_GET_FROM(l[n]); out[n * 5 + 1] = TB_GET_TO(l[n]); out[n * 5 + 2] = TB_GET_PROMOTES(l[n]);
        out[n * 5 + 3] = TB_GET_WDL(l[n]); out[n * 5 + 4] = TB_GET_DTZ(l[n]);
    }
    return n;
}
