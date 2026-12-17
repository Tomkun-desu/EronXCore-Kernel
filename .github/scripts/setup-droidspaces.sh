#!/usr/bin/env bash
set -euo pipefail

KERNEL="$WORK_DIR/kernel-6.6"
DS_URL="https://github.com/ravindu644/Droidspaces-OSS.git"
DS_DIR="$RUNNER_TEMP/Droidspaces-OSS"

if [ -n "${DS_PIN_INPUT:-}" ]; then
  [[ "$DS_PIN_INPUT" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: ds_pin must be a 40-char commit SHA" >&2; exit 1; }
  DS_COMMIT="$DS_PIN_INPUT"
  echo "Droidspaces-OSS pin forced by dispatch input: $DS_COMMIT"
else
  DS_COMMIT="$(git ls-remote "$DS_URL" refs/heads/main | awk '{print $1; exit}')"
  [[ "$DS_COMMIT" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: could not resolve Droidspaces-OSS main tip" >&2; exit 1; }
fi
echo "Droidspaces-OSS tip: $DS_COMMIT"

ok=false
for i in 1 2 3 4 5; do
  rm -rf "$DS_DIR"
  if git clone --depth=1 "$DS_URL" "$DS_DIR"; then ok=true; break; fi
  sleep 5
done
[ "$ok" = true ] && [ -d "$DS_DIR/.git" ] || { echo "ERROR: Droidspaces-OSS clone failed" >&2; exit 1; }
git -C "$DS_DIR" fetch --depth=1 origin "$DS_COMMIT"
git -C "$DS_DIR" checkout -q "$DS_COMMIT"
[ "$(git -C "$DS_DIR" rev-parse HEAD)" = "$DS_COMMIT" ] || { echo "ERROR: Droidspaces pin mismatch" >&2; exit 1; }

DS_VER="$(sed -n 's/^#define DS_VERSION "\(.*\)"/\1/p' "$DS_DIR/src/include/droidspaces.h" | head -n1)"
[ -n "$DS_VER" ] || { echo "ERROR: DS_VERSION not found in Droidspaces-OSS" >&2; exit 1; }
case "$DS_VER" in v*) ;; *) DS_VER="v$DS_VER" ;; esac
echo "Droidspaces-OSS version: $DS_VER"

# Move sysvsem/sysvshm into reserved kABI slots so CONFIG_SYSVIPC does not shift task_struct.
python3 - "$KERNEL/include/linux/sched.h" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text()
if "ANDROID_KABI_USE(6, struct sysv_sem sysvsem)" in text:
    print("SYSVIPC kABI padding already present in sched.h")
    raise SystemExit(0)

old_fields = (
    "#ifdef CONFIG_SYSVIPC\n"
    "\tstruct sysv_sem\t\t\tsysvsem;\n"
    "\tstruct sysv_shm\t\t\tsysvshm;\n"
    "#endif\n"
)
new_fields = (
    "#ifdef CONFIG_SYSVIPC\n"
    "\t// struct sysv_sem\t\t\tsysvsem;\n"
    "\t// struct sysv_shm\t\t\tsysvshm;\n"
    "#endif\n"
)
old_reserve = (
    "\tANDROID_KABI_RESERVE(6);\n"
    "\tANDROID_KABI_RESERVE(7);\n"
    "\tANDROID_KABI_RESERVE(8);\n"
)
new_reserve = (
    "#ifdef CONFIG_SYSVIPC\n"
    "\tANDROID_KABI_USE(6, struct sysv_sem sysvsem);\n"
    "\t_ANDROID_KABI_REPLACE(ANDROID_KABI_RESERVE(7); ANDROID_KABI_RESERVE(8), struct sysv_shm sysvshm);\n"
    "#else\n"
    "\tANDROID_KABI_RESERVE(6);\n"
    "\tANDROID_KABI_RESERVE(7);\n"
    "\tANDROID_KABI_RESERVE(8);\n"
    "#endif\n"
)
if text.count(old_fields) != 1:
    sys.exit(f"ERROR: expected one SYSVIPC field block in sched.h, found {text.count(old_fields)}")
if text.count(old_reserve) != 1:
    sys.exit(f"ERROR: expected one ANDROID_KABI_RESERVE(6..8) block in sched.h, found {text.count(old_reserve)}")
text = text.replace(old_fields, new_fields).replace(old_reserve, new_reserve)
path.write_text(text)
print("Applied SYSVIPC kABI padding to task_struct in sched.h")
PY
grep -q 'ANDROID_KABI_USE(6, struct sysv_sem sysvsem)' "$KERNEL/include/linux/sched.h"

{
  echo "ds_commit=$DS_COMMIT"
  echo "ds_ver=$DS_VER"
} >> "$GITHUB_OUTPUT"
