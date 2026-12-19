#!/usr/bin/env python3
"""Split an Android arm64 Image.gz-dtb into kernel (gzip) and kernel_dtb.

Image.gz-dtb = gzip-compressed kernel Image followed by the appended DTB blob.
magiskboot expects `kernel` and `kernel_dtb` as separate files; feeding the
combined file as `kernel` makes repack append the old `kernel_dtb` a second time.

Usage: python3 split-gz-dtb.py <path/to/Image.gz-dtb>
Writes ./kernel (gzip stream) and ./kernel_dtb (appended dtb) in cwd.
"""
import sys
import zlib


def main() -> int:
    if len(sys.argv) != 2:
        sys.exit("usage: split-gz-dtb.py <Image.gz-dtb>")
    data = open(sys.argv[1], "rb").read()
    d = zlib.decompressobj(16 + zlib.MAX_WBITS)
    d.decompress(data)
    dtb = d.unused_data
    if not dtb:
        sys.exit("ERROR: no appended dtb found in %s" % sys.argv[1])
    kernel = data[: len(data) - len(dtb)]
    with open("kernel", "wb") as f:
        f.write(kernel)
    with open("kernel_dtb", "wb") as f:
        f.write(dtb)
    print("kernel (gzip): %d bytes, kernel_dtb: %d bytes" % (len(kernel), len(dtb)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
