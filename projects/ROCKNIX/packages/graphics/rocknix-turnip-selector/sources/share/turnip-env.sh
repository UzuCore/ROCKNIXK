#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later

rocknix_turnip_apply() {
  local app="$1"
  local requested="${2:-auto}"
  local dir="${TURNIP_SELECTION_DIR:-/storage/.config/turnip-drivers}"
  local root="${TURNIP_DRIVER_ROOT:-/usr/share/turnip}"
  local choice icd

  case "${requested}" in
    auto|"")
      [ -r "${dir}/${app}" ] || return 0
      IFS= read -r choice < "${dir}/${app}" || :
      ;;
    stock|rocknix|elite|armsx2)
      choice="${requested}"
      ;;
    *)
      echo "Invalid ES Turnip selection for ${app}: ${requested}" >&2
      return 0
      ;;
  esac
  case "${choice}" in
    stock)
      unset VK_DRIVER_FILES VK_ICD_FILENAMES
      ;;
    rocknix|elite|armsx2)
      icd="${root}/${choice}/freedreno_icd.aarch64.json"
      if [ -r "${icd}" ] && [ -s "${root}/${choice}/libvulkan_freedreno.so" ]; then
        export VK_DRIVER_FILES="${icd}"
        export VK_ICD_FILENAMES="${icd}"
      else
        echo "Turnip ${choice} is missing; using system Vulkan driver" >&2
        unset VK_DRIVER_FILES VK_ICD_FILENAMES
      fi
      ;;
    *)
      echo "Invalid Turnip selection for ${app}; keeping existing driver" >&2
      ;;
  esac
}
