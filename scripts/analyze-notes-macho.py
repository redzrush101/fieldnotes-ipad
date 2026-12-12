#!/usr/bin/env python3
"""Small dependency-free Mach-O header/load-command reader for offline reports."""
import os
import struct
import sys

CPU_TYPES = {
    7: "x86", 0x01000007: "x86_64", 12: "arm", 0x0100000C: "arm64",
    0x0200000C: "arm64_32", 18: "powerpc", 0x01000012: "powerpc64",
}
LOAD_NAMES = {
    0x1: "LC_SEGMENT", 0x2: "LC_SYMTAB", 0xB: "LC_DYSYMTAB",
    0xC: "LC_LOAD_DYLIB", 0xD: "LC_ID_DYLIB", 0x18: "LC_LOAD_WEAK_DYLIB",
    0x1B: "LC_UUID", 0x22: "LC_DYLD_INFO", 0x80000022: "LC_DYLD_INFO_ONLY",
    0x23: "LC_VERSION_MIN_MACOSX", 0x24: "LC_VERSION_MIN_IPHONEOS",
    0x25: "LC_VERSION_MIN_TVOS", 0x26: "LC_VERSION_MIN_WATCHOS",
    0x2A: "LC_VERSION_MIN_IPHONESIMULATOR", 0x2F: "LC_BUILD_VERSION",
    0x19: "LC_SEGMENT_64", 0x1D: "LC_CODE_SIGNATURE",
    0x80000018: "LC_LOAD_WEAK_DYLIB", 0x8000001F: "LC_REEXPORT_DYLIB",
    0x8000001C: "LC_RPATH",
    0x80000028: "LC_MAIN", 0x80000033: "LC_DYLD_EXPORTS_TRIE",
    0x80000034: "LC_DYLD_CHAINED_FIXUPS", 0x80000035: "LC_FILESET_ENTRY",
}
DYLIB_COMMANDS = {0xC, 0xD, 0x18, 0x80000018, 0x8000001F, 0x80000023}


def u32(data, off, endian):
    return struct.unpack_from(endian + "I", data, off)[0]


def cstring(data):
    return data.split(b"\0", 1)[0].decode("utf-8", "replace")


def slices(data):
    magic = data[:4]
    fat = {
        b"\xca\xfe\xba\xbe": (">", False), b"\xbe\xba\xfe\xca": ("<", False),
        b"\xca\xfe\xba\xbf": (">", True), b"\xbf\xba\xfe\xca": ("<", True),
    }
    if magic not in fat:
        yield 0, len(data), data
        return
    endian, is64 = fat[magic]
    count = u32(data, 4, endian)
    entry_size = 32 if is64 else 20
    if count > 4096 or 8 + count * entry_size > len(data):
        raise ValueError("invalid or unreasonable FAT architecture table")
    for i in range(count):
        pos = 8 + i * entry_size
        if is64:
            cpu, _sub, offset, size, _align, _reserved = struct.unpack_from(endian + "IIQQII", data, pos)
        else:
            cpu, _sub, offset, size, _align = struct.unpack_from(endian + "IIIII", data, pos)
        if offset + size > len(data):
            raise ValueError(f"FAT slice {i} extends beyond file")
        yield cpu, size, data[offset:offset + size]


def parse_slice(data):
    magics = {
        b"\xce\xfa\xed\xfe": ("<", False), b"\xfe\xed\xfa\xce": (">", False),
        b"\xcf\xfa\xed\xfe": ("<", True), b"\xfe\xed\xfa\xcf": (">", True),
    }
    if data[:4] not in magics:
        raise ValueError("not a supported thin Mach-O slice")
    endian, is64 = magics[data[:4]]
    header_fmt = endian + ("IiiIIIII" if is64 else "IiiIIII")
    header = struct.unpack_from(header_fmt, data, 0)
    _magic, cpu, subtype, filetype, ncmds, sizeofcmds, flags = header[:7]
    header_size = 32 if is64 else 28
    if ncmds > 100000 or header_size + sizeofcmds > len(data):
        raise ValueError("invalid load-command table bounds")
    output = [f"Architecture: {CPU_TYPES.get(cpu, hex(cpu))} (subtype {subtype})",
              f"File type: {filetype}", f"Flags: 0x{flags:x}",
              f"Load commands: {ncmds}", ""]
    pos = header_size
    for idx in range(ncmds):
        if pos + 8 > len(data):
            raise ValueError(f"truncated load command {idx}")
        cmd, size = struct.unpack_from(endian + "II", data, pos)
        if size < 8 or pos + size > len(data):
            raise ValueError(f"invalid load command {idx} size {size}")
        name = LOAD_NAMES.get(cmd, f"LC_UNKNOWN_0x{cmd:08x}")
        line = f"[{idx}] {name} (0x{cmd:08x}), size {size}"
        if cmd in DYLIB_COMMANDS and size >= 24:
            nameoff = u32(data, pos + 8, endian)
            if 8 <= nameoff < size:
                line += f"; dependency: {cstring(data[pos + nameoff:pos + size])}"
        elif cmd == 0x1B and size >= 24:
            line += f"; UUID: {data[pos + 8:pos + 24].hex()}"
        elif cmd in (0x1, 0x19) and size >= (56 if cmd == 0x19 else 40):
            segname = cstring(data[pos + 8:pos + 24])
            line += f"; segment: {segname}"
        elif cmd == 0x2 and size >= 24:
            _cmd, _sz, symoff, nsyms, stroff, strsize = struct.unpack_from(endian + "IIIIII", data, pos)
            line += f"; nsyms={nsyms}, symbol table offset={symoff}, string table offset={stroff}, size={strsize}"
        elif cmd == 0x2F and size >= 24:
            platform, minos, sdk, ntools = struct.unpack_from(endian + "IIII", data, pos + 8)
            line += f"; platform={platform}, minos=0x{minos:x}, sdk=0x{sdk:x}, tools={ntools}"
        output.append(line)
        pos += size
    return output


def main(path):
    with open(path, "rb") as f:
        data = f.read()
    print(f"Input: {os.path.abspath(path)}")
    print(f"File size: {len(data)} bytes")
    for idx, (cpu, _size, image) in enumerate(slices(data)):
        print(f"\n=== Slice {idx} (FAT CPU: {CPU_TYPES.get(cpu, hex(cpu))}) ===")
        for line in parse_slice(image):
            print(line)


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except (IndexError, OSError, ValueError, struct.error) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        sys.exit(1)
