#!/usr/bin/env bash
set -euo pipefail

KERNEL="$WORK_DIR/kernel-6.6"
NM_URL="https://github.com/maxsteeel/nomount.git"
NM_DIR="$KERNEL/NoMount"

if [ -n "${NM_PIN_INPUT:-}" ]; then
  [[ "$NM_PIN_INPUT" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: nm_pin must be a 40-char commit SHA" >&2; exit 1; }
  NM_COMMIT="$NM_PIN_INPUT"
  echo "NoMount pin forced by dispatch input: $NM_COMMIT"
else
  NM_COMMIT="$(git ls-remote "$NM_URL" refs/heads/dev | awk '{print $1; exit}')"
  [[ "$NM_COMMIT" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: could not resolve NoMount dev tip" >&2; exit 1; }
fi
echo "NoMount tip: $NM_COMMIT"

NM_SETUP="$RUNNER_TEMP/nomount-setup-$NM_COMMIT.sh"
curl --fail --location --silent --show-error --retry 5 --retry-delay 5 --retry-all-errors \
  "https://raw.githubusercontent.com/maxsteeel/nomount/${NM_COMMIT}/kernel/setup.sh" \
  --output "$NM_SETUP"
test -s "$NM_SETUP"
chmod 0755 "$NM_SETUP"

if [ ! -d "$NM_DIR" ]; then
  git clone --no-checkout "$NM_URL" "$NM_DIR"
fi
git -C "$NM_DIR" fetch --depth=1 origin "$NM_COMMIT"
git -C "$NM_DIR" checkout --detach --quiet "$NM_COMMIT"
[ "$(git -C "$NM_DIR" rev-parse HEAD)" = "$NM_COMMIT" ] || { echo "ERROR: NoMount pin mismatch" >&2; exit 1; }

( cd "$KERNEL" && "$NM_SETUP" "$NM_COMMIT" )
test -L "$KERNEL/fs/nomount" || { echo "ERROR: fs/nomount symlink missing" >&2; exit 1; }
grep -q 'obj-$(CONFIG_NOMOUNT) += nomount/' "$KERNEL/fs/Makefile" || { echo "ERROR: fs/Makefile NoMount entry missing" >&2; exit 1; }
grep -q 'source "fs/nomount/Kconfig"' "$KERNEL/fs/Kconfig" || { echo "ERROR: fs/Kconfig NoMount source missing" >&2; exit 1; }

# Builtin builds never define MODULE, so guard the otherwise unused variable.
NM_SRC="$KERNEL/fs/nomount/nomount.c"
if grep -qx 'static struct kobject \*mod_kobj_parent_backup;' "$NM_SRC"; then
  sed -i '/^static struct kobject \*mod_kobj_parent_backup;$/i #ifdef MODULE' "$NM_SRC"
  sed -i '/^static struct kobject \*mod_kobj_parent_backup;$/a #endif' "$NM_SRC"
  echo "guarded mod_kobj_parent_backup behind MODULE for builtin build"
fi

NM_WIRE="$(sed -n 's/^#define NOMOUNT_BASE_VERSION "\(.*\)"/\1/p' "$NM_DIR/kernel/src/nomount.h" | head -n1)"
NM_VER=""
if [ -f "$NM_DIR/update.json" ]; then
  NM_VER="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("version",""))' "$NM_DIR/update.json" 2>/dev/null || true)"
fi
if [ -z "$NM_VER" ]; then
  NM_VER="$(git ls-remote --tags --refs "$NM_URL" 'v*' | sed 's#.*refs/tags/##' | sort -V | tail -n1 || true)"
fi
[ -n "$NM_VER" ] || NM_VER="unknown"
echo "NoMount release label: $NM_VER (kernel wire $NM_WIRE)"

{
  echo "nm_commit=$NM_COMMIT"
  echo "nm_ver=$NM_VER"
  echo "nm_wire=$NM_WIRE"
} >> "$GITHUB_OUTPUT"
