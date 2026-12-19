#!/usr/bin/env python3
"""Make the module loader ignore MODVERSIONS CRC mismatches.

MIUI's vendor .ko files (qca_cld3_wlan.ko, exfat.ko, msm-vidc*.ko ...) were
built from Xiaomi's private kernel tree. Their exported-symbol CRCs do NOT
match a kernel built from the public sagit-p-oss source, even with the exact
stock /proc/config.gz config:

  vendor expected module_layout CRC : 0x31db4ef4
  stock-config build CRC            : 0x78e5d1c3
  docker-config build CRC           : 0x4afc6816

So patch check_version() to always succeed, allowing the stock vendor modules
to load. CONFIG_MODULE_SIG_FORCE is also turned off in docker.config.

Usage: patch-modversions.py <path/to/kernel/module.c>
"""
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "module.c"
src = open(path, encoding="utf-8", errors="replace").read()
marker = "static int check_version(Elf_Shdr *sechdrs,"
idx = src.index(marker)
decl = "struct modversion_info *versions;"
didx = src.index(decl, idx)
insert_at = src.index("\n", didx) + 1
patch = (
    "\n\t/* [mi6-docker] vendor modules were built from Xiaomi's private tree;\n"
    "\t * their MODVERSIONS CRCs never match public sagit-p-oss builds.\n"
    "\t * Accept them (config delta is limited to Docker/WireGuard features). */\n"
    "\treturn 1;\n"
)
src = src[:insert_at] + patch + src[insert_at:]
open(path, "w", encoding="utf-8").write(src)
print("patched check_version() -> always returns 1")
