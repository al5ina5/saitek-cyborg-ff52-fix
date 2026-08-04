import hashlib
import struct
import sys
from pathlib import Path


IMAGE_SCN_CNT_CODE = 0x00000020
IMAGE_SCN_MEM_EXECUTE = 0x20000000
IMAGE_SCN_MEM_READ = 0x40000000
EXPECTED_STOCK_SHA256 = "c1cd0f857b60a92c5560ce7a53c42120fc9d5ab8c96fd1ac2e42929be1efef1d"


def align(value, boundary):
    return (value + boundary - 1) & ~(boundary - 1)


def rel_call(site_va, target_va):
    displacement = target_va - (site_va + 5)
    return b"\xE8" + struct.pack("<i", displacement)


def rel_jump(site_va, target_va):
    displacement = target_va - (site_va + 5)
    return b"\xE9" + struct.pack("<i", displacement)


def patch_binary(source, destination):
    data = bytearray(Path(source).read_bytes())
    actual_hash = hashlib.sha256(data).hexdigest()
    if actual_hash != EXPECTED_STOCK_SHA256:
        raise RuntimeError(
            "unexpected source DLL hash; expected the stock FF52 6.0.4.1 "
            f"SaiPFF52.dll ({EXPECTED_STOCK_SHA256}), got {actual_hash}"
        )
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    number_of_sections = struct.unpack_from("<H", data, pe + 6)[0]
    optional_size = struct.unpack_from("<H", data, pe + 20)[0]
    optional = pe + 24
    section_table = optional + optional_size
    section_alignment = struct.unpack_from("<I", data, optional + 0x20)[0]
    file_alignment = struct.unpack_from("<I", data, optional + 0x24)[0]
    image_base = struct.unpack_from("<Q", data, optional + 0x18)[0]

    sections = []
    for index in range(number_of_sections):
        offset = section_table + index * 40
        name = bytes(data[offset:offset + 8]).split(b"\0", 1)[0].decode("ascii", "ignore")
        virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from("<IIII", data, offset + 8)
        sections.append((name, virtual_size, virtual_address, raw_size, raw_pointer, offset))

    last_va_end = max(va + max(vsize, rsize) for _, vsize, va, rsize, _, _ in sections)
    last_raw_end = max(raw + rsize for _, _, _, rsize, raw, _ in sections)
    patch_va = align(last_va_end, section_alignment)
    patch_raw = align(last_raw_end, file_alignment)
    patch_size = 0x1000
    patch_virtual_size = 0x100

    new_header = section_table + number_of_sections * 40
    if new_header + 40 > struct.unpack_from("<I", data, optional + 0x3C)[0]:
        raise RuntimeError("no room for another PE section header")
    if patch_raw < len(data):
        raise RuntimeError("unexpected data after the final section")

    data.extend(b"\0" * (patch_raw - len(data)))
    patch = bytearray(b"\xCC" * patch_size)

    # Correct the 64-bit pointer truncations found in the FF52 driver.
    stubs = {
        0x00: bytes.fromhex("9c 48 89 ce 48 c1 ee 20 48 c1 e6 20 48 09 d6 48 89 cb 9d c3"),
        0x20: bytes.fromhex("48 85 d2 4c 89 c3 48 89 d1 c3"),
        0x60: bytes.fromhex("9c 48 c1 eb 20 48 c1 e3 20 4c 09 c3 48 89 ce 9d c3"),
        0x80: bytes.fromhex("4d 89 c8 9c 48 89 ca 48 c1 ea 20 48 c1 e2 20 4c 09 d2 9d c3"),
        0xA0: bytes.fromhex("9c 48 89 cf 48 89 cb 48 c1 eb 20 48 c1 e3 20 48 09 d3 9d c3"),
        0xC0: bytes.fromhex("9c 48 89 cf 48 89 cb 48 c1 eb 20 48 c1 e3 20 48 09 d3 9d c3"),
        # SaiPFF52+0x6E50 reads [rcx+0x1C] during effect cleanup. On the
        # broken path rcx is a truncated low address; ignore that cleanup
        # query instead of dereferencing it.
        0xE0: bytes.fromhex("48 89 c8 48 c1 e8 20 74 04 8b 41 1c c3 33 c0 c3"),
        # The same broken path can carry a truncated effect pointer into the
        # two state-reset stores at +0x2160/+0x2167. Skip only those stores
        # when the pointer has no non-zero high half.
        0x100: bytes.fromhex("48 89 d8 48 c1 e8 20 74 07 44 89 83 b8 00 00 00 c3"),
        0x120: bytes.fromhex("48 89 d8 48 c1 e8 20 74 07 c7 43 1c ff ff ff ff c3"),
    }
    for offset, code in stubs.items():
        patch[offset:offset + len(code)] = code

    image_base = int(image_base)
    for site_rva, stub_offset, overwritten, branch in (
        (0x1903, 0x00, 5, rel_call),
        (0x1AB6, 0x20, 7, rel_call),
        (0x4526, 0x60, 6, rel_call),
        (0x43E0, 0x80, 6, rel_call),
        (0x1990, 0xA0, 5, rel_call),
        (0x1A40, 0xC0, 5, rel_call),
        # This is a function entry, so the wrapper must tail-jump to it and
        # return directly to the original caller.
        (0x6E50, 0xE0, 5, rel_jump),
        (0x2160, 0x100, 7, rel_call),
        (0x2167, 0x120, 7, rel_call),
    ):
        site_file = next(raw + (site_rva - va) for _, _, va, rsize, raw, _ in sections if va <= site_rva < va + rsize)
        site_va = image_base + site_rva
        target_va = image_base + patch_va + stub_offset
        replacement = branch(site_va, target_va) + b"\x90" * (overwritten - 5)
        data[site_file:site_file + overwritten] = replacement

    struct.pack_into("<H", data, pe + 6, number_of_sections + 1)
    struct.pack_into("<I", data, optional + 0x38, align(patch_va + patch_virtual_size, section_alignment))
    data[new_header:new_header + 8] = b".patch\0\0"
    struct.pack_into("<IIII", data, new_header + 8, patch_virtual_size, patch_va, patch_size, patch_raw)
    struct.pack_into("<II", data, new_header + 24, 0, 0)
    struct.pack_into("<HHI", data, new_header + 32, 0, 0, IMAGE_SCN_CNT_CODE | IMAGE_SCN_MEM_EXECUTE | IMAGE_SCN_MEM_READ)
    data.extend(patch)
    Path(destination).write_bytes(data)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: patch_pff52.py STOCK.dll PATCHED.dll")
    patch_binary(sys.argv[1], sys.argv[2])
