# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2024-present ROCKNIX (https://github.com/ROCKNIX)

PKG_NAME="eden-sa"
PKG_VERSION="8aeb5cdd3d727b3040d5da1f230b005f35a3c577" # 261217
PKG_SHA256="3e67d6a42ee23dbb8fb96115853921e930be126de1a4ce551ea8689ab8368a10"
PKG_LICENSE="GPLv2"
PKG_DEPENDS_TARGET="toolchain llvm:host SDL3 boost libevdev libdrm ffmpeg zlib zstd opus alsa-lib qt6 libfmt"
PKG_LONGDESC="Eden is a high-performance and easy-to-use emulator, tailored for enthusiasts and developers alike."
PKG_SITE="https://github.com/eden-emulator/mirror"
PKG_URL="${PKG_SITE}/archive/${PKG_VERSION}.tar.gz"
PKG_TOOLCHAIN="manual"

if [ ! "${OPENGL}" = "no" ]; then
  PKG_DEPENDS_TARGET+=" ${OPENGL} glu libglvnd"
fi

if [ "${OPENGLES_SUPPORT}" = yes ]; then
  PKG_DEPENDS_TARGET+=" ${OPENGLES}"
fi

if [ "${VULKAN_SUPPORT}" = "yes" ]; then
  PKG_DEPENDS_TARGET+=" vulkan-loader vulkan-headers"
fi

EDEN_LLVM_BIN="${TOOLCHAIN}/bin"

PGO_URL="https://github.com/Eden-CI/PGO/releases/download/v020525/eden.profdata"

make_target() {
  # This archive has no .git; don't inherit the enclosing ROCKNIX revision.
  printf '%s\n' "${PKG_VERSION}" > "${PKG_BUILD}/GIT-COMMIT" || return 1
  printf '%s\n' 'master' > "${PKG_BUILD}/GIT-REFSPEC" || return 1
  printf '%s\n' 'master' > "${PKG_BUILD}/GIT-TAG" || return 1

  local PGO_FILE="${PKG_BUILD}/eden.profdata"

  if [ ! -f "$PGO_FILE" ]; then
    echo "Downloading PGO profile data..."
    curl -L --max-time 300 --retry 3 "$PGO_URL" -o "$PGO_FILE" || {
      echo "Warning: PGO download failed, building without PGO"
      PGO_FILE=""
    }
  fi

  local PGO_FLAGS=""
  if [ -f "$PGO_FILE" ]; then
    PGO_FLAGS="-fprofile-use=${PGO_FILE} -Wno-backend-plugin -Wno-profile-instr-unprofiled -Wno-profile-instr-out-of-date"
  fi

  local CPU_FLAGS=""
  local BUILD_PRESET="generic"
  case "${DEVICE}" in
    SDM845)
      CPU_FLAGS="-march=armv8.2-a+crc+crypto -mtune=cortex-a75"
      BUILD_PRESET="custom"
      ;;
    SM8250)
      CPU_FLAGS="-march=armv8.2-a+crc+crypto -mtune=cortex-a77"
      ;;
    SM8550|SM8650|SM8750)
      CPU_FLAGS="-mcpu=cortex-a78 -mtune=cortex-a78"
      ;;
    *)
      if [ -n "${TARGET_CPU}" ] && [[ "${TARGET_CPU}" != *.* ]]; then
        CPU_FLAGS="-mcpu=${TARGET_CPU}${TARGET_CPU_FLAGS}"
      else
        CPU_FLAGS="-march=armv8-a -mtune=generic"
      fi
      ;;
  esac

  local OPT_FLAGS="-O3"
  local LTO_FLAGS="-flto=thin -fuse-ld=lld -Wl,--lto-O3"
  if [ "${DEVICE}" = SDM845 ]; then
    LTO_FLAGS="-fuse-ld=lld"
  fi
  local FLAGS_CLEAN="s/-mabi=lp64//g; s/-mcpu=[^ ]*//g; s/-march=[^ ]*//g; s/-mtune=[^ ]*//g"

  for _v in CFLAGS CXXFLAGS; do
    export ${_v}="$(echo ${!_v} | sed -e "$FLAGS_CLEAN") ${OPT_FLAGS} ${PGO_FLAGS} ${CPU_FLAGS} ${LTO_FLAGS}"
  done

  export LDFLAGS="$(echo ${LDFLAGS} | sed -e "$FLAGS_CLEAN" -e 's/-fuse-ld=bfd/-fuse-ld=lld/g') ${PGO_FLAGS} ${LTO_FLAGS}"

  export AR="${EDEN_LLVM_BIN}/llvm-ar"
  export RANLIB="${EDEN_LLVM_BIN}/llvm-ranlib"
  export NM="${EDEN_LLVM_BIN}/llvm-nm"
  export CC="${EDEN_LLVM_BIN}/clang"
  export CXX="${EDEN_LLVM_BIN}/clang++"
  export LD="${EDEN_LLVM_BIN}/ld.lld"

  mkdir -p "${PKG_BUILD}/.${TARGET_NAME}"
  cd "${PKG_BUILD}/.${TARGET_NAME}"

  local EDEN_C_FLAGS="${CPU_FLAGS} ${OPT_FLAGS}"
  local EDEN_CXX_FLAGS="${CPU_FLAGS} ${OPT_FLAGS}"
  if [ "${DEVICE}" = SDM845 ]; then
    EDEN_C_FLAGS="${CFLAGS}"
    EDEN_CXX_FLAGS="${CXXFLAGS}"
  fi

  local -a tgt_opts=(
    -G Ninja
    -S "${PKG_BUILD}"
    -B "${PKG_BUILD}/.${TARGET_NAME}"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_INSTALL_PREFIX=/usr

    -DCMAKE_SYSTEM_NAME=Linux
    -DCMAKE_SYSTEM_PROCESSOR=aarch64
    -DCMAKE_SYSROOT="${SYSROOT_PREFIX}"
    -DCMAKE_FIND_ROOT_PATH="${SYSROOT_PREFIX}"
    -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER
    -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY
    -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY
    -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY

    -DCMAKE_C_COMPILER="${EDEN_LLVM_BIN}/clang"
    -DCMAKE_C_COMPILER_TARGET=aarch64-rocknix-linux-gnu
    -DCMAKE_CXX_COMPILER="${EDEN_LLVM_BIN}/clang++"
    -DCMAKE_CXX_COMPILER_TARGET=aarch64-rocknix-linux-gnu
    -DCMAKE_ASM_COMPILER="${EDEN_LLVM_BIN}/clang"
    -DCMAKE_ASM_COMPILER_TARGET=aarch64-rocknix-linux-gnu
    -DCMAKE_C_FLAGS="${EDEN_C_FLAGS}"
    -DCMAKE_CXX_FLAGS="${EDEN_CXX_FLAGS}"

    -DCMAKE_LINKER="${EDEN_LLVM_BIN}/ld.lld"
    -DCMAKE_AR="${EDEN_LLVM_BIN}/llvm-ar"
    -DCMAKE_RANLIB="${EDEN_LLVM_BIN}/llvm-ranlib"
    -DCMAKE_NM="${EDEN_LLVM_BIN}/llvm-nm"

    -DYUZU_BUILD_PRESET="${BUILD_PRESET}"
    -DENABLE_QT_TRANSLATION=ON
    -DUSE_DISCORD_PRESENCE=OFF
    -DYUZU_USE_BUNDLED_SIRIT=ON
    -DYUZU_USE_BUNDLED_QT=OFF
    -DYUZU_USE_BUNDLED_SDL3=OFF
    -DYUZU_TESTS=OFF
    -DYUZU_USE_QT_MULTIMEDIA=OFF
    -DYUZU_USE_QT_WEB_ENGINE=OFF
    -DYUZU_ROOM=ON
    -DYUZU_ROOM_STANDALONE=OFF
    -DYUZU_CMD=OFF
    -DVulkanHeaders_FORCE_BUNDLED=ON
    -DENABLE_LTO=OFF
    -DENABLE_WERROR=OFF
    -DENABLE_LSFG=ON
    -DOpus_FORCE_SYSTEM=ON
  )

  cmake "${tgt_opts[@]}" || return 1

  if [ "${DEVICE}" = "SDM845" ]; then
    ninja -j${CONCURRENCY_MAKE_LEVEL:-6}
  else
    ninja -j$(nproc) || ninja
  fi
}

makeinstall_target() {
  mkdir -p ${INSTALL}/usr/bin
  cp ${PKG_BUILD}/.${TARGET_NAME}/bin/eden ${INSTALL}/usr/bin/ || return 1
  [ -d "${PKG_DIR}/scripts" ] && cp -rf ${PKG_DIR}/scripts/* ${INSTALL}/usr/bin/
  chmod 755 ${INSTALL}/usr/bin/*

  mkdir -p ${INSTALL}/usr/config/eden
  [ -d "${PKG_DIR}/config/${DEVICE}" ] && cp -rf ${PKG_DIR}/config/${DEVICE}/* ${INSTALL}/usr/config/eden/
}
