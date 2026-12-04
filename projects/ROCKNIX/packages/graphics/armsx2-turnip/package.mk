# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026-present ROCKNIX (https://github.com/ROCKNIX)

PKG_NAME="armsx2-turnip"
PKG_VERSION="axfl3-005"
PKG_SHA256="4553139ab48ecd98f632fda6b54c0865378ebc709b924de505c14ca14a2053cd"
PKG_LICENSE="MIT"
PKG_SITE="https://github.com/bmdhacks/armsx2-turnip"
PKG_URL="${PKG_SITE}/releases/download/${PKG_VERSION}/turnip-${PKG_VERSION}-aarch64.tar.gz"
PKG_SOURCE_DIR="turnip/${PKG_VERSION}"
PKG_DEPENDS_TARGET="toolchain"
PKG_LONGDESC="Prebuilt Mesa Turnip for Adreno 6xx/7xx/8xx with ARMSX2 fixes."
PKG_TOOLCHAIN="manual"
# Keep the release binary byte-identical, so its sha256 identifies it on device
PKG_BUILD_FLAGS="-strip"

# Keep the existing ICD path for ARMSX2 and expose it to the common selector.
TURNIP_DIR="/usr/share/armsx2-sa/turnip"

makeinstall_target() {
  mkdir -p "${INSTALL}${TURNIP_DIR}" "${INSTALL}/usr/share/turnip"
  cp -a "${PKG_BUILD}/libvulkan_freedreno.so" "${INSTALL}${TURNIP_DIR}" || return 1
  ln -sfn ../armsx2-sa/turnip "${INSTALL}/usr/share/turnip/armsx2" || return 1

  # The release's manifest names its /storage staging path; write one for ours.
  ICD_API_VERSION=$(sed -n 's/.*"api_version": *"\([^"]*\)".*/\1/p' ${PKG_BUILD}/freedreno_icd.aarch64.json)
  cat >${INSTALL}${TURNIP_DIR}/freedreno_icd.aarch64.json <<ICD
{
    "ICD": {
        "api_version": "${ICD_API_VERSION}",
        "library_arch": "64",
        "library_path": "${TURNIP_DIR}/libvulkan_freedreno.so"
    },
    "file_format_version": "1.0.1"
}
ICD
}
