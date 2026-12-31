#!/usr/bin/env python3
"""
ED25519 AGAINST TWO INDEPENDENT IMPLEMENTATIONS — the runtime's signatures are
byte-identical to openssl's, and its verdicts agree with openssl's.

WHY. lib/preamble_crypto_ed25519.h is hand-written field and group arithmetic:
a carry bound off by one, a wrong limb constant or a missed reduction gives a
wrong answer for some inputs and the right one for most. The fixed vectors in
test/test_pkg_ed25519.blz pin a handful of inputs; this sweeps many. Run it
after any change to that header.

WHAT. A small C driver includes lib/preamble.h and answers sign and verify
requests on stdin. Then:
  (1) RFC 8032 section 7.1 vectors: the driver must reproduce each public key
      and signature, and so must the section 6 Python reference below, which
      shares no code with the C;
  (2) N random (seed, message) pairs, message lengths chosen around the
      SHA-512 block boundaries and up to 5 KB: public key and signature must
      equal `openssl pkeyutl -rawin`'s byte for byte, and the signature must
      verify;
  (3) for each pair, one bit flipped in the signature, the message and the
      public key: the driver's verdict must equal openssl's.
openssl's CLI refuses an empty message, so (2) and (3) start at one byte; the
empty message is RFC 8032 TEST 1 in (1).

Usage: tools/ed25519_crosscheck.py [N=300] [--opt=-O0]   (exit 1 on any mismatch)
"""
import hashlib, os, random, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
N = int(next((a for a in sys.argv[1:] if not a.startswith("--")), "300"))
OPT = next((a.split("=", 1)[1] for a in sys.argv[1:] if a.startswith("--opt=")), "-O0")

DRIVER = r'''
#include "preamble.h"
static int hx(const char *s, u8 *o, int max) {
    int n = (int)strlen(s) / 2;
    if (n > max) return -1;
    for (int i = 0; i < n; i++) { unsigned v; sscanf(s + 2 * i, "%2x", &v); o[i] = (u8)v; }
    return n;
}
static void ph(const u8 *b, int n) { for (int i = 0; i < n; i++) printf("%02x", b[i]); }
static char a[256], m[1 << 15], c[256];
static u8 msg[1 << 14];
int main(void) {
    char op[4];
    while (scanf("%3s %255s %32767s", op, a, m) == 3) {
        int n = strcmp(m, "-") ? hx(m, msg, sizeof msg) : 0;
        if (op[0] == 'S') {
            u8 seed[32], pk[32], sk[64], sig[64];
            hx(a, seed, 32); ed25519_keypair(pk, sk, seed); ed25519_sign(sig, msg, (u64)n, sk);
            ph(pk, 32); printf(" "); ph(sig, 64); printf("\n");
        } else {
            u8 pk[32], sig[64];
            if (scanf("%255s", c) != 1) return 1;
            hx(a, pk, 32); hx(c, sig, 64);
            printf("%d\n", ed25519_verify(sig, msg, (u64)n, pk) == 0);
        }
        fflush(stdout);
    }
    return 0;
}
'''

# ---- RFC 8032 section 6 reference, independent of the C ----
P = 2**255 - 19
L = 2**252 + 27742317777372353535851937790883648493
D = -121665 * pow(121666, P - 2, P) % P

def _add(p, q):
    a = (p[1] - p[0]) * (q[1] - q[0]) % P; b = (p[1] + p[0]) * (q[1] + q[0]) % P
    c = 2 * p[3] * q[3] * D % P; d = 2 * p[2] * q[2] % P
    e, f, g, h = b - a, d - c, d + c, b + a
    return (e * f % P, g * h % P, f * g % P, e * h % P)

def _mul(s, p):
    q = (0, 1, 1, 0)
    while s:
        if s & 1: q = _add(q, p)
        p = _add(p, p); s >>= 1
    return q

def _enc(p):
    zi = pow(p[2], P - 2, P); x = p[0] * zi % P; y = p[1] * zi % P
    return int.to_bytes(y | ((x & 1) << 255), 32, "little")

_GY = 4 * pow(5, P - 2, P) % P
_GX2 = (_GY * _GY - 1) * pow(D * _GY * _GY + 1, P - 2, P) % P
_GX = pow(_GX2, (P + 3) // 8, P)
if (_GX * _GX - _GX2) % P: _GX = _GX * pow(2, (P - 1) // 4, P) % P
if _GX & 1: _GX = P - _GX
G = (_GX, _GY, 1, _GX * _GY % P)

def ref_sign(seed, m):
    h = hashlib.sha512(seed).digest()
    a = int.from_bytes(h[:32], "little") & ((1 << 254) - 8) | (1 << 254)
    A = _enc(_mul(a, G))
    r = int.from_bytes(hashlib.sha512(h[32:] + m).digest(), "little") % L
    R = _enc(_mul(r, G))
    k = int.from_bytes(hashlib.sha512(R + A + m).digest(), "little") % L
    return A, R + int.to_bytes((r + k * a) % L, 32, "little")

RFC = [  # RFC 8032 section 7.1: secret key, message, public key, signature
    ("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60", b"",
     "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
     "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"),
    ("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb", bytes.fromhex("72"),
     "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
     "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"),
    ("c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7", bytes.fromhex("af82"),
     "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
     "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a"),
    ("833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42", hashlib.sha512(b"abc").digest(),
     "ec172b93ad5e563bf4932c70e1245034c35467ef2efd4d64ebf819683467e2bf",
     "dc2a4459e7369633a52b1bf277839a00201009a3efbf3ecb69bea2186c26b58909351fc9ac90b3ecfdfbc7c66431e0303dca179c138ac17ad9bef1177331a704"),
]

def main():
    # Held for the whole run: its finalizer removes the directory when main ends.
    scratch = tempfile.TemporaryDirectory(prefix="ed25519_cross.")
    tmp = scratch.name
    src, exe = os.path.join(tmp, "driver.c"), os.path.join(tmp, "driver")
    with open(src, "w") as f: f.write(DRIVER)
    subprocess.run(["gcc", OPT, "-fwrapv", "-ffp-contract=off", "-w", "-I", os.path.join(ROOT, "lib"), src, "-o", exe,
                    "-lm", "-lpthread"], check=True)
    drv = subprocess.Popen([exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, errors="replace")

    def ask(line):
        drv.stdin.write(line + "\n"); drv.stdin.flush()
        return drv.stdout.readline().split()

    def path(name, data):
        p = os.path.join(tmp, name)
        with open(p, "wb") as f: f.write(data)
        return p

    def ossl_sign(seed, m):
        k = path("k.der", bytes.fromhex("302e020100300506032b657004220420") + seed)
        sig = subprocess.run(["openssl", "pkeyutl", "-sign", "-rawin", "-keyform", "DER", "-inkey", k,
                              "-in", path("m", m)], capture_output=True, check=True).stdout
        pub = subprocess.run(["openssl", "pkey", "-inform", "DER", "-in", k, "-pubout", "-outform", "DER"],
                             capture_output=True, check=True).stdout[-32:]
        return pub.hex(), sig.hex()

    def ossl_verify(pk, m, sig):
        k = path("p.der", bytes.fromhex("302a300506032b6570032100") + pk)
        r = subprocess.run(["openssl", "pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER", "-inkey", k,
                            "-in", path("m", m), "-sigfile", path("s", sig)], capture_output=True)
        return 1 if r.returncode == 0 else 0

    bad = 0
    for seed, m, pk, sig in RFC:
        A, S = ref_sign(bytes.fromhex(seed), m)
        got = ask(f"S {seed} {m.hex() or '-'}")
        if (A.hex(), S.hex()) != (pk, sig): bad += 1; print(f"reference disagrees with RFC 8032 for {seed[:8]}")
        if got != [pk, sig]: bad += 1; print(f"runtime disagrees with RFC 8032 for {seed[:8]}")
        if ask(f"V {pk} {m.hex() or '-'} {sig}") != ["1"]: bad += 1; print(f"RFC signature {seed[:8]} rejected")

    rnd = random.Random(489)
    flips = 0
    for _ in range(N):
        seed = bytes(rnd.getrandbits(8) for _ in range(32))
        n = rnd.choice([1, 2, 31, 32, 63, 64, 111, 112, 127, 128, 129, rnd.randrange(1, 600), rnd.randrange(600, 5000)])
        m = bytes(rnd.getrandbits(8) for _ in range(n))
        pk, sig = ask(f"S {seed.hex()} {m.hex()}")
        if (pk, sig) != ossl_sign(seed, m): bad += 1; print(f"sign differs from openssl: seed {seed.hex()} len {n}")
        if ask(f"V {pk} {m.hex()} {sig}") != ["1"]: bad += 1; print(f"own signature rejected: seed {seed.hex()}")
        for target in ("sig", "msg", "pk"):
            parts = {"sig": bytearray.fromhex(sig), "msg": bytearray(m), "pk": bytearray.fromhex(pk)}
            t = parts[target]; bit = rnd.randrange(len(t) * 8); t[bit // 8] ^= 1 << (bit % 8)
            ours = int(ask(f"V {parts['pk'].hex()} {parts['msg'].hex()} {parts['sig'].hex()}")[0])
            theirs = ossl_verify(bytes(parts["pk"]), bytes(parts["msg"]), bytes(parts["sig"]))
            flips += 1
            if ours != theirs: bad += 1; print(f"verdict differs from openssl ({target} flipped): ours {ours} openssl {theirs}")
    drv.stdin.close(); drv.wait()
    print(f"ed25519 crosscheck ({OPT}): {len(RFC)} RFC 8032 vectors, {N} openssl sign/verify pairs, "
          f"{flips} bit-flip verdicts; {bad} mismatch(es)")
    return 1 if bad else 0

if __name__ == "__main__":
    sys.exit(main())
