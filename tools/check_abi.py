#!/usr/bin/env python3
"""Verify that a rebuilt kernel exports every symbol a vendor module imports,
with the same MODVERSIONS CRC (the only check that matters with
CONFIG_MODVERSIONS: vermagic's release token is ignored).

Usage:
  check_abi.py --symvers out/Module.symvers --modules <dir-with-.ko> [--limit N]

Exit non-zero listing mismatches. Unresolved symbols are reported separately:
they will not load either.
"""
import argparse, pathlib, subprocess, sys, tempfile

ENTRY_SIZES = (72, 64)  # struct modversion_info: u64 crc + char name[64|56]


def read_symvers(path):
    table = {}
    for line in open(path, encoding='utf-8', errors='replace'):
        parts = line.split('\t')
        if len(parts) < 2:
            continue
        crc, name = parts[0].strip(), parts[1].strip()
        if crc.startswith('0x'):
            table[name] = int(crc, 16)
    return table


def module_versions(ko, objcopy):
    with tempfile.NamedTemporaryFile(suffix='.bin') as tmp:
        r = subprocess.run([objcopy, '-O', 'binary', '--only-section=__versions', str(ko), tmp.name],
                           capture_output=True)
        if r.returncode != 0:
            return None
        data = pathlib.Path(tmp.name).read_bytes()
    if not data:
        return {}
    for size in ENTRY_SIZES:
        if len(data) % size:
            continue
        entries, ok = {}, True
        for off in range(0, len(data), size):
            crc = int.from_bytes(data[off:off + 8], 'little')
            raw = data[off + 8:off + size].split(b'\0', 1)[0]
            if not raw or not all(32 <= c < 127 for c in raw):
                ok = False
                break
            entries[raw.decode()] = crc
        if ok and entries:
            return entries
    raise SystemExit(f'cannot parse __versions of {ko}')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--symvers', required=True)
    ap.add_argument('--modules', required=True)
    ap.add_argument('--objcopy', default='llvm-objcopy')
    ap.add_argument('--limit', type=int, default=0)
    a = ap.parse_args()

    exports = read_symvers(a.symvers)
    kos = sorted(pathlib.Path(a.modules).glob('*.ko'))
    if a.limit:
        kos = kos[:a.limit]
    missing, mismatch, checked, nover, total = [], [], 0, 0, 0
    for ko in kos:
        vers = module_versions(ko, a.objcopy)
        if not vers:
            nover += 1
            continue
        checked += 1
        total += len(vers)
        for name, crc in vers.items():
            if name not in exports:
                missing.append((ko.name, name))
            elif exports[name] != crc:
                mismatch.append((ko.name, name, hex(crc), hex(exports[name])))

    print(f'modules checked: {checked} (no __versions: {nover}), imported symbols compared: {total}')
    for title, rows in (('MISSING', missing), ('CRC MISMATCH', mismatch)):
        if rows:
            print(f'\n{title} ({len(rows)}):')
            for row in rows[:40]:
                print('  ' + ' '.join(map(str, row)))
    if missing or mismatch:
        sys.exit(1)
    print('OK: every imported symbol resolves with an identical CRC')


if __name__ == '__main__':
    main()
