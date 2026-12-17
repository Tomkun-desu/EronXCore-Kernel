#!/usr/bin/env bash
set -euo pipefail

RODIN_CONFIG="$WORK_DIR/kernel_device_modules-6.6/kernel/configs/rodin.config"
test -s "$RODIN_CONFIG"

set_cfg() {
  local line="$1" sym
  case "$line" in
    '# CONFIG_'*' is not set')
      sym="${line#'# '}"; sym="${sym%' is not set'}"
      sed -i "/^# ${sym} is not set$/d; /^${sym}=/d" "$RODIN_CONFIG"
      ;;
    CONFIG_*=*)
      sym="${line%%=*}"
      sed -i "/^# ${sym} is not set$/d; /^${sym}=/d" "$RODIN_CONFIG"
      ;;
    *)
      echo "ERROR: unexpected config line: $line" >&2
      exit 1
      ;;
  esac
  printf '%s\n' "$line" >> "$RODIN_CONFIG"
}

# KernelSU-Next + SUSFS.
set_cfg "CONFIG_KSU=y"
set_cfg "# CONFIG_KSU_DEBUG is not set"
set_cfg "# CONFIG_KSU_DISABLE_MANAGER is not set"
set_cfg "# CONFIG_KSU_DISABLE_POLICY is not set"
for sym in \
  CONFIG_KSU_SUSFS \
  CONFIG_KSU_SUSFS_SUS_PATH \
  CONFIG_KSU_SUSFS_SUS_MOUNT \
  CONFIG_KSU_SUSFS_SUS_KSTAT \
  CONFIG_KSU_SUSFS_SPOOF_UNAME \
  CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
  CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
  CONFIG_KSU_SUSFS_OPEN_REDIRECT \
  CONFIG_KSU_SUSFS_SUS_MAP; do
  set_cfg "${sym}=y"
done

# Droidspaces-OSS IPC/namespace fragment.
if [ "${USE_DS:-false}" = "true" ]; then
  for sym in \
    CONFIG_PID_NS \
    CONFIG_SYSVIPC \
    CONFIG_POSIX_MQUEUE \
    CONFIG_IPC_NS \
    CONFIG_DEVTMPFS \
    CONFIG_BINFMT_MISC \
    CONFIG_BINFMT_SCRIPT \
    CONFIG_BINFMT_ELF; do
    set_cfg "${sym}=y"
  done
  set_cfg "# CONFIG_USER_NS is not set"
fi

# NoMount.
if [ "${USE_NOMOUNT:-false}" = "true" ]; then
  set_cfg "CONFIG_NOMOUNT=y"
fi

# Preserve the rodin baseband_guard LSM entry and require it to stay intact.
grep -q 'baseband_guard' "$RODIN_CONFIG" || { echo "ERROR: baseband_guard missing from rodin.config" >&2; exit 1; }
grep -qx 'CONFIG_KSU=y' "$RODIN_CONFIG"
grep -qx 'CONFIG_KSU_SUSFS=y' "$RODIN_CONFIG"
echo "===== rodin.config added lines ====="
grep -E '^(CONFIG_KSU|CONFIG_NOMOUNT|CONFIG_PID_NS|CONFIG_SYSVIPC|CONFIG_POSIX_MQUEUE|CONFIG_IPC_NS|CONFIG_DEVTMPFS|CONFIG_BINFMT_|# CONFIG_USER_NS)' "$RODIN_CONFIG" || true
echo "===== end rodin.config ====="
