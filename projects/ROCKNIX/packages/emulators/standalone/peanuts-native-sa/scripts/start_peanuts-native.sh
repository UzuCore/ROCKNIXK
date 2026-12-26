#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

. /etc/profile

host=/usr/bin/nxhost_peanuts
shared=/usr/share/peanuts-native
config=/storage/.config/peanuts-native
data_root=/storage/.local/share/peanuts-native
error() { echo "Peanuts Native: $*" >&2; exit 2; }
# Test deployment is isolated from all normal title data, configuration and executable.
if [ -n "${ROCKNIX_PEANUTS_TEST_ROOT:-}" ]; then
  root="${ROCKNIX_PEANUTS_TEST_ROOT}"
  [[ "$root" =~ ^/storage/peanuts-native-test-[A-Za-z0-9_-]+$ ]] || error "Invalid isolated test root"
  [ -d "$root" ] && [ "$(/usr/bin/realpath "$root")" = "$root" ] || error "Test root missing or symlinked"
  host="$root/bin/nxhost_peanuts"
  shared="$root/share"
  config="$root/config"
  data_root="$root/data"
  for path in "$host" "$shared" "$config" "$data_root"; do
    [[ "$(/usr/bin/realpath -m "$path")" == "$root/"* ]] || error "Test path escapes root"
  done
  [ -x "$host" ] && [ -r "$shared/source" ] || error "Test package not installed below test root"
fi


if [ "${1:-}" = "--selftest" ]; then
  exec "${host}" --vk-selftest "${2:-60}"
fi
if [ "${1:-}" = "--list" ]; then
  for f in "${shared}"/profiles/*.profile.bin; do
    [ -f "$f" ] && basename "$f" .profile.bin
  done
  exit 0
fi

[ "$#" -gt 0 ] || error "Pass an NSP, XCI, NSZ, XCZ or NUP."
if [ -d "$1" ]; then
  pack_override="$(realpath "$1")"
  rom="${2:-}"
else
  rom="$1"
  pack_override=
fi
[ -f "${rom}" ] || error "Game file not found: ${rom}"
rom="$(realpath "${rom}")"
GAME="$(basename "${rom}")"
PLATFORM="$(basename "${2:-switch}")"
[ -n "${pack_override}" ] && PLATFORM=switch
if [ -z "${ROCKNIX_PEANUTS_EXPERIMENTAL+x}" ] && type get_setting >/dev/null 2>&1; then
  export ROCKNIX_PEANUTS_EXPERIMENTAL="$(get_setting peanuts_experimental_games "${PLATFORM}" "${GAME}")"
fi
mkdir -p "${config}" "${data_root}/logs" || exit 2
result="$(mktemp "${data_root}/.launch.XXXXXX")" || exit 2
trap 'rm -f "$result"' EXIT
prepare_log="${data_root}/logs/prepare-$(date +%Y%m%d-%H%M%S)-$$.log"
echo "Peanuts Native: prepare/check pack; log ${prepare_log}"
if ! PYTHONPATH="${shared}/prepare/python" PYTHONDONTWRITEBYTECODE=1 \
  python3 -u "${shared}/prepare_peanuts.py" "${rom}" "${result}" "${pack_override}" > "${prepare_log}" 2>&1; then
  tail -n 15 "${prepare_log}" >&2
  error "Preparation failed: ${prepare_log}"
fi
mapfile -d '' -t launch < "${result}"
rm -f "${result}"
trap - EXIT
[ "${#launch[@]}" -ge 5 ] || error "Invalid preparation result"
id="${launch[0]}"
pack="${launch[2]}"
if [ -n "${ROCKNIX_PEANUTS_TEST_ROOT:-}" ]; then
  [[ "$(/usr/bin/realpath -m "$pack")" == "$root/"* ]] || error "Test pack escapes root"
fi
profile="${shared}/profiles/${id}.profile.bin"
seed="${shared}/profiles/${id}.seed"
game_profile="${shared}/prepare/tools/games/${id}/game.tsv"
if [ -f "${pack}/rocknix-provisional" ]; then
  [ "${ROCKNIX_PEANUTS_EXPERIMENTAL:-0}" = "1" ] || error "Experimental mode is disabled"
  profile="${pack}/profile.bin"
  seed="${pack}/profile.seed"
  game_profile="${pack}/game.tsv"
  key="$(basename "$(dirname "$(dirname "${pack}")")")"
  [[ "${key}" =~ ^[0-9a-f]{64}$ ]] || error "Invalid experimental pack path"
  capture_cache="${data_root}/experimental-packs/${key}"
  [ "${pack}" = "${capture_cache}/${id}-work/android-pack" ] || error "Invalid experimental pack location"
  data="${data_root}/experimental-saves/${id}/${key}"
  echo "Peanuts Native: experimental profile, isolated save and logs"
else
  [ -s "${profile}" ] || error "No supported profile for ${id}"
  if [ -s "${pack}/profile.bin" ]; then profile="${pack}/profile.bin"; fi
  data="${data_root}/${id}"
fi
[ -s "${profile}" ] || error "Missing runtime profile for ${id}"
if [ -n "${ROCKNIX_PEANUTS_TEST_ROOT:-}" ]; then
  for path in "$data" "$data"/{save,temp,root,aoc,home,tmp,logs}; do
    [[ "$(/usr/bin/realpath -m "$path")" == "$root/"* ]] || error "Test data path escapes root"
  done
fi
mkdir -p "${data}"/{save,temp,root,aoc,home,tmp,logs} || exit 2

# Read NAME=VALUE only; never source arbitrary shell code from settings.
loadenv() {
  [ -r "$1" ] || return 0
  local line key val
  while IFS= read -r line || [ -n "${line}" ]; do
    [[ "${line}" == *=* ]] || continue
    key="${line%%=*}"
    val="${line#*=}"
    val="${val%$'\r'}"
    [[ "${key}" =~ ^(DM_|NX_|SDL_)[A-Za-z0-9_]+$ ]] || continue
    [[ -v "${key}" ]] || export "${key}=${val}"
  done < "$1"
}
loadenv "${config}/${id}.env"
loadenv "${config}/settings.env"
unset DM_ROCKNIX_NVN_CAPTURE
if [ -f "${pack}/rocknix-provisional" ]; then
  exec 8>"${capture_cache}/.prepare.lock"
  flock -sn 8 || error "Experimental pack is being prepared"
  [ -f "${capture_cache}/ready.json" ] || error "Experimental pack is incomplete; launch again"
  mkdir -p "${capture_cache}/glslc_capture" "${capture_cache}/nvn_shdump" || exit 2
  export DM_GLSLC_CAPTURE="${capture_cache}/glslc_capture"
  if grep -Fxq $'rocknix_capture_only\tglslc' "${pack}/pack.tsv"; then
    echo "Peanuts Native: capture-only GLSLC run (no shader library); exit and relaunch after capture."
  fi
  # Capture at ProgramSetShaders, while control/code are readable. The old
  # debug dumper retains every control section forever; do not enable it here.
  if [ "${DM_NVN_SHDUMP:-1}" != "0" ]; then
    export DM_ROCKNIX_NVN_CAPTURE="${capture_cache}/nvn_shdump"
  fi
  unset DM_NVN_SHDUMP
fi
unset DM_GUEST_VULKAN
guest_build="$(awk -F '\t' '$1 == "guest_vulkan" {print $2}' "${game_profile}")" || error "Cannot read game profile for ${id}"
if [ -n "${guest_build}" ]; then
  [[ "${guest_build}" =~ ^[0-9a-f]{32}$ ]] || error "Invalid guest Vulkan build for ${id}"
  awk -F '\t' -v build="${guest_build}" '
    $1 == "build" && $2 ~ /^main=/ { count++; match_build = ($2 == "main=" build) }
    $1 == "mod_build" && $2 ~ /^main=/ { modified = 1 }
    END { exit !(count == 1 && match_build && !modified) }
  ' "${pack}/pack.tsv" || error "Pack is not for the registered guest Vulkan build"
  export DM_GUEST_VULKAN="${id}"
fi
export DM_LANG="${DM_LANG:-ko}"
export DM_PROFILE_PATH="${profile}"
export DM_PROFILE_SEED="${seed}"
export DM_FONT_DIR="${shared}/fonts"
export DM_ROMFS="${launch[3]}"
if [ -n "${launch[4]}" ]; then export DM_NX_KEYS="${launch[4]}"; fi
export DM_SAVE="${data}/save" DM_TEMP="${data}/temp" DM_ROOT="${data}/root" DM_AOC_DIR="${data}/aoc" TMPDIR="${data}/tmp"
export HOME="${data}/home"
if [ -r /usr/share/turnip/turnip-env.sh ]; then
  . /usr/share/turnip/turnip-env.sh
  rocknix_turnip_apply peanuts-native "$(get_setting turnip_driver "${PLATFORM}" "${GAME}")"
fi

exec 9>"${data}/.running"
flock -n 9 || error "Game is already running."
find "${data}/aoc" -maxdepth 1 -type l \( -name '*.nup' -o -name '*.nsp' \) -delete
for ((i=5; i+1<${#launch[@]}; i+=2)); do
  [[ "${launch[i]}" =~ ^[0-9]+\.(nup|nsp)$ ]] || error "Invalid DLC index"
  ln -sfn "${launch[i+1]}" "${data}/aoc/${launch[i]}"
done
if [ -z "${ROCKNIX_PEANUTS_TEST_ROOT:-}" ] && type set_kill >/dev/null 2>&1; then set_kill set "-9 nxhost_peanuts"; fi
cd "${pack}" || exit 2
log="${data}/logs/$(date +%Y%m%d-%H%M%S).log"
echo "Peanuts Native: ${id}, log ${log}"
exec "${host}" "${pack}" > "${log}" 2>&1
