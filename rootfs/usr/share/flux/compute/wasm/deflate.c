/* Flux Compute deflate.wasm: small DEFLATE encoder for the browser worker.
 *
 * Build (needs zig cc or clang with wasm-ld):
 *   tools/build-compute-wasm.sh
 *
 * Fixed-Huffman blocks (RFC 1951) with LZ77 hash chains. No libc, no malloc.
 * The JavaScript side copies input bytes into inbuf(), calls deflate_chunk(),
 * and copies the bytes at out_ptr() back out.
 *
 * deflate_chunk(len, final):
 *   final != 0 -> one complete raw DEFLATE block stream (BFINAL=1), for gzip.
 *   final == 0 -> blocks with BFINAL=0 followed by an empty stored block so
 *                 the output ends on a byte boundary; chunks can be joined and
 *                 finished with the empty final block 0x03 0x00 (zlib job).
 * crc32_chunk(len, crc) -> CRC-32 of inbuf[0..len) for gzip members.
 */
#define MAX_IN (2u * 1024u * 1024u)
#define MAX_OUT (MAX_IN + MAX_IN / 4u + 4096u)
#define WIN 32768u
#define HBITS 15
#define HSIZE (1u << HBITS)
#define MAX_CHAIN 48

static unsigned char inbuf[MAX_IN];
static unsigned char outbuf[MAX_OUT];
static int head[HSIZE];
static int prev[WIN];

static unsigned int out_pos;
static unsigned int bitbuf;
static int bitcnt;
static int overflow;

__attribute__((export_name("in_ptr"))) unsigned int in_ptr(void) {
  return (unsigned int)(unsigned long)inbuf;
}

__attribute__((export_name("out_ptr"))) unsigned int out_ptr(void) {
  return (unsigned int)(unsigned long)outbuf;
}

__attribute__((export_name("max_in"))) int max_in(void) {
  return (int)MAX_IN;
}

static void putbits(unsigned int value, int n) {
  bitbuf |= (value & ((1u << n) - 1u)) << bitcnt;
  bitcnt += n;
  while (bitcnt >= 8) {
    if (out_pos < MAX_OUT) outbuf[out_pos++] = (unsigned char)(bitbuf & 255u);
    else overflow = 1;
    bitbuf >>= 8;
    bitcnt -= 8;
  }
}

static void putbyte(unsigned char c) {
  if (out_pos < MAX_OUT) outbuf[out_pos++] = c;
  else overflow = 1;
}

static void flush_byte(void) {
  if (bitcnt > 0) putbits(0, 8 - bitcnt);
}

static unsigned int revbits(unsigned int v, int n) {
  unsigned int r = 0;
  int i;
  for (i = 0; i < n; i++) {
    r = (r << 1) | (v & 1u);
    v >>= 1;
  }
  return r;
}

/* Huffman codes are written MSB-first into an LSB-first bit stream. */
static void putcode(unsigned int code, int n) {
  putbits(revbits(code, n), n);
}

static void put_litlen(int sym) {
  if (sym <= 143) putcode(0x30u + (unsigned int)sym, 8);
  else if (sym <= 255) putcode(0x190u + (unsigned int)(sym - 144), 9);
  else if (sym <= 279) putcode((unsigned int)(sym - 256), 7);
  else putcode(0xC0u + (unsigned int)(sym - 280), 8);
}

static const unsigned short len_base[29] = {
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
};
static const unsigned char len_extra[29] = {
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
  3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
};
static const unsigned short dist_base[30] = {
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
};
static const unsigned char dist_extra[30] = {
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
  7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
};

static void put_match(unsigned int len, unsigned int dist) {
  int i;
  for (i = 0; i < 29; i++) {
    unsigned int base = len_base[i];
    unsigned int span = (i == 28) ? 1u : (1u << len_extra[i]);
    if (len >= base && len < base + span) {
      put_litlen(257 + i);
      if (len_extra[i]) putbits(len - base, len_extra[i]);
      break;
    }
  }
  for (i = 0; i < 30; i++) {
    unsigned int base = dist_base[i];
    unsigned int span = 1u << dist_extra[i];
    if (dist >= base && dist < base + span) {
      putcode((unsigned int)i, 5);
      if (dist_extra[i]) putbits(dist - base, dist_extra[i]);
      break;
    }
  }
}

static unsigned int hash3(const unsigned char *p) {
  return (((unsigned int)p[0] << 10) ^ ((unsigned int)p[1] << 5) ^ (unsigned int)p[2]) & (HSIZE - 1u);
}

static void insert_pos(const unsigned char *src, unsigned int len, unsigned int i) {
  if (i + 2u >= len) return;
  unsigned int h = hash3(src + i);
  prev[i & (WIN - 1u)] = head[h];
  head[h] = (int)i;
}

__attribute__((export_name("deflate_chunk"))) int deflate_chunk(int len_in, int final) {
  int len = len_in;
  unsigned int i;
  int c;
  if (len < 0) len = 0;
  if ((unsigned int)len > MAX_IN) len = (int)MAX_IN;
  out_pos = 0;
  bitbuf = 0;
  bitcnt = 0;
  overflow = 0;
  for (c = 0; c < (int)HSIZE; c++) head[c] = -1;

  /* BFINAL | BTYPE(01 fixed) */
  putbits(final ? 3u : 2u, 3);
  i = 0;
  while (i < (unsigned int)len) {
    unsigned int best_len = 0, best_dist = 0;
    if (i + 3u <= (unsigned int)len) {
      unsigned int h = hash3(inbuf + i);
      int cand = head[h];
      int chain = 0;
      while (cand >= 0 && chain < MAX_CHAIN) {
        unsigned int dist = i - (unsigned int)cand;
        if (dist == 0 || dist >= WIN) break;
        if (inbuf[cand] == inbuf[i] && inbuf[cand + 1] == inbuf[i + 1] && inbuf[cand + 2] == inbuf[i + 2]) {
          unsigned int maxl = (unsigned int)len - i;
          unsigned int l = 3;
          if (maxl > 258u) maxl = 258u;
          while (l < maxl && inbuf[cand + l] == inbuf[i + l]) l++;
          if (l > best_len && (dist <= 4096u || l >= 4u)) {
            best_len = l;
            best_dist = dist;
            if (l == 258u || l == maxl) break;
          }
        }
        cand = prev[(unsigned int)cand & (WIN - 1u)];
        chain++;
      }
      insert_pos(inbuf, (unsigned int)len, i);
    }
    if (best_len >= 3u) {
      unsigned int k;
      put_match(best_len, best_dist);
      for (k = 1; k < best_len; k++) insert_pos(inbuf, (unsigned int)len, i + k);
      i += best_len;
    } else {
      put_litlen(inbuf[i]);
      i++;
    }
  }
  put_litlen(256); /* end of block */
  if (final) {
    flush_byte();
  } else {
    /* Empty stored block (BFINAL=0) aligns the stream and ends this chunk. */
    putbits(0u, 3);
    flush_byte();
    putbyte(0);
    putbyte(0);
    putbyte(0xFF);
    putbyte(0xFF);
  }
  if (overflow) return -1;
  return (int)out_pos;
}

static unsigned int crc_table[256];
static int crc_ready = 0;

static void crc_init(void) {
  unsigned int n, k, c;
  for (n = 0; n < 256; n++) {
    c = n;
    for (k = 0; k < 8; k++) c = (c & 1u) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
    crc_table[n] = c;
  }
  crc_ready = 1;
}

__attribute__((export_name("crc32_chunk"))) unsigned int crc32_chunk(int len_in, unsigned int crc) {
  unsigned int i;
  unsigned int len = (unsigned int)len_in;
  unsigned int c = crc ^ 0xFFFFFFFFu;
  if (len > MAX_IN) len = MAX_IN;
  if (!crc_ready) crc_init();
  for (i = 0; i < len; i++) c = crc_table[(c ^ inbuf[i]) & 0xFFu] ^ (c >> 8);
  return c ^ 0xFFFFFFFFu;
}
