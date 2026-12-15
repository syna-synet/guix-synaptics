#!/usr/bin/env python3
"""
genx_img_v3 — FOSS reimplementation of the Synaptics GENX v3 secure-image signer.

Produces the same output format as the closed-source genx_img_v3 binary for
the --noenc (sign-only) path used in the SL26XX/KLAMATH secure-boot pipeline.

Usage:
    genx_img_v3.py --noenc -t UBOOT \
        -n <key.pem> -s <seg_id> -r <version> \
        -x <extras.bin> -l <length> \
        -i <payload.bin> -o <output.bin>

The tool writes:
    <output>       — the signed GENX v3 container image
    <output>.sig.der — the ECDSA P-521 signature in DER format

Image format (for type2 / UBOOT / LINUX / OPTEE / TEE_BOOT_PARAMETER):
    [0x000–0x003]  type_id       u32 LE  (e.g. 0x00020017 for UBOOT)
    [0x004–0x007]  seg_id        u32 LE
    [0x008–0x00b]  total_len     u32 LE  (header + body)
    [0x00c–0x01b]  reserved      16 bytes zero
    [0x01c–0x05b]  SHA-512 hash of body (64 bytes)
    [0x05c–0x063]  reserved      8 bytes zero
    [0x064–0x073]  extras        (extras_len bytes, typically 16)
    [0x074–0x273]  signature area (512 bytes; DER sig at start, rest zero)
    [0x274–…]      body / payload

The signed data (passed to ECDSA) is: header_struct[0:0x50] + extras[0:extras_len]
where header_struct is the first 80 bytes of the image above.

Total header region size = 0x50 (header struct) + 0x14 (gap/reserved) +
                           extras_len + 0x200 (sig area)
                        = 80 + 20 + extras_len + 512

For extras_len=16: 80 + 20 + 16 + 512 = 628 bytes before the body.
"""

import argparse
import hashlib
import struct
import sys
import os

try:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
    from cryptography.hazmat.primitives.asymmetric.ec import (
        EllipticCurvePrivateKey, SECP521R1 as _SECP521R1
    )
    HAVE_CRYPTOGRAPHY = True
except ImportError:
    HAVE_CRYPTOGRAPHY = False

try:
    import subprocess
    HAVE_OPENSSL = True
except ImportError:
    HAVE_OPENSSL = False


# ── type-id mapping (reverse-engineered from binary) ─────────────────────────

TYPE_MAP = {
    # Key-store types (group 1)
    'K0_SYNA':             0x00000001,
    'K0_OEM':              0x00000002,
    'K0_3RD':              0x00000003,
    'K0_TEE':              0x00000002,
    'K0_REE':              0x00000003,
    # Key-store types (group 2)
    'K1_BOOT_A':           0x00010003,
    'K1_BOOT_B':           0x00000005,
    'K1_A':                0x00000004,
    'K1_B':                0x00000005,
    'K1_C':                0x00000006,
    'K1_B_ADAC':           0x00000008,
    'K1_C_ADAC':           0x00000009,
    'K1_TEE_D':            0x00000009,
    'K1_D':                0x00000007,
    'K1_REE_B':            0x0000000b,
    'K1_REE_C':            0x0000000c,
    'K1_REE_D':            0x0000000d,
    # Boot-image types (group 3)
    'SPK':                 0x00000010,
    'UBOOT':               0x00020017,
    'SM':                  0x00000012,
    'BL':                  0x00000011,
    'RTOS':                0x00030012,
    'ATF':                 0x00020013,
    'TEE_BOOT_PARAMETER':  0x00020016,
    'LX7_SW':              0x00030014,
    'ASIP_LLE_SW':         0x00030015,
    'ASIP_CAPE2_1_SW':     0x00030016,
    'ASIP_CAPE2_2_SW':     0x00030017,
    'FASTBOOT':            0x00000026,
    'FASTLOGO':            0x00000027,
    'LINUX':               0x00020018,
    'TZK_OEM_SETTINGS':    0x00000022,
    'AVB_KEYS':            0x00000023,
    'GPU':                 0x000200aa,
    'DSP_FW':              0x00000031,
    'TSP_FW':              0x00000030,
    'NPU_FW':              0x0002001a,
    'OPTEE':               0x00020015,
    'DDR_FW0':             0x00000060,
    'DDR_FW1':             0x00000061,
    'DIF':                 0x00000040,
    'MODEL':               0x00020019,
    'OEM_COMMAND':         0x00000028,
    'DOLBY_AUDIO':         0x00000070,
}

# Types that use the "type2" code path (generate_boot_image_store_type2)
# which uses SHA-512 (not SHA-384) and the 628-byte header layout
TYPE2_TYPES = {0x00020017, 0x00020018, 0x00020015, 0x00020016}  # UBOOT, LINUX, OPTEE, TEE_BOOT_PARAMETER

# Header layout constants for type2
HDR_STRUCT_SIZE   = 0x50   # 80 bytes: type_id(4) + seg_id(4) + total_len(4) +
                           # reserved(16) + sha512_hash(64) = 92? No...
                           # Actually: type_id(4) + seg_id(4) + total_len(4) +
                           # reserved(4) + reserved(4) + reserved(4) + reserved(4) +
                           # sha512(64) = 88? Let me recalculate from the image.
                           # From the image: hash is at 0x1c, 64 bytes -> ends at 0x5c
                           # But the "header struct" that is signed is 0x50 = 80 bytes.
                           # So the signed header struct = [0x00..0x4f] = 80 bytes
                           # which includes type_id(4) + seg_id(4) + total_len(4) +
                           # reserved(16) + sha512[0:52] (52 bytes) = 80 bytes
HDR_GAP_SIZE      = 0x14   # 20 bytes: sha512[52:64] (12 bytes) + reserved (8 bytes)
                           # Wait: from the image, sha512 is at 0x1c..0x5b (64 bytes)
                           # The signed header struct is 0x50 bytes = [0x00..0x4f]
                           # So sha512[0:52] is in the signed struct, sha512[52:64] is in the gap
                           # Actually let me re-derive:
                           # [0x00-0x03] type_id
                           # [0x04-0x07] seg_id
                           # [0x08-0x0b] total_len
                           # [0x0c-0x1b] reserved (16 bytes)
                           # [0x1c-0x5b] sha512 (64 bytes)
                           # The signed header struct = 0x50 bytes = [0x00..0x4f]
                           # = type_id(4) + seg_id(4) + total_len(4) + reserved(16) + sha512[0:52]
                           # = 4+4+4+16+52 = 80 ✓
                           # The gap = [0x50..0x63] = 20 bytes
                           # = sha512[52:64] (12 bytes) + reserved (8 bytes)
                           # = 12 + 8 = 20 ✓
SIG_AREA_SIZE     = 0x200  # 512 bytes
SHA512_SIZE       = 64
EXTRAS_OFFSET     = HDR_STRUCT_SIZE + HDR_GAP_SIZE  # 0x50 + 0x14 = 0x64 = 100
BODY_OFFSET       = EXTRAS_OFFSET + 0x10 + SIG_AREA_SIZE  # 100 + 16 + 512 = 628 (for 16-byte extras)


def _load_body(path: str, fixed_len: int) -> bytes:
    """Load the payload, optionally padding to fixed_len (must be 16-byte aligned)."""
    with open(path, 'rb') as f:
        data = f.read()
    if fixed_len > 0:
        if fixed_len % 16 != 0:
            sys.exit(f"error: -l length {fixed_len} is not a multiple of 16")
        if fixed_len < len(data):
            sys.exit(f"error: -l length {fixed_len} is less than payload size {len(data)}")
        data = data.ljust(fixed_len, b'\x00')
    elif len(data) % 16 != 0:
        # Pad to next 16-byte boundary
        data = data.ljust((len(data) + 15) & ~15, b'\x00')
    return data


def _der_to_raw_p521(der_sig: bytes) -> bytes:
    """Convert a DER-encoded ECDSA signature to raw r||s (132 bytes for P-521).

    The binary stores the signature in the image as raw r||s (each component
    zero-padded to the curve size in bytes), while the .sig.der side file
    uses standard DER encoding.  P-521 components are 66 bytes each.
    """
    # Parse DER: SEQUENCE { INTEGER r, INTEGER s }
    pos = 0
    if der_sig[pos] != 0x30:
        raise ValueError("not a DER SEQUENCE")
    pos += 1
    # Skip sequence length
    if der_sig[pos] & 0x80:
        pos += 1 + (der_sig[pos] & 0x7f)
    else:
        pos += 1
    # Parse r (INTEGER)
    if der_sig[pos] != 0x02:
        raise ValueError("expected INTEGER for r")
    pos += 1
    r_len = der_sig[pos]; pos += 1
    # Handle long-form length
    if r_len & 0x80:
        n = r_len & 0x7f
        r_len = int.from_bytes(der_sig[pos-n:pos], 'big')
        # Advance past the length bytes we already consumed
        pos -= n - 1  # we consumed 1 byte of length, skip the rest
    r_bytes = der_sig[pos:pos + r_len]; pos += r_len
    # Parse s (INTEGER)
    if der_sig[pos] != 0x02:
        raise ValueError("expected INTEGER for s")
    pos += 1
    s_len = der_sig[pos]; pos += 1
    if s_len & 0x80:
        n = s_len & 0x7f
        s_len = int.from_bytes(der_sig[pos-n:pos], 'big')
        pos -= n - 1
    s_bytes = der_sig[pos:pos + s_len]

    # P-521: each component is 66 bytes; strip any leading 0x00 padding
    # that DER adds when the high bit of the first byte is set.
    r_int = int.from_bytes(r_bytes, 'big')
    s_int = int.from_bytes(s_bytes, 'big')
    r_raw = r_int.to_bytes(66, 'big')
    s_raw = s_int.to_bytes(66, 'big')
    return r_raw + s_raw


def _sign_ecdsa_p521(key_path: str, data: bytes) -> tuple[bytes, bytes]:
    """Sign data with ECDSA P-521.

    Returns (raw_sig, der_sig) where:
      raw_sig — 132-byte r||s as stored in the image
      der_sig — DER-encoded signature for the .sig.der side file
    """
    if HAVE_CRYPTOGRAPHY:
        with open(key_path, 'rb') as f:
            private_key = serialization.load_pem_private_key(f.read(), password=None)
        if not isinstance(private_key, EllipticCurvePrivateKey):
            sys.exit(f"error: {key_path} is not an EC private key")
        sig_der = private_key.sign(data, ec.ECDSA(hashes.SHA512()))
        raw_sig = _der_to_raw_p521(sig_der)
        return raw_sig, sig_der
    elif HAVE_OPENSSL:
        import tempfile, subprocess
        # Get DER signature
        with tempfile.NamedTemporaryFile(suffix='.der', delete=False) as tmp:
            tmp_path = tmp.name
        try:
            subprocess.run(
                ['openssl', 'dgst', '-sha512', '-sign', key_path, '-out', tmp_path],
                input=data, check=True
            )
            with open(tmp_path, 'rb') as f:
                sig_der = f.read()
        finally:
            os.unlink(tmp_path)
        raw_sig = _der_to_raw_p521(sig_der)
        return raw_sig, sig_der
    else:
        sys.exit("error: either 'cryptography' package or 'openssl' CLI is required")


def generate_image(
    type_id: int,
    seg_id: int,
    version: int,
    body: bytes,
    extras: bytes,
    key_path: str,
    out_path: str,
) -> None:
    """
    Generate a signed GENX v3 container image.

    Parameters
    ----------
    type_id  : u32 image type identifier (e.g. TYPE_MAP['UBOOT'])
    seg_id   : u32 segment ID (from -s)
    version  : u32 version (from -r)
    body     : payload bytes (already padded to 16-byte alignment)
    extras   : extras blob bytes
    key_path : path to EC P-521 private key PEM
    out_path : output image file path
    """
    extras_len = len(extras)
    body_len   = len(body)

    # total_len = header_region + body_len
    # header_region = HDR_STRUCT_SIZE + HDR_GAP_SIZE + extras_len + SIG_AREA_SIZE
    header_region = HDR_STRUCT_SIZE + HDR_GAP_SIZE + extras_len + SIG_AREA_SIZE
    total_len = header_region + body_len

    # ── build the 80-byte signed header struct ──────────────────────────────
    # Compute SHA-512 of the body first (needed for the header)
    body_hash = hashlib.sha512(body).digest()  # 64 bytes

    # header_struct (80 bytes) = type_id(4) + seg_id(4) + total_len(4) +
    #                            reserved(16) + body_hash[0:52]
    header_struct = struct.pack('<III', type_id, seg_id, total_len)  # 12 bytes
    header_struct += b'\x00' * 16                                     # 16 bytes reserved
    header_struct += body_hash[:52]                                   # 52 bytes (total 80)
    assert len(header_struct) == HDR_STRUCT_SIZE, \
        f"header_struct is {len(header_struct)} bytes, expected {HDR_STRUCT_SIZE}"

    # ── build the gap (20 bytes) = body_hash[52:64] + 8 zero bytes ─────────
    gap = body_hash[52:64] + b'\x00' * 8  # 12 + 8 = 20 bytes
    assert len(gap) == HDR_GAP_SIZE

    # ── signed data = header_struct + gap + extras ──────────────────────────
    # The binary signs header_struct[0:0x50] + gap[0:0x14] + extras[0:extras_len]
    # = 80 + 20 + extras_len = 100 + extras_len bytes (116 for 16-byte extras)
    # Verified against the known-good image: SHA-512 of this data verifies OK.
    signed_data = header_struct + gap + extras

    # ── ECDSA sign ──────────────────────────────────────────────────────────
    raw_sig, sig_der = _sign_ecdsa_p521(key_path, signed_data)

    # ── assemble the full image ─────────────────────────────────────────────
    # [0x000–0x04f]  header_struct (80 bytes)
    # [0x050–0x063]  gap (20 bytes: sha512[52:64] + 8 zeros)
    # [0x064–…]      extras (extras_len bytes)
    # [ …  –+0x1ff]  signature area (512 bytes: raw r||s sig + zero padding)
    # [ …  –      ]  body

    sig_area = raw_sig.ljust(SIG_AREA_SIZE, b'\x00')[:SIG_AREA_SIZE]

    image = header_struct + gap + extras + sig_area + body

    assert len(image) == total_len, \
        f"image size {len(image)} != total_len {total_len}"

    # ── write outputs ───────────────────────────────────────────────────────
    with open(out_path, 'wb') as f:
        f.write(image)

    sig_path = out_path + '.sig.der'
    with open(sig_path, 'wb') as f:
        f.write(sig_der)

    print(f"genx_img_v3: wrote {out_path} ({len(image)} bytes)")
    print(f"genx_img_v3: wrote {sig_path} ({len(sig_der)} bytes)")


def main():
    parser = argparse.ArgumentParser(
        description='genx_img_v3 — GENX v3 secure-image signer (FOSS reimplementation)',
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    parser.add_argument('--noenc', action='store_true',
                        help='no encryption (sign only)')
    parser.add_argument('-t', '--type', required=True, metavar='TYPE',
                        help='image type (e.g. UBOOT, LINUX, OPTEE)')
    parser.add_argument('-n', '--sign-key', required=True, metavar='FILE',
                        help='ECDSA P-521 private key PEM')
    parser.add_argument('-s', '--seg-id', default='0x00000000', metavar='HEX',
                        help='segment ID (default 0x00000000)')
    parser.add_argument('-r', '--version', default='0x00000000', metavar='HEX',
                        help='version (default 0x00000000)')
    parser.add_argument('-x', '--extras', metavar='FILE',
                        help='extras blob file')
    parser.add_argument('-l', '--length', default='0x0', metavar='HEX',
                        help='fixed payload length (0 = use file size)')
    parser.add_argument('-i', '--input', required=True, metavar='FILE',
                        help='payload / body input file')
    parser.add_argument('-o', '--output', required=True, metavar='FILE',
                        help='output image file')
    args = parser.parse_args()

    if not args.noenc:
        print("WARNING: encryption is not implemented in this reimplementation; "
              "proceeding with --noenc behaviour", file=sys.stderr)

    # Resolve type
    type_name = args.type.upper()
    if type_name not in TYPE_MAP:
        sys.exit(f"error: unknown image type '{args.type}'")
    type_id = TYPE_MAP[type_name]

    # Parse numeric args
    seg_id  = int(args.seg_id,  0)
    version = int(args.version, 0)
    fixed_len = int(args.length, 0)

    # Load body
    body = _load_body(args.input, fixed_len)

    # Load extras
    if args.extras:
        with open(args.extras, 'rb') as f:
            extras = f.read()
    else:
        extras = b''

    generate_image(
        type_id=type_id,
        seg_id=seg_id,
        version=version,
        body=body,
        extras=extras,
        key_path=args.sign_key,
        out_path=args.output,
    )


if __name__ == '__main__':
    main()
