#!/usr/bin/env bash
set -euo pipefail

KERNEL="$WORK_DIR/kernel-6.6"
ETM_H="$KERNEL/drivers/hwtracing/coresight/coresight-etm4x.h"

if [ ! -f "$ETM_H" ]; then
  echo "coresight-etm4x.h not present; nothing to patch"
  exit 0
fi

python3 - "$ETM_H" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text()

old = (
    "\t\tif (__builtin_constant_p((offset)))\t\t\t\\\n"
    "\t\t\twrite_etm4x_sysreg_const_offset((val),\t\t\\\n"
    "\t\t\t\t\t\t\t(offset));\t\\\n"
)
new = (
    "\t\tif (__is_constexpr((offset)))\t\t\t\t\\\n"
    "\t\t\twrite_etm4x_sysreg_const_offset((val),\t\t\\\n"
    "\t\t\t\t\t\t\t(offset));\t\\\n"
)
if old not in text and new in text:
    print("coresight etm4x write offset macro already uses __is_constexpr")
    raise SystemExit(0)
if text.count(old) != 1:
    sys.exit("ERROR: write_etm4x_sysreg_offset __builtin_constant_p block not found exactly once")
text = text.replace(old, new, 1)
if "#include <linux/const.h>" not in text:
    anchor = "#include <linux/spinlock.h>\n"
    if anchor not in text:
        sys.exit("ERROR: cannot find include anchor for linux/const.h")
    text = text.replace(anchor, "#include <linux/const.h>\n" + anchor, 1)
path.write_text(text)
print("patched coresight-etm4x.h: write_etm4x_sysreg_offset uses __is_constexpr")
PY

grep -q 'if (__is_constexpr((offset)))' "$ETM_H"
echo "coresight etm4x build fix verified"
