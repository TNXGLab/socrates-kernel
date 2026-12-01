#!/usr/bin/env python3
"""Replace the kernel inside an Android boot.img (header v3/v4), keep everything else.

Usage: repack_boot.py <stock-boot.img> <new-Image> <out-boot.img>
Round-trips byte-exactly when <new-Image> equals the stock kernel payload.
"""
import struct, sys

PAGE = 4096

def load(path):
    with open(path, 'rb') as f:
        raw = f.read()
    assert raw[:8] == b'ANDROID!', 'not an Android boot image'
    kernel_size, ramdisk_size, os_version, header_size = struct.unpack('<4I', raw[8:24])
    header_version = struct.unpack('<I', raw[40:44])[0]
    assert header_version in (3, 4), f'unsupported header version {header_version}'
    return raw, kernel_size, ramdisk_size, header_size, header_version

def main():
    stock, ksize, rsize, hsize, hv = load(sys.argv[1])
    new_kernel = open(sys.argv[2], 'rb').read()
    hdr = bytearray(stock[:hsize])
    struct.pack_into('<I', hdr, 8, len(new_kernel))
    # kernel payload starts on the first page boundary after the header
    koff = ((hsize + PAGE - 1) // PAGE) * PAGE
    tail = stock[koff + ((ksize + PAGE - 1) // PAGE) * PAGE + ((rsize + PAGE - 1) // PAGE) * PAGE:]
    out = bytearray(hdr)
    out += b'\0' * (koff - len(out))
    out += new_kernel
    out += b'\0' * ((-len(out)) % PAGE)
    out += tail
    if hv == 4:
        struct.pack_into('<I', out, 1580, 0)  # signature_size = 0, bootloader is unlocked
    with open(sys.argv[3], 'wb') as f:
        f.write(out)
    print(f'kernel {ksize} -> {len(new_kernel)} bytes, tail {len(tail)} bytes, total {len(out)}')

if __name__ == '__main__':
    main()
