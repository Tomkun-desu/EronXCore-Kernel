#!/usr/bin/env python3
"""Adapt the SUSFS GKI patch to benign context drift in kernel/common.

The SUSFS gki-android15-6.6 patch is generated against a monthly snapshot.
android15-6.6-lts carries a couple of later stable commits that touch context
lines inside the same functions. Rewrite only those context lines (and fix the
hunk line counts) so git apply can place the unchanged SUSFS hunks.

Usage: normalize-susfs-patch.py <patch> <kernel_dir> <out_patch>
Exit: 0 when the adapted patch was written, 1 when nothing changed.
"""
import re
import sys
from pathlib import Path


def bump_hunk_counts(section: str, pos: int, delta: int) -> str:
    head = section.rfind("\n@@ ", 0, pos)
    if head < 0:
        raise SystemExit("ERROR: hunk header not found before match")
    head += 1
    line_end = section.find("\n", head)
    header = section[head:line_end]
    m = re.search(r"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", header)
    if not m:
        raise SystemExit("ERROR: unrecognized hunk header: " + header)
    old_n = int(m.group(2)) if m.group(2) is not None else 1
    new_n = int(m.group(4)) if m.group(4) is not None else 1
    new_header = header[: m.start()] + "@@ -%s,%d +%s,%d @@" % (
        m.group(1), old_n + delta, m.group(3), new_n + delta) + header[m.end():]
    return section[:head] + new_header + section[line_end:]


NS_OLD = " \tmnt->mnt.mnt_flags &= ~(MNT_WRITE_HOLD|MNT_MARKED|MNT_INTERNAL);\n"
NS_NEW = " \tmnt->mnt.mnt_flags &= ~(MNT_WRITE_HOLD|MNT_MARKED|MNT_INTERNAL|MNT_UMOUNT);\n"
STAT_OLD = " \t\t\t\t  STATX_ATTR_DAX);\n \n \tidmap = mnt_idmap(path->mnt);\n"
STAT_NEW = (" \t\t\t\t  STATX_ATTR_DAX |\n"
            " \t\t\t\t  STATX_ATTR_VERITY);\n"
            " \n"
            " \tidmap = mnt_idmap(path->mnt);\n")
STAT3_OLD = (" \terror = vfs_getattr(&path, stat, request_mask, flags);\n"
             " \n")
STAT3_NEW = (" \terror = vfs_getattr(&path, stat, request_mask, flags);\n"
             " \tif (error)\n"
             " \t\tgoto out_path;\n"
             " \n")


def adapt_namespace(sec: str, tree: str) -> tuple[str, bool]:
    if NS_NEW not in sec and NS_OLD in sec and "MNT_INTERNAL|MNT_UMOUNT);" in tree:
        sec = sec.replace(NS_OLD, NS_NEW, 1)
        print("normalize: fs/namespace.c clone_mnt context (MNT_UMOUNT)")
        return sec, True
    return sec, False


def adapt_stat(sec: str, tree: str) -> tuple[str, bool]:
    did = False
    if STAT_OLD in sec and "STATX_ATTR_VERITY);" in tree:
        idx = sec.index(STAT_OLD)
        sec = sec.replace(STAT_OLD, STAT_NEW, 1)
        sec = bump_hunk_counts(sec, idx, 1)
        print("normalize: fs/stat.c vfs_getattr_nosec context (STATX_ATTR_VERITY)")
        did = True
    if (STAT3_OLD in sec
            and "\terror = vfs_getattr(&path, stat, request_mask, flags);\n"
                "\tif (error)\n\t\tgoto out_path;\n" in tree):
        idx = sec.index(STAT3_OLD)
        sec = sec.replace(STAT3_OLD, STAT3_NEW, 1)
        sec = bump_hunk_counts(sec, idx, 2)
        print("normalize: fs/stat.c vfs_statx context (error -> goto out_path)")
        did = True
    return sec, did


ADAPTERS = {
    "fs/namespace.c": adapt_namespace,
    "fs/stat.c": adapt_stat,
}


def main() -> int:
    patch_path, kernel_dir, out_path = sys.argv[1:4]
    text = Path(patch_path).read_text()
    kernel = Path(kernel_dir)
    changed = False
    out = []
    for sec in re.split(r"(?=^diff --git )", text, flags=re.M):
        m = re.match(r"diff --git a/(\S+) b/(\S+)", sec)
        if m and m.group(2) in ADAPTERS:
            target = kernel / m.group(2)
            if target.is_file():
                sec, did = ADAPTERS[m.group(2)](sec, target.read_text(errors="replace"))
                changed = changed or did
        out.append(sec)
    Path(out_path).write_text("".join(out))
    return 0 if changed else 1


if __name__ == "__main__":
    sys.exit(main())
