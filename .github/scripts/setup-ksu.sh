#!/usr/bin/env bash
set -euo pipefail

KERNEL="$WORK_DIR/kernel-6.6"
KSU_URL="https://github.com/pershoot/KernelSU-Next.git"
KSU_BRANCH="dev-susfs"
KSU_DIR="$KERNEL/KernelSU-Next"

if [ -n "${KSU_PIN_INPUT:-}" ]; then
  [[ "$KSU_PIN_INPUT" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: ksu_pin must be a 40-char commit SHA" >&2; exit 1; }
  KSU_TIP="$KSU_PIN_INPUT"
  echo "KernelSU-Next pin forced by dispatch input: $KSU_TIP"
else
  KSU_TIP="$(git ls-remote "$KSU_URL" "refs/heads/$KSU_BRANCH" | awk '{print $1; exit}')"
  [[ "$KSU_TIP" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: could not resolve KernelSU-Next $KSU_BRANCH tip" >&2; exit 1; }
fi
echo "KernelSU-Next tip: $KSU_TIP"

if [ ! -d "$KSU_DIR/.git" ]; then
  rm -rf "$KSU_DIR"
  ok=false
  for i in 1 2 3; do
    if git clone "$KSU_URL" "$KSU_DIR"; then ok=true; break; fi
    rm -rf "$KSU_DIR"
    sleep 10
  done
  [ "$ok" = true ] || { echo "ERROR: KernelSU-Next clone failed" >&2; exit 1; }
fi

ok=false
for i in 1 2 3; do
  if git -C "$KSU_DIR" fetch --tags "$KSU_URL" \
      "+refs/heads/$KSU_BRANCH:refs/remotes/origin/$KSU_BRANCH" \
      "+refs/heads/dev:refs/remotes/origin/dev"; then
    ok=true
    break
  fi
  sleep 10
done
[ "$ok" = true ] || { echo "ERROR: KernelSU-Next fetch failed" >&2; exit 1; }

# Full clone is required: Kbuild derives versionCode from git rev-list --count.
if [ "$(git -C "$KSU_DIR" rev-parse --is-shallow-repository)" != "false" ]; then
  echo "ERROR: KernelSU-Next clone is shallow; versionCode would be wrong" >&2
  exit 1
fi

git -C "$KSU_DIR" checkout -B "$KSU_BRANCH" "$KSU_TIP"
[ "$(git -C "$KSU_DIR" rev-parse HEAD)" = "$KSU_TIP" ] || { echo "ERROR: KernelSU-Next checkout mismatch" >&2; exit 1; }
[ "$(git -C "$KSU_DIR" branch --show-current)" = "$KSU_BRANCH" ] || { echo "ERROR: KernelSU-Next branch mismatch" >&2; exit 1; }

# Mirror kernel/Kbuild: 30000 + rev-list --count $(merge-base HEAD origin/dev).
BASE_COMMIT="$(git -C "$KSU_DIR" merge-base HEAD refs/remotes/origin/dev 2>/dev/null || true)"
[ -n "$BASE_COMMIT" ] || { echo "ERROR: KernelSU-Next merge-base with origin/dev not found" >&2; exit 1; }
KSU_VERSION=$((30000 + $(git -C "$KSU_DIR" rev-list --count "$BASE_COMMIT")))
KSU_TAG="$(git -C "$KSU_DIR" describe --tags --abbrev=0 "$BASE_COMMIT" 2>/dev/null || echo unknown)"
KSU_DESCRIBE="$(git -C "$KSU_DIR" describe --tags --long --abbrev=8 "$BASE_COMMIT" 2>/dev/null || echo "$KSU_TAG")"
echo "KernelSU-Next versionCode: $KSU_VERSION"
echo "KernelSU-Next tag: $KSU_TAG ($KSU_DESCRIBE)"

# Kleaf's source filegroup excludes dotfiles, so KernelSU-Next/.git may not be
# visible inside the Bazel sandbox. Hard-code the same values as the fallback
# constants in kernel/Kbuild so KSU_VERSION never degrades to 1.
KSU_KBUILD="$KSU_DIR/kernel/Kbuild"
[ -f "$KSU_KBUILD" ] || { echo "ERROR: $KSU_KBUILD not found" >&2; exit 1; }
grep -q '^KSU_VERSION_FALLBACK := ' "$KSU_KBUILD" || { echo "ERROR: KSU_VERSION_FALLBACK not found in Kbuild" >&2; exit 1; }
grep -q '^KSU_VERSION_TAG_FALLBACK := ' "$KSU_KBUILD" || { echo "ERROR: KSU_VERSION_TAG_FALLBACK not found in Kbuild" >&2; exit 1; }
sed -i "s/^KSU_VERSION_FALLBACK := .*/KSU_VERSION_FALLBACK := $KSU_VERSION/" "$KSU_KBUILD"
sed -i "s/^KSU_VERSION_TAG_FALLBACK := .*/KSU_VERSION_TAG_FALLBACK := $KSU_TAG/" "$KSU_KBUILD"
grep -qx "KSU_VERSION_FALLBACK := $KSU_VERSION" "$KSU_KBUILD"
grep -qx "KSU_VERSION_TAG_FALLBACK := $KSU_TAG" "$KSU_KBUILD"
echo "KernelSU-Next Kbuild fallback pinned to version $KSU_VERSION / tag $KSU_TAG"

# Wire KernelSU-Next as drivers/kernelsu.
if [ -e "$KERNEL/drivers/kernelsu" ] && [ ! -L "$KERNEL/drivers/kernelsu" ]; then
  echo "ERROR: $KERNEL/drivers/kernelsu exists and is not a symlink" >&2
  exit 1
fi
ln -sfn ../KernelSU-Next/kernel "$KERNEL/drivers/kernelsu"
test -d "$KERNEL/drivers/kernelsu"

if ! grep -q 'source "drivers/kernelsu/Kconfig"' "$KERNEL/drivers/Kconfig"; then
  printf '\nsource "drivers/kernelsu/Kconfig"\n' >> "$KERNEL/drivers/Kconfig"
fi
if ! grep -q 'obj-$(CONFIG_KSU) += kernelsu/' "$KERNEL/drivers/Makefile"; then
  printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$KERNEL/drivers/Makefile"
fi
grep -q 'source "drivers/kernelsu/Kconfig"' "$KERNEL/drivers/Kconfig"
grep -q 'obj-$(CONFIG_KSU) += kernelsu/' "$KERNEL/drivers/Makefile"

{
  echo "ksu_sha=$KSU_TIP"
  echo "ksu_version=$KSU_VERSION"
  echo "ksu_tag=$KSU_TAG"
  echo "ksu_describe=$KSU_DESCRIBE"
} >> "$GITHUB_OUTPUT"
