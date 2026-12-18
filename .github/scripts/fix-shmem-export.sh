#!/usr/bin/env bash
set -euo pipefail

KERNEL="$WORK_DIR/kernel-6.6"
SHMEM="$KERNEL/mm/shmem.c"

if [ ! -f "$SHMEM" ]; then
  echo "mm/shmem.c not present; nothing to patch"
  exit 0
fi

python3 - "$SHMEM" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text()

if "EXPORT_SYMBOL(shmem_file);" in text or "EXPORT_SYMBOL_GPL(shmem_file);" in text:
    print("shmem_file already exported")
    raise SystemExit(0)

func = (
    "bool shmem_file(struct file *file)\n"
    "{\n"
    "\treturn file && file_inode(file)->i_fop == &shmem_file_operations;\n"
    "}\n"
)
if text.count(func) != 1:
    sys.exit("ERROR: shmem_file() definition not found exactly once")
text = text.replace(func, func + "EXPORT_SYMBOL(shmem_file);\n", 1)
path.write_text(text)
print("exported shmem_file for external modules")
PY

grep -q 'EXPORT_SYMBOL(shmem_file);' "$SHMEM"
echo "shmem_file export verified"
