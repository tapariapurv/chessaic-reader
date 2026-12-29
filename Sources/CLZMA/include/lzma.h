#pragma once
#include <stddef.h>
#include <stdint.h>
typedef struct RiaLzma RiaLzma;
/// Reads up to n compressed bytes; returns the count, 0 at the end.
typedef size_t (*RiaLzmaRead)(void *ctx, uint8_t *buf, size_t n);
/// props: 5-byte LZMA header (lc/lp/pb byte, u32 LE dictionary size). NULL when invalid.
RiaLzma *ria_lzma_new(const uint8_t props[5], RiaLzmaRead read, void *ctx);
/// Decodes up to n bytes into out. Returns the count, or -1 on damaged data.
long ria_lzma_decode(RiaLzma *s, uint8_t *out, size_t n);
void ria_lzma_free(RiaLzma *s);
