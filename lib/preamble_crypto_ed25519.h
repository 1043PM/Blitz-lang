// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
// Portions derived from TweetNaCl and from the ref10 implementation in
// SUPERCOP, both released into the public domain by their authors and imposing
// no conditions. Credited in NOTICE because doing so is customary, not because
// it is required.
//
// preamble_crypto_ed25519.h — vendored Ed25519 signatures (RFC 8032).
//
// Bundled in a separate header so it stays organizationally isolated from the
// main preamble; the integer typedefs (i64/u8/u32/u64), <pthread.h> and the stop
// (__blitz_stopf) come from preamble.h, which includes this file AFTER defining
// them. Every internal symbol is `e_`/`E_` prefixed so generic names (add, pack,
// …) don't collide with user/Blitz-generated functions in the same translation
// unit.
//
// Where each part comes from:
//   SHA-512 and the scalar arithmetic mod L   TweetNaCl, as before.
//   Field arithmetic mod 2^255-19             five 51-bit limbs multiplied
//                                             into two-word 128-bit column
//                                             sums (the radix of ref10's
//                                             amd64-51 code).
//   Group arithmetic, scalar multiplication   ref10's formulas and algorithms:
//                                             a signed radix-16 comb over a
//                                             table of multiples of B for k*B
//                                             (constant time), and a sliding-
//                                             window double scalar multiply
//                                             for verify (variable time, on
//                                             public inputs only).
// The base-point tables are not source constants: they are computed from B on
// first use (pthread_once), so the preamble every program includes stays small.
//
// Correctness is gated by RFC-8032/openssl cross-validation — see
// test/test_pkg_ed25519.blz (keypair-from-seed, deterministic signature,
// verify, and negative cases all cross-checked against `openssl pkeyutl`).
#ifndef BLITZ_ED25519_H
#define BLITZ_ED25519_H
#include <string.h>
#include <stdlib.h>

/* Upper bound on a signable/verifiable message, in bytes.
 *
 * Messages are hashed in place, without a copy, so no allocation size can wrap;
 * the bound still keeps the SHA-512 bit length (n << 3) far from overflow and
 * keeps "too large" a defined outcome: signing stops, verifying rejects. 4 GiB
 * is orders of magnitude above any real manifest. */
#define E_MAX_MSG_LEN ((u64)1 << 32)

/* ---- SHA-512 ---- */
__BLZ_FN u64 e_dl64(const u8 *x){ u64 i,u=0; for(i=0;i<8;i++) u=(u<<8)|x[i]; return u; }
__BLZ_FN void e_ts64(u8 *x,u64 u){ int i; for(i=7;i>=0;--i){ x[i]=u; u>>=8; } }

__BLZ_STATE const u64 e_K[80] __BLZ_INIT({
 0x428a2f98d728ae22ULL,0x7137449123ef65cdULL,0xb5c0fbcfec4d3b2fULL,0xe9b5dba58189dbbcULL,
 0x3956c25bf348b538ULL,0x59f111f1b605d019ULL,0x923f82a4af194f9bULL,0xab1c5ed5da6d8118ULL,
 0xd807aa98a3030242ULL,0x12835b0145706fbeULL,0x243185be4ee4b28cULL,0x550c7dc3d5ffb4e2ULL,
 0x72be5d74f27b896fULL,0x80deb1fe3b1696b1ULL,0x9bdc06a725c71235ULL,0xc19bf174cf692694ULL,
 0xe49b69c19ef14ad2ULL,0xefbe4786384f25e3ULL,0x0fc19dc68b8cd5b5ULL,0x240ca1cc77ac9c65ULL,
 0x2de92c6f592b0275ULL,0x4a7484aa6ea6e483ULL,0x5cb0a9dcbd41fbd4ULL,0x76f988da831153b5ULL,
 0x983e5152ee66dfabULL,0xa831c66d2db43210ULL,0xb00327c898fb213fULL,0xbf597fc7beef0ee4ULL,
 0xc6e00bf33da88fc2ULL,0xd5a79147930aa725ULL,0x06ca6351e003826fULL,0x142929670a0e6e70ULL,
 0x27b70a8546d22ffcULL,0x2e1b21385c26c926ULL,0x4d2c6dfc5ac42aedULL,0x53380d139d95b3dfULL,
 0x650a73548baf63deULL,0x766a0abb3c77b2a8ULL,0x81c2c92e47edaee6ULL,0x92722c851482353bULL,
 0xa2bfe8a14cf10364ULL,0xa81a664bbc423001ULL,0xc24b8b70d0f89791ULL,0xc76c51a30654be30ULL,
 0xd192e819d6ef5218ULL,0xd69906245565a910ULL,0xf40e35855771202aULL,0x106aa07032bbd1b8ULL,
 0x19a4c116b8d2d0c8ULL,0x1e376c085141ab53ULL,0x2748774cdf8eeb99ULL,0x34b0bcb5e19b48a8ULL,
 0x391c0cb3c5c95a63ULL,0x4ed8aa4ae3418acbULL,0x5b9cca4f7763e373ULL,0x682e6ff3d6b2b8a3ULL,
 0x748f82ee5defb2fcULL,0x78a5636f43172f60ULL,0x84c87814a1f0ab72ULL,0x8cc702081a6439ecULL,
 0x90befffa23631e28ULL,0xa4506cebde82bde9ULL,0xbef9a3f7b2c67915ULL,0xc67178f2e372532bULL,
 0xca273eceea26619cULL,0xd186b8c721c0c207ULL,0xeada7dd6cde0eb1eULL,0xf57d4f7fee6ed178ULL,
 0x06f067aa72176fbaULL,0x0a637dc5a2c898a6ULL,0x113f9804bef90daeULL,0x1b710b35131c471bULL,
 0x28db77f523047d84ULL,0x32caab7b40c72493ULL,0x3c9ebe0a15c9bebcULL,0x431d67c49c100d4cULL,
 0x4cc5d4becb3e42b6ULL,0x597f299cfc657e2aULL,0x5fcb6fab3ad6faecULL,0x6c44198c4a475817ULL
});

#define E_R(x,c) (((x) >> (c)) | ((x) << (64 - (c))))
#define E_Ch(x,y,z) (((x) & (y)) ^ (~(x) & (z)))
#define E_Maj(x,y,z) (((x) & (y)) ^ ((x) & (z)) ^ ((y) & (z)))
#define E_Sigma0(x) (E_R(x,28) ^ E_R(x,34) ^ E_R(x,39))
#define E_Sigma1(x) (E_R(x,14) ^ E_R(x,18) ^ E_R(x,41))
#define E_sigma0(x) (E_R(x,1) ^ E_R(x,8) ^ ((x) >> 7))
#define E_sigma1(x) (E_R(x,19) ^ E_R(x,61) ^ ((x) >> 6))

__BLZ_FN int e_hashblocks(u8 *x, const u8 *m, u64 n){
    u64 z[8], b[8], a[8], w[16], t;
    int i, j;
    for (i = 0; i < 8; i++) z[i] = a[i] = e_dl64(x + 8 * i);
    while (n >= 128) {
        for (i = 0; i < 16; i++) w[i] = e_dl64(m + 8 * i);
        for (i = 0; i < 80; i++) {
            for (j = 0; j < 8; j++) b[j] = a[j];
            t = a[7] + E_Sigma1(a[4]) + E_Ch(a[4],a[5],a[6]) + e_K[i] + w[i%16];
            b[7] = t + E_Sigma0(a[0]) + E_Maj(a[0],a[1],a[2]);
            b[3] += t;
            for (j = 0; j < 8; j++) a[(j+1)%8] = b[j];
            if (i % 16 == 15)
                for (j = 0; j < 16; j++)
                    w[j] += w[(j+9)%16] + E_sigma0(w[(j+1)%16]) + E_sigma1(w[(j+14)%16]);
        }
        for (i = 0; i < 8; i++) { a[i] += z[i]; z[i] = a[i]; }
        m += 128; n -= 128;
    }
    for (i = 0; i < 8; i++) e_ts64(x + 8 * i, z[i]);
    return (int)n;   // below 128
}

__BLZ_STATE const u8 e_iv[64] __BLZ_INIT({
 0x6a,0x09,0xe6,0x67,0xf3,0xbc,0xc9,0x08, 0xbb,0x67,0xae,0x85,0x84,0xca,0xa7,0x3b,
 0x3c,0x6e,0xf3,0x72,0xfe,0x94,0xf8,0x2b, 0xa5,0x4f,0xf5,0x3a,0x5f,0x1d,0x36,0xf1,
 0x51,0x0e,0x52,0x7f,0xad,0xe6,0x82,0xd1, 0x9b,0x05,0x68,0x8c,0x2b,0x3e,0x6c,0x1f,
 0x1f,0x83,0xd9,0xab,0xfb,0x41,0xbd,0x6b, 0x5b,0xe0,0xcd,0x19,0x13,0x7e,0x21,0x79
});

/* Incremental SHA-512, so a message is hashed where it lies instead of being
 * copied behind a prefix. */
typedef struct { u8 h[64]; u8 buf[128]; u64 nbuf; u64 total; } e_sha512;
__BLZ_FN void e_sha512_init(e_sha512 *c){
    memcpy(c->h, e_iv, 64); c->nbuf = 0; c->total = 0;
}
__BLZ_FN void e_sha512_update(e_sha512 *c, const u8 *m, u64 n){
    c->total += n;
    if (c->nbuf > 0) {
        u64 take = 128 - c->nbuf;
        if (take > n) take = n;
        memcpy(c->buf + c->nbuf, m, take);
        c->nbuf += take; m += take; n -= take;
        if (c->nbuf < 128) return;
        e_hashblocks(c->h, c->buf, 128);
        c->nbuf = 0;
    }
    if (n >= 128) {
        u64 full = n & ~(u64)127;
        e_hashblocks(c->h, m, full);
        m += full; n -= full;
    }
    if (n > 0) { memcpy(c->buf, m, n); c->nbuf = n; }
}
__BLZ_FN void e_sha512_final(e_sha512 *c, u8 *out){
    u8 x[256];
    u64 n = c->nbuf;
    memset(x, 0, sizeof x);
    memcpy(x, c->buf, n);
    x[n] = 128;
    n = 256 - 128 * (n < 112);
    x[n - 9] = c->total >> 61;
    e_ts64(x + n - 8, c->total << 3);
    e_hashblocks(c->h, x, n);
    memcpy(out, c->h, 64);
}
__BLZ_FN void e_hash(u8 *out, const u8 *m, u64 n){
    e_sha512 c;
    e_sha512_init(&c); e_sha512_update(&c, m, n); e_sha512_final(&c, out);
}

/* ---- field arithmetic mod p = 2^255-19 ----
 * An element is five limbs, value = sum f[i] * 2^(51 i). Every operation's
 * output is weakly reduced (each limb < 2^52), and every input is assumed so:
 * that bound keeps each 128-bit column sum of e_fe_mul below 2^110 and each
 * carry out of it below 2^59, so nothing below wraps. */
typedef u64 e_fe[5];
typedef struct { u64 lo, hi; } e_u128;
#define E_M51 ((((u64)1) << 51) - 1)

__BLZ_FN e_u128 e_mul64(u64 a, u64 b){
    u64 a0 = (u32)a, a1 = a >> 32, b0 = (u32)b, b1 = b >> 32;
    u64 p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
    u64 mid = (p00 >> 32) + (u32)p01 + (u32)p10;
    e_u128 r = { (p00 & 0xffffffffULL) | (mid << 32), p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) };
    return r;
}
__BLZ_FN e_u128 e_add128(e_u128 a, e_u128 b){
    u64 lo = a.lo + b.lo;
    e_u128 r = { lo, a.hi + b.hi + (lo < a.lo) };
    return r;
}
__BLZ_FN e_u128 e_add64(e_u128 a, u64 b){
    u64 lo = a.lo + b;
    e_u128 r = { lo, a.hi + (lo < a.lo) };
    return r;
}
__BLZ_FN u64 e_shr51(e_u128 x){ return (x.lo >> 51) | (x.hi << 13); }
__BLZ_FN e_u128 e_dot3(u64 a0, u64 b0, u64 a1, u64 b1, u64 a2, u64 b2){
    return e_add128(e_add128(e_mul64(a0, b0), e_mul64(a1, b1)), e_mul64(a2, b2));
}
__BLZ_FN e_u128 e_dot5(u64 a0, u64 b0, u64 a1, u64 b1, u64 a2, u64 b2, u64 a3, u64 b3, u64 a4, u64 b4){
    return e_add128(e_dot3(a0, b0, a1, b1, a2, b2), e_add128(e_mul64(a3, b3), e_mul64(a4, b4)));
}

__BLZ_STATE const e_fe e_fe_d      __BLZ_INIT({0x34dca135978a3ULL, 0x1a8283b156ebdULL, 0x5e7a26001c029ULL, 0x739c663a03cbbULL, 0x52036cee2b6ffULL});
__BLZ_STATE const e_fe e_fe_d2     __BLZ_INIT({0x69b9426b2f159ULL, 0x35050762add7aULL, 0x3cf44c0038052ULL, 0x6738cc7407977ULL, 0x2406d9dc56dffULL});
__BLZ_STATE const e_fe e_fe_sqrtm1 __BLZ_INIT({0x61b274a0ea0b0ULL, 0x0d5a5fc8f189dULL, 0x7ef5e9cbd0c60ULL, 0x78595a6804c9eULL, 0x2b8324804fc1dULL});
__BLZ_STATE const e_fe e_fe_Bx     __BLZ_INIT({0x62d608f25d51aULL, 0x412a4b4f6592aULL, 0x75b7171a4b31dULL, 0x1ff60527118feULL, 0x216936d3cd6e5ULL});
__BLZ_STATE const e_fe e_fe_By     __BLZ_INIT({0x6666666666658ULL, 0x4ccccccccccccULL, 0x1999999999999ULL, 0x3333333333333ULL, 0x6666666666666ULL});

__BLZ_FN void e_fe_copy(e_fe h, const e_fe f){ memcpy(h, f, sizeof(e_fe)); }
__BLZ_FN void e_fe_0(e_fe h){ h[0] = h[1] = h[2] = h[3] = h[4] = 0; }
__BLZ_FN void e_fe_1(e_fe h){ e_fe_0(h); h[0] = 1; }
__BLZ_FN void e_fe_carry(e_fe h){
    u64 c;
    c = h[0] >> 51; h[0] &= E_M51; h[1] += c;
    c = h[1] >> 51; h[1] &= E_M51; h[2] += c;
    c = h[2] >> 51; h[2] &= E_M51; h[3] += c;
    c = h[3] >> 51; h[3] &= E_M51; h[4] += c;
    c = h[4] >> 51; h[4] &= E_M51; h[0] += 19 * c;
}
__BLZ_FN void e_fe_add(e_fe h, const e_fe f, const e_fe g){
    int i;
    for (i = 0; i < 5; i++) h[i] = f[i] + g[i];
    e_fe_carry(h);
}
/* f - g computed as f + 4p - g, so no limb goes negative for any g < 2^53. */
__BLZ_FN void e_fe_sub(e_fe h, const e_fe f, const e_fe g){
    h[0] = f[0] + 0x1FFFFFFFFFFFB4ULL - g[0];
    h[1] = f[1] + 0x1FFFFFFFFFFFFCULL - g[1];
    h[2] = f[2] + 0x1FFFFFFFFFFFFCULL - g[2];
    h[3] = f[3] + 0x1FFFFFFFFFFFFCULL - g[3];
    h[4] = f[4] + 0x1FFFFFFFFFFFFCULL - g[4];
    e_fe_carry(h);
}
__BLZ_FN void e_fe_neg(e_fe h, const e_fe f){ e_fe z; e_fe_0(z); e_fe_sub(h, z, f); }
/* Fold five 128-bit column sums into a weakly reduced element. */
__BLZ_FN void e_fe_fold(e_fe h, e_u128 t0, e_u128 t1, e_u128 t2, e_u128 t3, e_u128 t4){
    u64 c, h0, h1;
    c = e_shr51(t0); h0   = t0.lo & E_M51; t1 = e_add64(t1, c);
    c = e_shr51(t1); h1   = t1.lo & E_M51; t2 = e_add64(t2, c);
    c = e_shr51(t2); h[2] = t2.lo & E_M51; t3 = e_add64(t3, c);
    c = e_shr51(t3); h[3] = t3.lo & E_M51; t4 = e_add64(t4, c);
    c = e_shr51(t4); h[4] = t4.lo & E_M51;
    h0 += 19 * c;
    c = h0 >> 51; h[0] = h0 & E_M51; h[1] = h1 + c;
}
__BLZ_FN void e_fe_mul(e_fe h, const e_fe f, const e_fe g){
    u64 f0 = f[0], f1 = f[1], f2 = f[2], f3 = f[3], f4 = f[4];
    u64 g0 = g[0], g1 = g[1], g2 = g[2], g3 = g[3], g4 = g[4];
    u64 g1_19 = 19 * g1, g2_19 = 19 * g2, g3_19 = 19 * g3, g4_19 = 19 * g4;
    e_u128 t0 = e_dot5(f0, g0, f1, g4_19, f2, g3_19, f3, g2_19, f4, g1_19);
    e_u128 t1 = e_dot5(f0, g1, f1, g0,    f2, g4_19, f3, g3_19, f4, g2_19);
    e_u128 t2 = e_dot5(f0, g2, f1, g1,    f2, g0,    f3, g4_19, f4, g3_19);
    e_u128 t3 = e_dot5(f0, g3, f1, g2,    f2, g1,    f3, g0,    f4, g4_19);
    e_u128 t4 = e_dot5(f0, g4, f1, g3,    f2, g2,    f3, g1,    f4, g0);
    e_fe_fold(h, t0, t1, t2, t3, t4);
}
__BLZ_FN void e_fe_sq(e_fe h, const e_fe f){
    u64 f0 = f[0], f1 = f[1], f2 = f[2], f3 = f[3], f4 = f[4];
    u64 f0_2 = 2 * f0, f1_2 = 2 * f1, f1_38 = 38 * f1, f2_38 = 38 * f2;
    u64 f3_38 = 38 * f3, f3_19 = 19 * f3, f4_19 = 19 * f4;
    e_u128 t0 = e_dot3(f0,   f0, f1_38, f4, f2_38, f3);
    e_u128 t1 = e_dot3(f0_2, f1, f2_38, f4, f3_19, f3);
    e_u128 t2 = e_dot3(f0_2, f2, f1,    f1, f3_38, f4);
    e_u128 t3 = e_dot3(f0_2, f3, f1_2,  f2, f4_19, f4);
    e_u128 t4 = e_dot3(f0_2, f4, f1_2,  f3, f2,    f2);
    e_fe_fold(h, t0, t1, t2, t3, t4);
}
__BLZ_FN void e_fe_sqn(e_fe h, const e_fe f, int n){
    e_fe_sq(h, f);
    while (--n > 0) e_fe_sq(h, h);
}
__BLZ_FN u64 e_load64(const u8 *s){
    u64 r = 0; int i;
    for (i = 7; i >= 0; i--) r = (r << 8) | s[i];
    return r;
}
__BLZ_FN void e_store64(u8 *s, u64 v){ int i; for (i = 0; i < 8; i++) { s[i] = (u8)v; v >>= 8; } }
/* 32 little-endian bytes, bit 255 ignored; the value may be >= p (not rejected,
 * as in TweetNaCl and ref10). */
__BLZ_FN void e_fe_frombytes(e_fe h, const u8 *s){
    h[0] =  e_load64(s)             & E_M51;
    h[1] = (e_load64(s + 6)  >> 3)  & E_M51;
    h[2] = (e_load64(s + 12) >> 6)  & E_M51;
    h[3] = (e_load64(s + 19) >> 1)  & E_M51;
    h[4] = (e_load64(s + 24) >> 12) & E_M51;
}
/* The canonical encoding: the representative in [0, p). After two weak
 * reductions h < 2p, so q = floor((h + 19) / 2^255) is 1 exactly when h >= p,
 * and h + 19q with bit 255 dropped is h - qp. */
__BLZ_FN void e_fe_tobytes(u8 *s, const e_fe f){
    e_fe h; u64 q;
    e_fe_copy(h, f); e_fe_carry(h); e_fe_carry(h);
    q = (h[0] + 19) >> 51;
    q = (h[1] + q) >> 51;
    q = (h[2] + q) >> 51;
    q = (h[3] + q) >> 51;
    q = (h[4] + q) >> 51;
    h[0] += 19 * q;
    h[1] += h[0] >> 51; h[0] &= E_M51;
    h[2] += h[1] >> 51; h[1] &= E_M51;
    h[3] += h[2] >> 51; h[2] &= E_M51;
    h[4] += h[3] >> 51; h[3] &= E_M51;
    h[4] &= E_M51;
    e_store64(s,      h[0]        | (h[1] << 51));
    e_store64(s + 8,  (h[1] >> 13) | (h[2] << 38));
    e_store64(s + 16, (h[2] >> 26) | (h[3] << 25));
    e_store64(s + 24, (h[3] >> 39) | (h[4] << 12));
}
__BLZ_FN int e_fe_isneg(const e_fe f){ u8 s[32]; e_fe_tobytes(s, f); return s[0] & 1; }
__BLZ_FN int e_fe_isnonzero(const e_fe f){
    u8 s[32], r = 0; int i;
    e_fe_tobytes(s, f);
    for (i = 0; i < 32; i++) r |= s[i];
    return r != 0;
}
/* f = g if b == 1, unchanged if b == 0, without a branch on b. */
__BLZ_FN void e_fe_cmov(e_fe f, const e_fe g, u64 b){
    u64 mask = (u64)0 - b; int i;
    for (i = 0; i < 5; i++) f[i] ^= mask & (f[i] ^ g[i]);
}
/* z^(2^250 - 1), the shared head of the two exponentiations below; also
 * returns z^11 for e_fe_invert. */
__BLZ_FN void e_fe_pow250(e_fe out, e_fe z11, const e_fe z){
    e_fe t0, t1, t2, z9;
    e_fe_sq(t0, z);                                  /* z^2 */
    e_fe_sqn(t1, t0, 2);                             /* z^8 */
    e_fe_mul(z9, t1, z);                             /* z^9 */
    e_fe_mul(z11, z9, t0);                           /* z^11 */
    e_fe_sq(t0, z11);                                /* z^22 */
    e_fe_mul(t0, t0, z9);                            /* z^(2^5 - 1) */
    e_fe_sqn(t1, t0, 5);   e_fe_mul(t0, t1, t0);     /* z^(2^10 - 1) */
    e_fe_sqn(t1, t0, 10);  e_fe_mul(t1, t1, t0);     /* z^(2^20 - 1) */
    e_fe_sqn(t2, t1, 20);  e_fe_mul(t1, t2, t1);     /* z^(2^40 - 1) */
    e_fe_sqn(t1, t1, 10);  e_fe_mul(t0, t1, t0);     /* z^(2^50 - 1) */
    e_fe_sqn(t1, t0, 50);  e_fe_mul(t1, t1, t0);     /* z^(2^100 - 1) */
    e_fe_sqn(t2, t1, 100); e_fe_mul(t1, t2, t1);     /* z^(2^200 - 1) */
    e_fe_sqn(t1, t1, 50);  e_fe_mul(out, t1, t0);    /* z^(2^250 - 1) */
}
/* z^(p-2) = z^(2^255 - 21) = z^-1 */
__BLZ_FN void e_fe_invert(e_fe out, const e_fe z){
    e_fe t, z11;
    e_fe_pow250(t, z11, z);
    e_fe_sqn(t, t, 5);
    e_fe_mul(out, t, z11);
}
/* z^((p-5)/8) = z^(2^252 - 3), the square-root exponent */
__BLZ_FN void e_fe_pow22523(e_fe out, const e_fe z){
    e_fe t, z11;
    e_fe_pow250(t, z11, z);
    e_fe_sqn(t, t, 2);
    e_fe_mul(out, t, z);
}

/* ---- group arithmetic on -x^2 + y^2 = 1 + d x^2 y^2 (ref10's representations) ----
 *   e_p2      projective (X:Y:Z)                 x = X/Z, y = Y/Z
 *   e_p3      extended   (X:Y:Z:T)               additionally XY = ZT
 *   e_p1p1    completed  ((X:Z), (Y:T))          x = X/Z, y = Y/T
 *   e_cached  (Y+X, Y-X, Z, 2dT) of an e_p3, the operand form of an addition */
typedef struct { e_fe X, Y, Z; } e_p2;
typedef struct { e_fe X, Y, Z, T; } e_p3;
typedef struct { e_fe X, Y, Z, T; } e_p1p1;
typedef struct { e_fe YplusX, YminusX, Z, T2d; } e_cached;

__BLZ_FN void e_p2_0(e_p2 *h){ e_fe_0(h->X); e_fe_1(h->Y); e_fe_1(h->Z); }
__BLZ_FN void e_p3_0(e_p3 *h){ e_fe_0(h->X); e_fe_1(h->Y); e_fe_1(h->Z); e_fe_0(h->T); }
__BLZ_FN void e_cached_0(e_cached *h){ e_fe_1(h->YplusX); e_fe_1(h->YminusX); e_fe_1(h->Z); e_fe_0(h->T2d); }
__BLZ_FN void e_p1p1_to_p2(e_p2 *r, const e_p1p1 *p){
    e_fe_mul(r->X, p->X, p->T); e_fe_mul(r->Y, p->Y, p->Z); e_fe_mul(r->Z, p->Z, p->T);
}
__BLZ_FN void e_p1p1_to_p3(e_p3 *r, const e_p1p1 *p){
    e_fe_mul(r->X, p->X, p->T); e_fe_mul(r->Y, p->Y, p->Z);
    e_fe_mul(r->Z, p->Z, p->T); e_fe_mul(r->T, p->X, p->Y);
}
__BLZ_FN void e_p3_to_cached(e_cached *r, const e_p3 *p){
    e_fe_add(r->YplusX, p->Y, p->X); e_fe_sub(r->YminusX, p->Y, p->X);
    e_fe_copy(r->Z, p->Z); e_fe_mul(r->T2d, p->T, e_fe_d2);
}
/* r = 2p, from the projective coordinates alone (dbl-2008-hwcd). */
__BLZ_FN void e_xyz_dbl(e_p1p1 *r, const e_fe X, const e_fe Y, const e_fe Z){
    e_fe t0;
    e_fe_sq(r->X, X);
    e_fe_sq(r->Z, Y);
    e_fe_sq(r->T, Z); e_fe_add(r->T, r->T, r->T);
    e_fe_add(r->Y, X, Y);
    e_fe_sq(t0, r->Y);
    e_fe_add(r->Y, r->Z, r->X);
    e_fe_sub(r->Z, r->Z, r->X);
    e_fe_sub(r->X, t0, r->Y);
    e_fe_sub(r->T, r->T, r->Z);
}
__BLZ_FN void e_p2_dbl(e_p1p1 *r, const e_p2 *p){ e_xyz_dbl(r, p->X, p->Y, p->Z); }
__BLZ_FN void e_p3_dbl(e_p1p1 *r, const e_p3 *p){ e_xyz_dbl(r, p->X, p->Y, p->Z); }
/* r = p + q (add-2008-hwcd-3); e_ge_sub is the same with q negated, which
 * swaps Y+X with Y-X and flips the sign of 2dT. */
__BLZ_FN void e_ge_add(e_p1p1 *r, const e_p3 *p, const e_cached *q){
    e_fe t0;
    e_fe_add(r->X, p->Y, p->X);
    e_fe_sub(r->Y, p->Y, p->X);
    e_fe_mul(r->Z, r->X, q->YplusX);
    e_fe_mul(r->Y, r->Y, q->YminusX);
    e_fe_mul(r->T, q->T2d, p->T);
    e_fe_mul(r->X, p->Z, q->Z);
    e_fe_add(t0, r->X, r->X);
    e_fe_sub(r->X, r->Z, r->Y);
    e_fe_add(r->Y, r->Z, r->Y);
    e_fe_add(r->Z, t0, r->T);
    e_fe_sub(r->T, t0, r->T);
}
__BLZ_FN void e_ge_sub(e_p1p1 *r, const e_p3 *p, const e_cached *q){
    e_fe t0;
    e_fe_add(r->X, p->Y, p->X);
    e_fe_sub(r->Y, p->Y, p->X);
    e_fe_mul(r->Z, r->X, q->YminusX);
    e_fe_mul(r->Y, r->Y, q->YplusX);
    e_fe_mul(r->T, q->T2d, p->T);
    e_fe_mul(r->X, p->Z, q->Z);
    e_fe_add(t0, r->X, r->X);
    e_fe_sub(r->X, r->Z, r->Y);
    e_fe_add(r->Y, r->Z, r->Y);
    e_fe_sub(r->Z, t0, r->T);
    e_fe_add(r->T, t0, r->T);
}
/* The 32-byte encoding of (X:Y:Z): y, with the sign of x in bit 255. */
__BLZ_FN void e_xyz_tobytes(u8 *s, const e_fe X, const e_fe Y, const e_fe Z){
    e_fe recip, x, y;
    e_fe_invert(recip, Z);
    e_fe_mul(x, X, recip);
    e_fe_mul(y, Y, recip);
    e_fe_tobytes(s, y);
    s[31] ^= (u8)(e_fe_isneg(x) << 7);
}
/* Decode s to the NEGATION of the point it encodes (what verify needs);
 * -1 when s encodes no point. Variable time: s is a public key. */
__BLZ_FN int e_frombytes_negate_vartime(e_p3 *h, const u8 *s){
    e_fe u, v, v3, vxx, check;
    e_fe_frombytes(h->Y, s);
    e_fe_1(h->Z);
    e_fe_sq(u, h->Y);
    e_fe_mul(v, u, e_fe_d);
    e_fe_sub(u, u, h->Z);                 /* u = y^2 - 1 */
    e_fe_add(v, v, h->Z);                 /* v = d y^2 + 1 */
    e_fe_sq(v3, v); e_fe_mul(v3, v3, v);  /* v^3 */
    e_fe_sq(h->X, v3); e_fe_mul(h->X, h->X, v); e_fe_mul(h->X, h->X, u); /* u v^7 */
    e_fe_pow22523(h->X, h->X);            /* (u v^7)^((p-5)/8) */
    e_fe_mul(h->X, h->X, v3); e_fe_mul(h->X, h->X, u); /* u v^3 (u v^7)^((p-5)/8) */
    e_fe_sq(vxx, h->X); e_fe_mul(vxx, vxx, v);
    e_fe_sub(check, vxx, u);              /* v x^2 - u */
    if (e_fe_isnonzero(check)) {
        e_fe_add(check, vxx, u);          /* v x^2 + u */
        if (e_fe_isnonzero(check)) return -1;
        e_fe_mul(h->X, h->X, e_fe_sqrtm1);
    }
    if (e_fe_isneg(h->X) == (s[31] >> 7)) e_fe_neg(h->X, h->X);
    e_fe_mul(h->T, h->X, h->Y);
    return 0;
}

/* ---- base-point tables, computed once from B ----
 *   comb[i][j] = (j+1) * 16^(2i) * B   for k*B, a signed radix-16 comb
 *   odd[j]     = (2j+1) * B            for the B half of verify */
/* Function-local storage, so a program that never signs or verifies carries
 * neither the tables nor their 42 KB of BSS: an unused static inline function
 * is not emitted, and its statics with it. */
typedef struct { e_cached comb[32][8]; e_cached odd[8]; } e_base_tables;
__BLZ_KEEPS(e_base_tables *e_base_storage(void), { static e_base_tables t; return &t; })
__BLZ_FN void e_base_build(void){
    e_base_tables *T = e_base_storage();
    e_p3 P, Q, B2; e_p1p1 t; int i, j;
    e_fe_copy(P.X, e_fe_Bx); e_fe_copy(P.Y, e_fe_By); e_fe_1(P.Z); e_fe_mul(P.T, e_fe_Bx, e_fe_By);
    e_p3_to_cached(&T->odd[0], &P);
    e_p3_dbl(&t, &P); e_p1p1_to_p3(&B2, &t);
    {
        e_cached b2; e_p3_to_cached(&b2, &B2);
        Q = P;
        for (j = 1; j < 8; j++) { e_ge_add(&t, &Q, &b2); e_p1p1_to_p3(&Q, &t); e_p3_to_cached(&T->odd[j], &Q); }
    }
    for (i = 0; i < 32; i++) {           /* P = 256^i B on entry */
        e_p3_to_cached(&T->comb[i][0], &P);
        Q = P;
        for (j = 1; j < 8; j++) { e_ge_add(&t, &Q, &T->comb[i][0]); e_p1p1_to_p3(&Q, &t); e_p3_to_cached(&T->comb[i][j], &Q); }
        for (j = 0; j < 8; j++) { e_p3_dbl(&t, &P); e_p1p1_to_p3(&P, &t); }
    }
}
__BLZ_KEEPS(e_base_tables *e_base(void), {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, e_base_build);
    return e_base_storage();
})

__BLZ_FN u64 e_ct_eq(u8 b, u8 c){ u32 y = (u32)(b ^ c); y -= 1; return y >> 31; }
/* t = b * 16^(2 pos) * B for b in [-8, 8], reading every entry so the access
 * pattern does not depend on b. */
__BLZ_FN void e_base_select(e_cached *t, const e_base_tables *T, int pos, signed char b){
    e_cached minust;
    u8 bneg = (u8)b >> 7;
    u8 babs = (u8)(b - ((-(int)bneg) & b) * 2);
    int j;
    e_cached_0(t);
    for (j = 0; j < 8; j++) {
        u64 m = e_ct_eq(babs, (u8)(j + 1));
        e_fe_cmov(t->YplusX, T->comb[pos][j].YplusX, m);
        e_fe_cmov(t->YminusX, T->comb[pos][j].YminusX, m);
        e_fe_cmov(t->Z, T->comb[pos][j].Z, m);
        e_fe_cmov(t->T2d, T->comb[pos][j].T2d, m);
    }
    e_fe_copy(minust.YplusX, t->YminusX);
    e_fe_copy(minust.YminusX, t->YplusX);
    e_fe_copy(minust.Z, t->Z);
    e_fe_neg(minust.T2d, t->T2d);
    e_fe_cmov(t->YplusX, minust.YplusX, bneg);
    e_fe_cmov(t->YminusX, minust.YminusX, bneg);
    e_fe_cmov(t->T2d, minust.T2d, bneg);
}
/* h = a * B, constant time in a; requires a[31] <= 127 (true of a clamped
 * secret scalar and of any scalar reduced mod L). */
__BLZ_FN void e_scalarmult_base(e_p3 *h, const u8 *a){
    signed char e[64], carry = 0;
    e_cached t; e_p1p1 r; e_p2 s; int i;
    const e_base_tables *T = e_base();
    for (i = 0; i < 32; i++) { e[2*i] = a[i] & 15; e[2*i+1] = (a[i] >> 4) & 15; }
    for (i = 0; i < 63; i++) {           /* digits into [-8, 8) */
        e[i] += carry;
        carry = (signed char)((e[i] + 8) >> 4);
        e[i] -= (signed char)(carry * 16);
    }
    e[63] += carry;
    e_p3_0(h);
    for (i = 1; i < 64; i += 2) { e_base_select(&t, T, i / 2, e[i]); e_ge_add(&r, h, &t); e_p1p1_to_p3(h, &r); }
    e_p3_dbl(&r, h);  e_p1p1_to_p2(&s, &r);
    e_p2_dbl(&r, &s); e_p1p1_to_p2(&s, &r);
    e_p2_dbl(&r, &s); e_p1p1_to_p2(&s, &r);
    e_p2_dbl(&r, &s); e_p1p1_to_p3(h, &r);
    for (i = 0; i < 64; i += 2) { e_base_select(&t, T, i / 2, e[i]); e_ge_add(&r, h, &t); e_p1p1_to_p3(h, &r); }
}
/* Signed sliding-window digits of a 256-bit scalar: each nonzero digit odd and
 * in [-15, 15], value = sum r[i] 2^i. */
__BLZ_FN void e_slide(signed char *r, const u8 *a){
    int i, b, k;
    for (i = 0; i < 256; i++) r[i] = 1 & (a[i >> 3] >> (i & 7));
    for (i = 0; i < 256; i++) {
        if (!r[i]) continue;
        for (b = 1; b <= 6 && i + b < 256; b++) {
            if (!r[i + b]) continue;
            if (r[i] + (r[i + b] << b) <= 15) {
                r[i] += r[i + b] << b; r[i + b] = 0;
            } else if (r[i] - (r[i + b] << b) >= -15) {
                r[i] -= r[i + b] << b;
                for (k = i + b; k < 256; k++) {
                    if (!r[k]) { r[k] = 1; break; }
                    r[k] = 0;
                }
            } else break;
        }
    }
}
/* r = a*A + b*B. Variable time: every input is public in verify. */
__BLZ_FN void e_double_scalarmult_vartime(e_p2 *r, const u8 *a, const e_p3 *A, const u8 *b){
    signed char aslide[256], bslide[256];
    e_cached Ai[8]; e_p1p1 t; e_p3 u, A2; int i;
    const e_base_tables *T = e_base();
    e_slide(aslide, a); e_slide(bslide, b);
    e_p3_to_cached(&Ai[0], A);
    e_p3_dbl(&t, A); e_p1p1_to_p3(&A2, &t);
    for (i = 1; i < 8; i++) { e_ge_add(&t, &A2, &Ai[i - 1]); e_p1p1_to_p3(&u, &t); e_p3_to_cached(&Ai[i], &u); }
    e_p2_0(r);
    for (i = 255; i >= 0; i--) if (aslide[i] || bslide[i]) break;
    for (; i >= 0; i--) {
        e_p2_dbl(&t, r);
        if (aslide[i] > 0)      { e_p1p1_to_p3(&u, &t); e_ge_add(&t, &u, &Ai[aslide[i] / 2]); }
        else if (aslide[i] < 0) { e_p1p1_to_p3(&u, &t); e_ge_sub(&t, &u, &Ai[(-aslide[i]) / 2]); }
        if (bslide[i] > 0)      { e_p1p1_to_p3(&u, &t); e_ge_add(&t, &u, &T->odd[bslide[i] / 2]); }
        else if (bslide[i] < 0) { e_p1p1_to_p3(&u, &t); e_ge_sub(&t, &u, &T->odd[(-bslide[i]) / 2]); }
        e_p1p1_to_p2(r, &t);
    }
}

__BLZ_STATE const u64 e_L[32] __BLZ_INIT({0xed,0xd3,0xf5,0x5c,0x1a,0x63,0x12,0x58,0xd6,0x9c,0xf7,0xa2,0xde,0xf9,0xde,0x14,
                          0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0x10});
__BLZ_FN void e_modL(u8 *r, i64 x[64]){
    i64 carry, i, j;
    for (i = 63; i >= 32; --i) {
        carry = 0;
        for (j = i - 32; j < i - 12; ++j) {
            x[j] += carry - 16 * x[i] * e_L[j - (i - 32)];
            carry = (x[j] + 128) >> 8;
            x[j] -= carry << 8;
        }
        x[j] += carry; x[i] = 0;
    }
    carry = 0;
    for (j = 0; j < 32; j++) { x[j] += carry - (x[31] >> 4) * e_L[j]; carry = x[j] >> 8; x[j] &= 255; }
    for (j = 0; j < 32; j++) x[j] -= carry * e_L[j];
    for (i = 0; i < 32; i++) { x[i+1] += x[i] >> 8; r[i] = x[i] & 255; }
}
__BLZ_FN void e_reduce(u8 *r){
    i64 x[64], i;
    for (i = 0; i < 64; i++) x[i] = (u64) r[i];
    for (i = 0; i < 64; i++) r[i] = 0;
    e_modL(r, x);
}

/* 1 when the 32-byte little-endian scalar s is below L (RFC 8032 §5.1.7: a
 * signature whose S is not is rejected, so no second encoding of S verifies). */
__BLZ_FN int e_sc_canonical(const u8 *s){
    int i;
    for (i = 31; i >= 0; i--) {
        if (s[i] < e_L[i]) return 1;
        if (s[i] > e_L[i]) return 0;
    }
    return 0;
}

/* keypair from a 32-byte seed → pk (32), sk (64: seed||pk) */
__BLZ_FN void ed25519_keypair(u8 *pk, u8 *sk, const u8 *seed){
    u8 d[64]; e_p3 A; int i;
    for (i = 0; i < 32; i++) sk[i] = seed[i];
    e_hash(d, sk, 32);
    d[0] &= 248; d[31] &= 127; d[31] |= 64;
    e_scalarmult_base(&A, d);
    e_xyz_tobytes(pk, A.X, A.Y, A.Z);
    for (i = 0; i < 32; i++) sk[32+i] = pk[i];
}

/* detached signature sig(64) over m(n) with sk(64) */
__BLZ_FN void ed25519_sign(u8 *sig, const u8 *m, u64 n, const u8 *sk){
    u8 d[64], h[64], r[64]; i64 i, j, x[64]; e_p3 R; e_sha512 c;
    if (n > E_MAX_MSG_LEN) {
        __blitz_stopf("ed25519_sign: message too large (%llu bytes)", (unsigned long long)n);
    }
    e_hash(d, sk, 32);
    d[0] &= 248; d[31] &= 127; d[31] |= 64;
    /* r = H(prefix || m) */
    e_sha512_init(&c); e_sha512_update(&c, d + 32, 32); e_sha512_update(&c, m, n); e_sha512_final(&c, r);
    e_reduce(r);
    e_scalarmult_base(&R, r);
    e_xyz_tobytes(sig, R.X, R.Y, R.Z);
    /* h = H(R || A || m) */
    e_sha512_init(&c); e_sha512_update(&c, sig, 32); e_sha512_update(&c, sk + 32, 32); e_sha512_update(&c, m, n); e_sha512_final(&c, h);
    e_reduce(h);
    /* S = r + h * a mod L */
    for (i = 0; i < 64; i++) x[i] = 0;
    for (i = 0; i < 32; i++) x[i] = (u64) r[i];
    for (i = 0; i < 32; i++) for (j = 0; j < 32; j++) x[i+j] += h[i] * (u64) d[j];
    e_modL(sig + 32, x);
}

/* verify detached sig(64) over m(n) with pk(32); returns 0 on success */
__BLZ_FN int ed25519_verify(const u8 *sig, const u8 *m, u64 n, const u8 *pk){
    u8 t[32], h[64]; e_p3 negA; e_p2 R; e_sha512 c;
    /* Reject rather than exit: this is the ATTACKER-facing entry point (n comes
       from a supplied signed payload), and "too large" is a verification
       failure, not a host fault. -1 is the existing failure code. */
    if (n > E_MAX_MSG_LEN) return -1;
    if (!e_sc_canonical(sig + 32)) return -1;
    if (e_frombytes_negate_vartime(&negA, pk)) return -1;
    e_sha512_init(&c); e_sha512_update(&c, sig, 32); e_sha512_update(&c, pk, 32); e_sha512_update(&c, m, n); e_sha512_final(&c, h);
    e_reduce(h);
    /* R' = S B - h A; the signature holds iff R' encodes to R */
    e_double_scalarmult_vartime(&R, h, &negA, sig + 32);
    e_xyz_tobytes(t, R.X, R.Y, R.Z);
    if (memcmp(sig, t, 32) != 0) return -1;
    return 0;
}

// ── FFI wrappers (hex strings in/out) ─────────────────────────────────────
__BLZ_FN int _ed_hexval(char c){
    if (c>='0'&&c<='9') return c-'0';
    if (c>='a'&&c<='f') return c-'a'+10;
    if (c>='A'&&c<='F') return c-'A'+10;
    return -1;
}
__BLZ_FN int _ed_hex2bin(const char* hex, int64_t hexlen, u8* out, int outn){
    if (hexlen != (int64_t)outn*2) return -1;
    for (int i=0;i<outn;i++){ int hi=_ed_hexval(hex[2*i]), lo=_ed_hexval(hex[2*i+1]); if(hi<0||lo<0) return -1; out[i]=(u8)((hi<<4)|lo); }
    return 0;
}
__BLZ_FN string _ed_bin2hex(Arena* a, const u8* b, int n, const char* where){
    __BLZ_ARENA_IN(a, where);
    char* out = (char*)(arena_alloc_aligned)(a, (int64_t)n*2+1, BLITZ_ALIGN, where);   // the runtime's own: an address, not a tagged pointer
    const char* hx="0123456789abcdef";
    for (int i=0;i<n;i++){ out[2*i]=hx[b[i]>>4]; out[2*i+1]=hx[b[i]&15]; }
    out[n*2]='\0';
    return (string){ .data = BLZ_BYTES(out), .tlen = __BLZ_TLEN((int64_t)n * 2, __blitz_tag_at(out)) };
}

// Derive the 32-byte public key (64 hex chars) from a 32-byte seed (64 hex).
__BLZ_FN string Crypto_ed25519PublicKey(Arena* arena, string seed_hex, const char* where){
    __BLZ_ARENA_IN(arena, where);
    __blitz_arena_live(arena, "a call", where);
    __blitz_live_s(seed_hex, where);
    u8 seed[32], pk[32], sk[64];
    if (_ed_hex2bin(BLZ_CSTR(seed_hex.data), __BLZ_SLEN(seed_hex), seed, 32)) return (string){ .data=BLZ_BYTES(""), .tlen=0 };
    ed25519_keypair(pk, sk, seed);
    return (_ed_bin2hex)(arena, pk, 32, where);
}
#define Crypto_ed25519PublicKey(...) Crypto_ed25519PublicKey(__VA_ARGS__, __BLZ_HERE)
// Sign msg with the seed's key; returns a 128-hex detached signature ("" on bad seed).
__BLZ_FN string Crypto_ed25519Sign(Arena* arena, string msg, string seed_hex, const char* where){
    __BLZ_ARENA_IN(arena, where);
    __blitz_arena_live(arena, "a call", where);
    __blitz_live_s(msg, where);
    __blitz_live_s(seed_hex, where);
    u8 seed[32], pk[32], sk[64], sig[64];
    if (_ed_hex2bin(BLZ_CSTR(seed_hex.data), __BLZ_SLEN(seed_hex), seed, 32)) return (string){ .data=BLZ_BYTES(""), .tlen=0 };
    ed25519_keypair(pk, sk, seed);
    ed25519_sign(sig, (const u8*)msg.data, (u64)__BLZ_SLEN(msg), sk);
    return (_ed_bin2hex)(arena, sig, 64, where);
}
#define Crypto_ed25519Sign(...) Crypto_ed25519Sign(__VA_ARGS__, __BLZ_HERE)
// Verify a detached signature (128 hex) over msg with a public key (64 hex).
__BLZ_FN bool Crypto_ed25519Verify(string msg, string sig_hex, string pubkey_hex, const char* where){
    __blitz_live_s(msg, where);
    __blitz_live_s(sig_hex, where);
    __blitz_live_s(pubkey_hex, where);
    u8 sig[64], pk[32];
    if (_ed_hex2bin(BLZ_CSTR(sig_hex.data), __BLZ_SLEN(sig_hex), sig, 64)) return false;
    if (_ed_hex2bin(BLZ_CSTR(pubkey_hex.data), __BLZ_SLEN(pubkey_hex), pk, 32)) return false;
    return ed25519_verify(sig, (const u8*)msg.data, (u64)__BLZ_SLEN(msg), pk) == 0;
}
#define Crypto_ed25519Verify(...) Crypto_ed25519Verify(__VA_ARGS__, __BLZ_HERE)

#endif /* BLITZ_ED25519_H */
