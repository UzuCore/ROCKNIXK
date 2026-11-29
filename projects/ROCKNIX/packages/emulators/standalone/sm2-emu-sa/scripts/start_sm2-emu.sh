#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
. /etc/profile
set_kill set "-9 keisho"

ROM="$1"
if [ ! -f "${ROM}" ]; then
  echo "keisho: ROM not found: ${ROM}" >&2
  exit 1
fi

GAME="$(basename "${ROM}")"
PLATFORM="$(basename "${2:-segamodel2}")"
CONFIG_DIR="/storage/.config/keisho"
mkdir -p "${CONFIG_DIR}"
if [ ! -e "${CONFIG_DIR}/keisho.ini" ]; then
  for legacy in /storage/.config/sm2-emu/keisho.ini /storage/.config/sm2-emu/sm2-emu.ini; do
    if [ -f "${legacy}" ]; then
      cp -n "${legacy}" "${CONFIG_DIR}/keisho.ini"
      break
    fi
  done
fi

if [ -r /usr/share/turnip/turnip-env.sh ]; then
  . /usr/share/turnip/turnip-env.sh
  rocknix_turnip_apply sm2-emu "$(get_setting turnip_driver "${PLATFORM}" "${GAME}")"
fi

if [ -r /usr/share/malisx2/malisx2-env.sh ]; then
  . /usr/share/malisx2/malisx2-env.sh
  rocknix_malisx2_apply "$(get_setting vulkan_driver "${PLATFORM}" "${GAME}")"
fi

export SDL_VIDEODRIVER=wayland

CORES="$(get_setting cores "${PLATFORM}" "${GAME}")"
case "${CORES}" in
  little) EMUPERF="${SLOW_CORES}" ;;
  big) EMUPERF="${FAST_CORES}" ;;
  *) unset EMUPERF ;;
esac

OPTIONS=(--config "${CONFIG_DIR}" --fullscreen)

BACKEND="$(get_setting graphics_backend "${PLATFORM}" "${GAME}")"
case "${BACKEND}" in
  vulkan|opengl) OPTIONS+=(--graphics-backend "${BACKEND}") ;;
  *) OPTIONS+=(--graphics-backend software) ;;
esac

SCALE="$(get_setting render_scale "${PLATFORM}" "${GAME}")"
case "${SCALE}" in
  1|2|3|4) OPTIONS+=(--render-scale "${SCALE}") ;;
esac

if [ "$(get_setting vsync "${PLATFORM}" "${GAME}")" = "false" ]; then
  OPTIONS+=(--no-vsync)
fi

sway_fullscreen keisho &
echo "Command: keisho ${OPTIONS[*]} ${ROM}" >/var/log/exec.log
${EMUPERF} /usr/bin/keisho "${OPTIONS[@]}" "${ROM}" >>/var/log/exec.log 2>&1
