#!/usr/bin/env python3
"""reader-side reference for the FeliCa Lite-S MAC / MAC_A checks

  lite-mac-ref.py selftest
  lite-mac-ref.py mac CK RC BLOCKS DATA
"""
import sys
import warnings

warnings.filterwarnings("ignore")
try:
    from cryptography.hazmat.decrepit.ciphers.algorithms import TripleDES
except ImportError:
    from cryptography.hazmat.primitives.ciphers.algorithms import TripleDES
from cryptography.hazmat.primitives.ciphers import Cipher, modes


def tdes_cbc(key16, iv, data):
    e = Cipher(TripleDES(bytes(key16)), modes.CBC(bytes(iv))).encryptor()   # 16-byte key: K1 K2 K1
    return e.update(bytes(data)) + e.finalize()


def generate_mac(data, key, iv, flip_key=False):
    # nfcpy's FelicaLite.generate_mac
    key = bytes(key[8:] + key[:8]) if flip_key else bytes(key)
    txt = b"".join(bytes(reversed(data[i:i + 8])) for i in range(0, len(data), 8))
    return tdes_cbc(key, iv, txt)[:-9:-1]


def session(ck_block, rc_block):
    # Reader's values: the blocks' 8-byte halves reversed
    key = ck_block[7::-1] + ck_block[15:7:-1]
    rc = rc_block[7::-1] + rc_block[15:7:-1]
    return tdes_cbc(key, b"\0" * 8, rc), rc[0:8]


def expected(ck_block, rc_block, blocks, data):
    sk, iv = session(ck_block, rc_block)
    if blocks[-1] == 0x91:
        plain = b"".join(bytes([b, 0]) for b in blocks).ljust(8, b"\xff")
        return generate_mac(plain + data, sk, iv)
    return generate_mac(data, sk, iv)


def selftest():
    ok = True
    for flip, want in ((False, "0b1268d7a4ac6932"), (True, "18cdd33c0fb25dd7")):
        got = generate_mac(bytes(range(32)), bytes(range(16)), bytes(range(8)), flip).hex()
        ok &= got == want
        print("generate_mac flip=%s: %s %s" % (flip, got, "ok" if got == want else "WANT " + want))
    # nfcpy test_authenticate vector
    password = b"0123456789abcdef"
    ck_block = password[7::-1] + password[15:7:-1]
    rc_block = bytes.fromhex("07060504030201000f0e0d0c0b0a0908")
    got = expected(ck_block, rc_block, [0x82, 0x81], bytes(16)).hex()
    ok &= got == "cc97f1b97b8bbc79"
    print("authenticate MAC: %s %s" % (got, "ok" if got == "cc97f1b97b8bbc79" else "WANT cc97f1b97b8bbc79"))
    return ok


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "selftest":
        sys.exit(0 if selftest() else 1)
    if len(sys.argv) == 6 and sys.argv[1] == "mac":
        ck, rc = bytes.fromhex(sys.argv[2]), bytes.fromhex(sys.argv[3])
        blocks = [int(b, 16) for b in sys.argv[4].split(",")]
        print(expected(ck, rc, blocks, bytes.fromhex(sys.argv[5])).hex())
        sys.exit(0)
    sys.exit(__doc__)
