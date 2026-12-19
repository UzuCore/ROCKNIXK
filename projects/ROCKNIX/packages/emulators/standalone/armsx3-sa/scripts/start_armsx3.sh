#!/bin/bash

# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2022-present JELOS (https://github.com/JustEnoughLinuxOS)

. /etc/profile

# Keep ARMSX3 settings and JIT/shader caches separate from RPCS3 while sharing
# the PS3 firmware and virtual HDD data below.
ARMSX3_XDG_CONFIG_HOME="/storage/.config/armsx3"
ARMSX3_XDG_CACHE_HOME="/storage/.cache/armsx3"
ARMSX3_CONFIG_ROOT="${ARMSX3_XDG_CONFIG_HOME}/rpcs3"
export XDG_CONFIG_HOME="${ARMSX3_XDG_CONFIG_HOME}"
export XDG_CACHE_HOME="${ARMSX3_XDG_CACHE_HOME}"

mkdir -p "${ARMSX3_CONFIG_ROOT}" "${ARMSX3_XDG_CACHE_HOME}"
if [ ! -f "${ARMSX3_CONFIG_ROOT}/config.yml" ] && [ -d "/usr/config/armsx3" ]; then
  cp -r "/usr/config/armsx3/." "${ARMSX3_CONFIG_ROOT}/"
fi

# Share firmware, installed PSN content, saves and trophy data with RPCS3.
# Per-game configs and caches intentionally stay separate for clean A/B testing.
FOLDER_LINKS=("dev_flash" "dev_hdd0" "dev_hdd1")
for FOLDER_LINK in "${FOLDER_LINKS[@]}"; do
  TARGET_FOLDER="/storage/roms/bios/rpcs3/$FOLDER_LINK"
  SOURCE_FOLDER="${ARMSX3_CONFIG_ROOT}/$FOLDER_LINK"

  # Create the target folder if it doesn't exist
  if [ ! -d "$TARGET_FOLDER" ]; then
      mkdir -p "$TARGET_FOLDER"
  fi

  # Remove existing source folder
  rm -rf "$SOURCE_FOLDER"

  # Create symbolic link
  ln -sf "$TARGET_FOLDER" "$SOURCE_FOLDER"
done

#Emulation Station Features
GAME=$(echo "${1}"| sed "s#^/.*/##")
PLATFORM=$(echo "${2}"| sed "s#^/.*/##")
ASPECT=$(get_setting aspect_ratio "${PLATFORM}" "${GAME}")
ATEXTURE=$(get_setting async_texture_streaming "${PLATFORM}" "${GAME}")
FLIMIT=$(get_setting frame_limit "${PLATFORM}" "${GAME}")
GRENDERER=$(get_setting graphics_backend "${PLATFORM}" "${GAME}")
IPS3RES=$(get_setting internal_ps3_resolution "${PLATFORM}" "${GAME}")
IRES_SCALE=$(get_setting internal_resolution_scale "${PLATFORM}" "${GAME}")
MULTIRSX=$(get_setting multithreaded_rsx "${PLATFORM}" "${GAME}")
PERFOVERLAY=$(get_setting performance_overlay "${PLATFORM}" "${GAME}")
SPREC=$(get_setting shader_precision "${PLATFORM}" "${GAME}")
SPUXFLOAT=$(get_setting spu_xfloat_accuracy "${PLATFORM}" "${GAME}")
VSYNC=$(get_setting vsync "${PLATFORM}" "${GAME}")
WCOLORB=$(get_setting write_color_buffers "${PLATFORM}" "${GAME}")
ZCULLA=$(get_setting zcull_accuracy "${PLATFORM}" "${GAME}")
SUI=$(get_setting start_ui "${PLATFORM}" "${GAME}")
CONFIG_YML="${ARMSX3_CONFIG_ROOT}/config.yml"

# Aspect Ratio. Leave RPCS3's current value untouched when ES has no override.
case "${ASPECT}" in
  4x3)
    sed -i "s#Aspect ratio:.*\$#Aspect ratio: 4:3#g" "${CONFIG_YML}"
    ;;
  16x9)
    sed -i "s#Aspect ratio:.*\$#Aspect ratio: 16:9#g" "${CONFIG_YML}"
    ;;
esac

# Asynchronous Texture Streaming
case "${ATEXTURE}" in
  true)
    sed -i "s#Asynchronous Texture Streaming 2:.*\$#Asynchronous Texture Streaming 2: true#g" "${CONFIG_YML}"
    ;;
  false)
    sed -i "s#Asynchronous Texture Streaming 2:.*\$#Asynchronous Texture Streaming 2: false#g" "${CONFIG_YML}"
    ;;
esac

# Graphics Backend
case "${GRENDERER}" in
  vulkan)
    sed -i '/Video:/ {n; s/Renderer: .*/Renderer: Vulkan/}' "${CONFIG_YML}"
    ;;
  opengl)
    sed -i '/Video:/ {n; s/Renderer: .*/Renderer: OpenGL/}' "${CONFIG_YML}"
    ;;
esac

# Frame Limit
case "${FLIMIT}" in
  30|60)
    sed -i "s#Frame limit:.*\$#Frame limit: ${FLIMIT}#g" "${CONFIG_YML}"
    ;;
  auto)
    sed -i "s#Frame limit:.*\$#Frame limit: Auto#g" "${CONFIG_YML}"
    ;;
esac

# Internal Resolution
case "${IPS3RES}" in
  480)
    sed -i "s#Resolution:.*\$#Resolution: 720x480#g" "${CONFIG_YML}"
    ;;
  576)
    sed -i "s#Resolution:.*\$#Resolution: 720x576#g" "${CONFIG_YML}"
    ;;
  720)
    sed -i "s#Resolution:.*\$#Resolution: 1280x720#g" "${CONFIG_YML}"
    ;;
  1080)
    sed -i "s#Resolution:.*\$#Resolution: 1920x1080#g" "${CONFIG_YML}"
    ;;
  native)
    sed -i "s#Resolution:.*\$#Resolution: $(fbwidth)x$(fbheight)#g" "${CONFIG_YML}"
    ;;
esac

# Internal Resolution Scale
case "${IRES_SCALE}" in
  25|50|75|100)
    sed -i "s#Resolution Scale:.*\$#Resolution Scale: ${IRES_SCALE}#g" "${CONFIG_YML}"
    ;;
esac

# Multithreaded RSX
case "${MULTIRSX}" in
  true|false)
    sed -i "s#Multithreaded RSX:.*\$#Multithreaded RSX: ${MULTIRSX}#g" "${CONFIG_YML}"
    ;;
esac

# Shader Precision
case "${SPREC}" in
  low)
    sed -i "s#Shader Precision:.*\$#Shader Precision: Low#g" "${CONFIG_YML}"
    ;;
  high)
    sed -i "s#Shader Precision:.*\$#Shader Precision: High#g" "${CONFIG_YML}"
    ;;
  ultra)
    sed -i "s#Shader Precision:.*\$#Shader Precision: Ultra#g" "${CONFIG_YML}"
    ;;
esac

# SPU XFloat Accuracy
case "${SPUXFLOAT}" in
  approximate)
    sed -i "s#XFloat Accuracy:.*\$#XFloat Accuracy: Approximate#g" "${CONFIG_YML}"
    ;;
  accurate)
    sed -i "s#XFloat Accuracy:.*\$#XFloat Accuracy: Accurate#g" "${CONFIG_YML}"
    ;;
  relaxed)
    sed -i "s#XFloat Accuracy:.*\$#XFloat Accuracy: Relaxed#g" "${CONFIG_YML}"
    ;;
esac

# Write Color Buffers
case "${WCOLORB}" in
  true|false)
    sed -i "s#Write Color Buffers:.*\$#Write Color Buffers: ${WCOLORB}#g" "${CONFIG_YML}"
    ;;
esac

# VSync
case "${VSYNC}" in
  true|false)
    sed -i "s#VSync:.*\$#VSync: ${VSYNC}#g" "${CONFIG_YML}"
    ;;
esac

# ZCULL Accuracy
case "${ZCULLA}" in
  precise)
    sed -i "s#Relaxed ZCULL Sync:.*\$#Relaxed ZCULL Sync: false#g" "${CONFIG_YML}"
    sed -i "s#Accurate ZCULL stats:.*\$#Accurate ZCULL stats: true#g" "${CONFIG_YML}"
    ;;
  approximate)
    sed -i "s#Relaxed ZCULL Sync:.*\$#Relaxed ZCULL Sync: false#g" "${CONFIG_YML}"
    sed -i "s#Accurate ZCULL stats:.*\$#Accurate ZCULL stats: false#g" "${CONFIG_YML}"
    ;;
  relaxed)
    sed -i "s#Relaxed ZCULL Sync:.*\$#Relaxed ZCULL Sync: true#g" "${CONFIG_YML}"
    sed -i "s#Accurate ZCULL stats:.*\$#Accurate ZCULL stats: false#g" "${CONFIG_YML}"
    ;;
esac

# Performance Overlay
case "${PERFOVERLAY}" in
  true|false)
    sed -i "/Performance Overlay:/ {n; s/Enabled: .*/Enabled: ${PERFOVERLAY}/}" "${CONFIG_YML}"
    ;;
esac

#Set the cores to use
CORES=$(get_setting "cores" "${PLATFORM}" "${GAME}")
if [ "${CORES}" = "little" ]
then
  EMUPERF="${SLOW_CORES}"
elif [ "${CORES}" = "big" ]
then
  EMUPERF="${FAST_CORES}"
else
  ### All..
  unset EMUPERF
fi

#Check if its a PSN game
GAME_PATH=""
PSNID=""
if [[ "${1}" == *.psn ]]; then
  # Hardcoded now for testing
  read -r PSNID < "${1}"
  GAME_PATH="${ARMSX3_CONFIG_ROOT}/dev_hdd0/game/${PSNID}/USRDIR/EBOOT.BIN"
elif [[ "${1}" == *.m3u ]]; then
  #check if path is M3U
  read -r M3UPATH < "${1}"
  echo ${M3UPATH}
  GAME_PATH="/roms/ps3/${M3UPATH}"
else
  GAME_PATH="${1}"
fi

#Log Settings
cat <<EOF >/var/log/armsx3-sa.log
GAME: ${GAME}
PLATFORM: ${PLATFORM}
ASPECT RATIO: ${ASPECT}
GPU BACKEND: ${GRENDERER}
INTERNAL RESOLUTION: ${IPS3RES}
INTERNAL RESOLUTION SCALE: ${IRES_SCALE}
MULTITHREADED RSX: ${MULTIRSX}
PERFORMANCE OVERLAY: ${PERFOVERLAY}
SHADER PRECISION: ${SPREC}
SPU XFLOAT ACCURACY: ${SPUXFLOAT}
WRITE COLOR BUFFERS: ${WCOLORB}
ZCULL ACCURACY: ${ZCULLA}
ASYNC TEXTURE STREAMING: ${ATEXTURE}
VSYNC: ${VSYNC}
SHOW UI: ${SUI}
CONFIG_YML: ${CONFIG_YML}
EOF

if [ -r /usr/share/turnip/turnip-env.sh ]; then
  . /usr/share/turnip/turnip-env.sh
  rocknix_turnip_apply armsx3 "$(get_setting turnip_driver "${PLATFORM}" "${GAME}")"
fi

# Configure the native Vulkan LSFG path independently of RPCS3.
armsx3_configure_lsfg() {
  local config="$1" dll="$2" mode="$3" flow="$4" rate="$5" performance="$6"
  local state renderer zerofg tmp
  case "$mode" in x2|x3|x4) ;; *) mode=Off ;; esac
  case "$flow" in 25|30|50|75|100) ;; *) flow=100 ;; esac
  case "$rate" in 0|60|90|120) ;; *) rate=0 ;; esac
  case "$performance" in false) ;; *) performance=true ;; esac
  [ -f "$config" ] || return 1
  if [ "$mode" != Off ]; then
    state=$(awk '
      /^[^[:space:]#]/ { video=($0 ~ /^Video:[[:space:]]*(#.*)?$/) }
      video && /^  (Renderer|ZeroFG Frame Generation):/ {
        key=substr($0,3,index($0,":")-3)
        val=substr($0,index($0,":")+1)
        sub(/[[:space:]]*#.*/,"",val)
        gsub(/^[[:space:]]+|[[:space:]]+$/,"",val)
        gsub(/"/,"",val)
        values[key]=val
      }
      END { print values["Renderer"] "|" values["ZeroFG Frame Generation"] }
    ' "$config") || return 1
    renderer=${state%%|*}
    zerofg=${state#*|}
    if [ "$renderer" != Vulkan ]; then
      echo "ARMSX3 LSFG: select Vulkan in ES" >&2
      mode=Off
    elif [ -n "$zerofg" ] && [ "$zerofg" != Off ]; then
      echo "ARMSX3 LSFG: disable ZeroFG first; only one frame generator can run" >&2
      mode=Off
    elif [ ! -f "$dll" ] || [ ! -r "$dll" ] || [ ! -s "$dll" ]; then
      echo "ARMSX3 LSFG: missing or unreadable $dll" >&2
      mode=Off
    fi
  fi
  tmp=$(mktemp "${config}.lsfg.XXXXXX") || return 1
  if ! cp -p -- "$config" "$tmp" || ! awk -v mode="$mode" -v dll="$dll" \
      -v flow="$flow" -v rate="$rate" -v performance="$performance" '
      BEGIN {
        key[1]="Frame Generation"; vals[key[1]]=mode; count=1
        if (mode!="Off") {
          key[2]="Frame Generation Lossless Path"; vals[key[2]]="\"" dll "\""
          key[3]="Frame Generation Flow Scale"; vals[key[3]]=flow
          key[4]="Frame Generation Target Rate"; vals[key[4]]=rate
          key[5]="Frame Generation Performance Mode"; vals[key[5]]=performance
          count=5
        }
      }
      function finish( i,k) {
        for(i=1;i<=count;i++) { k=key[i]; if(!seen[k]) print "  " k ": " vals[k] }
      }
      /^[^[:space:]#]/ {
        if (video) finish()
        video=($0 ~ /^Video:[[:space:]]*(#.*)?$/)
        if(video) found=1
      }
      video && /^  [^[:space:]#].*:/ {
        k=substr($0,3,index($0,":")-3)
        if(k in vals) {
          if(!seen[k]++) print "  " k ": " vals[k]
          next
        }
      }
      { print }
      END { if(!found) exit 1; if(video) finish() }
    ' "$config" >"$tmp"; then
    rm -f -- "$tmp"
    return 1
  fi
  if cmp -s "$tmp" "$config"; then
    rm -f -- "$tmp"
  elif ! mv -f -- "$tmp" "$config"; then
    rm -f -- "$tmp"
    return 1
  fi
  if [ "$mode" != Off ]; then
    export DISABLE_LSFGVK=1
    unset LSFGVK_ENV LSFGVK_DLL_PATH LSFGVK_MULTIPLIER LSFGVK_FLOW_SCALE LSFGVK_PERFORMANCE_MODE LSFGVK_PACING
  fi
}

if ! armsx3_configure_lsfg "${CONFIG_YML}" /storage/roms/bios/Lossless.dll \
    "$(get_setting lsfg_mode "${PLATFORM}" "${GAME}")" \
    "$(get_setting lsfg_flow_scale "${PLATFORM}" "${GAME}")" \
    "$(get_setting lsfg_target_rate "${PLATFORM}" "${GAME}")" \
    "$(get_setting lsfg_performance_mode "${PLATFORM}" "${GAME}")"; then
  echo "ARMSX3: could not write LSFG settings" >&2
fi

# Run ARMSX3
if [ "$SUI" = "true" ]; then
  export QT_QPA_PLATFORM=wayland
  set_kill set "-9 armsx3-sa"
  ${EMUPERF} /usr/bin/armsx3-sa
else
  export QT_QPA_PLATFORM=xcb
  set_kill set "-9 armsx3-sa"
  ${EMUPERF} /usr/bin/armsx3-sa --no-gui "$GAME_PATH"
fi
