#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

. /etc/profile

APP="/usr/share/banananative/AppRun"
export APPDIR=/
export HOME=/storage
export DM_LANG=ko
export LANG=ko_KR.UTF-8
export XDG_CONFIG_HOME=/storage/.config
revision="$(awk '$1=="commit"{print $2; exit}' /usr/share/banananative/source)"
cached_host_dir="/storage/.config/banananative/hosts/${revision}"
bundled_host_dir="/usr/share/banananative/hosts/${revision}"
catalog_dir="/usr/share/banananative/universal/${revision}"
export BANANANATIVE_HOST_DIR="${cached_host_dir}"
[ -x "${catalog_dir}/nxhost" ] && export BANANANATIVE_HOST_DIR="${catalog_dir}"

GAME="$(basename -- "${1:-}")"
PLATFORM="$(basename -- "${2:-switch2}")"
[ -d "${1:-}" ] && PLATFORM=switch2

if [ -r /usr/share/turnip/turnip-env.sh ]; then
  . /usr/share/turnip/turnip-env.sh
  rocknix_turnip_apply banananative "$(get_setting turnip_driver "${PLATFORM}" "${GAME}")"
fi

error() {
  echo "BananaNative: $*" >&2
  exit 2
}

[[ "${revision}" =~ ^[0-9a-f]{40}$ ]] || error "Invalid host source revision."
mkdir -p "${BANANANATIVE_HOST_DIR}" || exit 2

configure_banana_lsfg() {
  # Native LSFG is opt-in. A user-owned DLL is never included in the image.
  export DM_LSFG=0 NX_FRAMEGEN=0
  local lsfg_mode lsfg_flow lsfg_rate
  lsfg_mode="$(get_setting lsfg_mode "${PLATFORM}" "${GAME}")"
  case "${lsfg_mode}" in 2|3|4) ;; *) return 0 ;; esac
  [ "${HW_DEVICE}" = SM8750 ] || return 0
  local dll=/storage/roms/bios/Lossless.dll
  if [ ! -f "${dll}" ] || [ ! -r "${dll}" ] || [ ! -s "${dll}" ]; then
    echo "Native LSFG: missing or unreadable ${dll}" >&2
    return 0
  fi
  lsfg_flow="$(get_setting lsfg_flow_scale "${PLATFORM}" "${GAME}")"
  lsfg_rate="$(get_setting lsfg_target_rate "${PLATFORM}" "${GAME}")"
  case "${lsfg_flow}" in 0|25|30|50|75|100) ;; *) lsfg_flow=75 ;; esac
  case "${lsfg_rate}" in 0|60|90|120) ;; *) lsfg_rate=0 ;; esac
  export DM_LSFG=1 DM_LSFG_DLL="${dll}" DM_LSFG_MULT="${lsfg_mode}"
  export DM_LSFG_FLOW="${lsfg_flow}" DM_LSFG_TARGET="${lsfg_rate}" DISABLE_LSFGVK=1
  unset LSFGVK_ENV
}

ensure_host() {
  [[ "$1" =~ ^[0-9A-F]{16}$ ]] || error "Invalid title ID: $1"
  if [ -x "${catalog_dir}/nxhost_$1" ]; then
    export BANANANATIVE_HOST_DIR="${catalog_dir}"
  elif [ -x "${bundled_host_dir}/nxhost_$1" ]; then
    export BANANANATIVE_HOST_DIR="${bundled_host_dir}"
  else
    /usr/bin/install_banananative_host.sh "$1" || exit 2
    export BANANANATIVE_HOST_DIR="${cached_host_dir}"
  fi
  configure_banana_lsfg
}

if [ "$#" -eq 0 ] || [ "${1:-}" = --list ]; then
  for host in "${catalog_dir}"/nxhost_* "${bundled_host_dir}"/nxhost_* "${cached_host_dir}"/nxhost_*; do
    if [ -x "${host}" ]; then printf '%s\n' "${host##*/nxhost_}"; fi
  done | sort -u
  exit 0
fi

case "${1}" in
  --*|-h)
    exec "${APP}" "$@"
    ;;
  *.nup)
    rom="${1}"
    [ -f "${rom}" ] || error "Game file not found: ${rom}"
    name="${rom##*/}"
    id="$(printf '%s\n' "${name}" | sed -n 's/.*\[\([[:xdigit:]]\{16\}\)\].*/\1/p' | tr 'a-f' 'A-F')"
    [ -n "${id}" ] || error "Name the .nup file with [16-character title ID]."

    parent="${rom%/*}"
    [ "${parent}" != "${rom}" ] || parent=.
    pack=
    for candidate in \
      "${parent}/${id}-work/android-pack" \
      "${parent}/BananaNative/packs/${id}" \
      "/storage/roms/switch2/BananaNative/packs/${id}" \
      "/storage/.local/share/banananative/packs/${id}" \
      "${HOME}/Games/BananaNative/packs/${id}"; do
      if [ -f "${candidate}/pack.tsv" ]; then
        pack="${candidate}"
        break
      fi
    done
    [ -n "${pack}" ] || error "Prepared pack missing for ${id}; expected ${parent}/${id}-work/android-pack"
    pack_id="$(awk -F '\t' '$1=="title_id"{print $2; exit}' "${pack}/pack.tsv")"
    [ "${pack_id}" = "${id}" ] || error "Prepared pack title ID mismatch: ${pack_id}"
    ensure_host "${id}"
    if type set_kill >/dev/null 2>&1; then set_kill set "-9 nxhost_${id}"; fi
    exec "${APP}" "${pack}" "${rom}"
    ;;
  *)
    if [ -d "${1}" ] && [ -f "${1}/pack.tsv" ]; then
      id="$(awk -F '\t' '$1=="title_id"{print $2; exit}' "${1}/pack.tsv")"
      ensure_host "${id}"
      if type set_kill >/dev/null 2>&1; then set_kill set "-9 nxhost_${id}"; fi
      exec "${APP}" "$@"
    fi
    error "BananaNative accepts a prepared pack folder or a [title ID].nup file, not ${1}"
    ;;
esac
