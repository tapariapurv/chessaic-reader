#include <stdbool.h>
#include <stdint.h>
/* A small door to Fathom (MIT). Squares are 0 = a1, 1 = b1 … 63 = h8.
   bb: white, black, kings, queens, rooks, bishops, knights, pawns. */
unsigned ria_tb_open(const char *path);   /* the most pieces the tables cover, 0 for none */
int ria_tb_wdl(const uint64_t bb[8], unsigned ep, bool white);   /* 0 loss … 2 draw … 4 win, -1 unknown */
/* Every legal move as from, to, promotion (0, 1 queen, 2 rook, 3 bishop, 4 knight), wdl, dtz. Returns how many, -1 if unknown. */
int ria_tb_root(const uint64_t bb[8], unsigned rule50, unsigned ep, bool white, int *out, int limit);
