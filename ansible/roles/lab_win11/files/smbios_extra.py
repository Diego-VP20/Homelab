#!/usr/bin/env python3
"""Extra SMBIOS structures for lab-win11, loaded with `-smbios file=` (roles/lab_win11).

QEMU only builds types 0-4, 16, 17, 19 and 32. A real Dell Precision 7920 also has a tower
chassis type, CPU caches, ports, slots, memory mappings and sensors, and VM checks look for
them (Win32_CacheMemory, Win32_PortConnector, Win32_SystemSlot, probes, fans) and count the
tables (al-khaser flags 40 or fewer).

Usage: smbios_extra.py <out.bin> <service tag> <memory MiB>
Writes the file only if its content changes and prints "changed" then (idempotent for Ansible).
"""
import os
import struct
import sys


def table(ttype, handle, body, strings=()):
    head = struct.pack("<BBH", ttype, 4 + len(body), handle)
    tail = b"".join(s.encode() + b"\0" for s in strings) + b"\0" if strings else b"\0\0"
    return head + body + tail


def main():
    out, tag, mem_mib = sys.argv[1], sys.argv[2], int(sys.argv[3])
    t = []
    # Type 3, chassis: Dell, 0x17 = Tower (0x07) with lock present (0x80 not set), states "safe".
    t.append(table(3, 0x0300, struct.pack("<BBBBBBBBBIBBBBB",
        1, 0x07, 2, 3, 0, 0x03, 0x03, 0x03, 0x03, 0, 0, 1, 0, 3, 0),
        ["Dell Inc.", "Not Specified", tag]))
    # Type 7, caches of one Xeon Gold 6128 (6 cores): L1 384 KB, L2 6 MB, L3 19.25 MB.
    for i, (name, conf, kb, ecc, kind, assoc) in enumerate([
            ("L1 Cache", 0x0180, 384, 0x04, 0x05, 0x07),
            ("L2 Cache", 0x0181, 6144, 0x05, 0x05, 0x08),
            ("L3 Cache", 0x0182, 19712, 0x05, 0x05, 0x01)]):
        t.append(table(7, 0x0700 + i, struct.pack("<BHHHHHBBBBII",
            1, conf, kb, kb, 0x0002, 0x0002, 0, ecc, kind, assoc, kb, kb), [name]))
    # Type 8, external ports.
    ports = [("Front USB 1", 0x12, 0x10), ("Front USB 2", 0x12, 0x10), ("Rear USB 1", 0x12, 0x10),
             ("Rear USB 2", 0x12, 0x10), ("Rear USB 3", 0x12, 0x10), ("Rear USB 4", 0x12, 0x10),
             ("NIC 1", 0x0B, 0x1F), ("NIC 2", 0x0B, 0x1F), ("Line-out", 0x1F, 0x1D),
             ("Front Audio", 0x1F, 0x1D), ("Serial 1", 0x08, 0x09)]
    for i, (name, conn, ptype) in enumerate(ports):
        t.append(table(8, 0x0800 + i, struct.pack("<BBBBB", 0, 0, 1, conn, ptype), [name]))
    # Internal connectors on the board: SATA ports, fan headers, front panel, internal USB.
    internal = [(f"SATA{i}", 0x22, 0x20) for i in range(8)] + [
        ("CPU_FAN", 0xFF, 0xFF), ("SYS_FAN1", 0xFF, 0xFF), ("SYS_FAN2", 0xFF, 0xFF),
        ("FRONT_PANEL", 0xFF, 0xFF), ("INT_USB", 0x12, 0x10), ("M.2", 0xFF, 0xFF)]
    for i, (name, conn, ptype) in enumerate(internal):
        t.append(table(8, 0x0820 + i, struct.pack("<BBBBB", 1, conn, 0, 0, ptype), [name]))
    # Type 9, PCIe slots (Gen3 x16/x8/x4), all free.
    for i, (width_type, width) in enumerate([(0xBB, 0x0D), (0xBA, 0x0B), (0xBB, 0x0D), (0xB9, 0x0A)]):
        t.append(table(9, 0x0900 + i, struct.pack("<BBBBBHBBHBB",
            1, width_type, width, 0x03, 0x04, i + 1, 0x04, 0x01, 0, 0xFF, 0xFF), [f"SLOT{i + 1}"]))
    # Type 11 (OEM strings) and 13 (BIOS language), as Dell firmware has them.
    t.append(table(11, 0x0B00, struct.pack("<B", 3), ["Dell System", "1[073A]", "3[1.0]"]))
    t.append(table(13, 0x0D00, struct.pack("<BB15sB", 1, 0, b"", 1), ["en|US|iso8859-1"]))
    # Type 20, memory device mapped address: the DIMM (QEMU's type 17 0x1100) in array map 0x1300.
    t.append(table(20, 0x1400, struct.pack("<IIHHBBB",
        0, mem_mib * 1024 - 1, 0x1100, 0x1300, 0xFF, 0, 0)))
    # Type 26, 28 (voltage/temperature probes on the CPU) and 27 (CPU fan linked to the probe).
    probe = struct.pack("<BBHHHHHIH", 1, 0x63, 0x8000, 0x8000, 0x8000, 0x8000, 0x8000, 0, 0x8000)
    t.append(table(26, 0x1A00, probe, ["CPU Voltage"]))
    t.append(table(28, 0x1C00, probe, ["CPU Temperature"]))
    t.append(table(27, 0x1B00, struct.pack("<HBBIHB", 0x1C00, 0x63, 0, 0, 0x8000, 1), ["CPU Fan"]))

    data = b"".join(t)
    if os.path.exists(out) and open(out, "rb").read() == data:
        return
    with open(out + ".tmp", "wb") as f:
        f.write(data)
    os.replace(out + ".tmp", out)
    print("changed")


if __name__ == "__main__":
    main()
