# SPDX-License-Identifier: GPL-3.0-or-later

PKG_NAME="banananative-sa"
PKG_VERSION="3b3805f29b14a73b9a6439ebe146bc70f9886d0b" # r0.4.0-preview
PKG_LICENSE="GPL-3.0-or-later"
PKG_SITE="https://git.eden-emu.dev/Wick3dPhant0m/BananaNative"
PKG_URL="${PKG_SITE}.git"
PKG_GIT_CLONE_BRANCH="android"
PKG_DEPENDS_TARGET="toolchain llvm:host shaderc:host Python3:host SDL3 libxcb zlib vulkan-loader curl"
PKG_LONGDESC="Experimental native aarch64 Linux host for prepared Banana Native Switch 2 games"
PKG_TOOLCHAIN="manual"

# One native host per title ID. Override with a space-separated list if needed.
BANANANATIVE_GAME_IDS="${BANANANATIVE_GAME_IDS:-0400C3F00006E000 040074A01BF12000 0400486024DEC000}"

banana_catalog_ids() {
  local catalog
  catalog="$(sed -n 's/^nxGames=//p' "${PKG_BUILD}/android/app/gradle.properties")" || return 1
  [[ "${catalog}" =~ ^[0-9A-F]{16}(,[0-9A-F]{16})*$ ]] || return 1
  printf '%s\n' "${catalog}"
}

make_target() {
  local game build_dir clang_flags catalog
  local -a profiles game_args
  if [ "${BANANANATIVE_UNIVERSAL:-1}" = 1 ]; then
    catalog="$(banana_catalog_ids)" || return 1
    profiles=(catalog)
  else
    read -ra profiles <<< "${BANANANATIVE_GAME_IDS}"
  fi
  clang_flags="$(printf '%s\n' "${CFLAGS}" | sed -E 's/(^|[[:space:]])-mabi=lp64([[:space:]]|$)/ /g')"
  for game in "${profiles[@]}"; do
    if [ "${game}" = catalog ]; then
      game_args=(-DNX_GAMES="${catalog}" -DGAME=)
    elif [[ ! "${game}" =~ ^[0-9A-F]{16}$ ]] || [ ! -f "${PKG_BUILD}/dm/games/${game}/game.tsv" ]; then
      echo "Invalid or missing Banana Native game profile: ${game}" >&2
      return 1
    else
      game_args=(-DGAME="${game}" -DNX_GAMES=)
    fi

    build_dir="${PKG_BUILD}/.${TARGET_NAME}-${game}"
    cmake -G Ninja \
      -S "${PKG_BUILD}/linux/host" \
      -B "${build_dir}" \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_SYSTEM_NAME=Linux \
      -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
      -DCMAKE_SYSROOT="${SYSROOT_PREFIX}" \
      -DCMAKE_FIND_ROOT_PATH="${SYSROOT_PREFIX}" \
      -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER \
      -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY \
      -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY \
      -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY \
      -DCMAKE_C_COMPILER="${TOOLCHAIN}/bin/clang" \
      -DCMAKE_C_COMPILER_TARGET=aarch64-rocknix-linux-gnu \
      -DCMAKE_ASM_COMPILER="${TOOLCHAIN}/bin/clang" \
      -DCMAKE_ASM_COMPILER_TARGET=aarch64-rocknix-linux-gnu \
      -DCMAKE_AR="${TOOLCHAIN}/bin/llvm-ar" \
      -DCMAKE_RANLIB="${TOOLCHAIN}/bin/llvm-ranlib" \
      -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld" \
      -DCMAKE_C_FLAGS="${clang_flags}" \
      -DCMAKE_ASM_FLAGS="${clang_flags}" \
      -DNX_SYSROOT="${SYSROOT_PREFIX}/usr" \
      -DNX_LSFG=ON \
      "${game_args[@]}" || return 1

    ninja -C "${build_dir}" -j"${CONCURRENCY_MAKE_LEVEL:-4}" || return 1
  done
}

makeinstall_target() {
  local game chain abi host_dir
  local -a host_names=()
  host_dir="${BUILD}/banananative-hosts/${PKG_VERSION}"
  mkdir -p "${host_dir}" "${INSTALL}/usr/share/banananative"
  if [ "${BANANANATIVE_UNIVERSAL:-1}" = 1 ]; then
    local catalog catalog_dir
    catalog="$(banana_catalog_ids)" || return 1
    catalog_dir="${INSTALL}/usr/share/banananative/universal/${PKG_VERSION}"
    install -Dm755 "${PKG_BUILD}/.${TARGET_NAME}-catalog/nxhost" "${catalog_dir}/nxhost" || return 1
    "${TOOLCHAIN}/bin/llvm-strip" --strip-all "${catalog_dir}/nxhost" || return 1
    for game in ${catalog//,/ }; do
      ln -sfn nxhost "${catalog_dir}/nxhost_${game}" || return 1
    done
  else
    for game in ${BANANANATIVE_GAME_IDS}; do
      install -Dm755 "${PKG_BUILD}/.${TARGET_NAME}-${game}/nxhost_${game}" \
        "${host_dir}/nxhost_${game}" || return 1
      "${TOOLCHAIN}/bin/llvm-strip" --strip-all "${host_dir}/nxhost_${game}" || return 1
      host_names+=("nxhost_${game}")
      # Bundle only Mario Kart World. Other hosts remain release/download artifacts.
      if [ "${game}" = 0400C3F00006E000 ]; then
        install -Dm755 "${host_dir}/nxhost_${game}" \
          "${INSTALL}/usr/share/banananative/hosts/${PKG_VERSION}/nxhost_${game}" || return 1
      fi
    done
    [ "${#host_names[@]}" -gt 0 ] || return 1
    (cd "${host_dir}" && sha256sum "${host_names[@]}" > SHA256SUMS) || return 1
    # Optional HTTPS base; an explicit user override remains possible.
    case "${BANANANATIVE_HOSTS_URL:-}" in
      "") ;;
      https://*) printf '%s\n' "${BANANANATIVE_HOSTS_URL}" > "${INSTALL}/usr/share/banananative/hosts.url" ;;
      *) echo "BANANANATIVE_HOSTS_URL must be an HTTPS release download base" >&2; return 1 ;;
    esac
    install -Dm644 "${host_dir}/SHA256SUMS" "${INSTALL}/usr/share/banananative/hosts.sha256"
  fi
  install -Dm644 "${PKG_BUILD}/LICENSE" "${INSTALL}/usr/share/banananative/LICENSE"
  install -Dm644 "${PKG_BUILD}/dm/gfx/vk_android/lsfg/LICENSE.md" "${INSTALL}/usr/share/banananative/LICENSE-LSFG.md" || return 1
  install -Dm644 "${PKG_BUILD}/dm/gfx/vk_android/lsfg/COPYING" "${INSTALL}/usr/share/banananative/COPYING-LSFG" || return 1

  install -Dm755 "${PKG_DIR}/scripts/start_banananative.sh" "${INSTALL}/usr/bin/start_banananative.sh"
  install -Dm755 "${PKG_DIR}/scripts/install_banananative_host.sh" "${INSTALL}/usr/bin/install_banananative_host.sh"
  install -Dm755 "${PKG_BUILD}/linux/appimage/AppRun" "${INSTALL}/usr/share/banananative/AppRun"
  install -Dm644 "${PKG_BUILD}/linux/appimage/launcher.py" "${INSTALL}/usr/share/banananative/launcher.py"
  install -Dm644 "${PKG_BUILD}/linux/appimage/steam_shortcut.py" "${INSTALL}/usr/share/banananative/steam_shortcut.py"
  install -Dm644 "${PKG_BUILD}/dm/gfx/vk_android/vka_known_transitions.tsv" \
    "${INSTALL}/usr/share/banananative/known_transitions.tsv"
  install -Dm644 "${PKG_BUILD}/dm/third_party/fonts/NotoSans-Regular-subset.ttf" \
    "${INSTALL}/usr/share/banananative/fonts/standard.ttf"
  install -Dm644 "${PKG_BUILD}/dm/third_party/fonts/OFL.txt" \
    "${INSTALL}/usr/share/banananative/fonts/OFL.txt"

  if python3 -c 'import fontTools' >/dev/null 2>&1; then
    python3 "${PKG_BUILD}/dm/tools/make_ext_font.py" \
      "${INSTALL}/usr/share/banananative/fonts/nintendo_ext.ttf" \
      "${PKG_BUILD}/dm/third_party/fonts/NotoSans-Regular-subset.ttf" || \
      echo "Banana Native: button icon font generation failed." >&2
  else
    echo "Banana Native: fontTools missing on build host; button icons will be unavailable." >&2
  fi

  chain="$(sed -n 's/^#define DMSH_VK_CHAIN "\([0-9a-f]*\)".*/\1/p' "${PKG_BUILD}/dm/gfx/nvn/dmsh_chain_vk.h")"
  abi="$(sed -n 's/^#define DMSH_VK_ABI "\([0-9a-f]*\)".*/\1/p' "${PKG_BUILD}/dm/gfx/nvn/dmsh_chain_vk.h")"
  printf 'commit %s\nurl %s\nversion %s\nchain %s\nabi %s\n' \
    "${PKG_VERSION}" "${PKG_SITE}" "${PKG_VERSION:0:12}" "${chain}" "${abi}" > "${INSTALL}/usr/share/banananative/source"
}
