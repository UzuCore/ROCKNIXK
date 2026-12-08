# SPDX-License-Identifier: GPL-2.0-or-later

PKG_NAME="rocknix-turnip-selector"
PKG_VERSION="1"
PKG_LICENSE="GPL-2.0-or-later"
PKG_URL=""
PKG_DEPENDS_TARGET="toolchain"
PKG_LONGDESC="Per-emulator Vulkan ICD selector for stock, ROCKNIX, Elite and ARMSX2 Turnip"
PKG_TOOLCHAIN="manual"

makeinstall_target() {
  install -Dm755 "${PKG_BUILD}/bin/turnip-select" "${INSTALL}/usr/bin/turnip-select"
  install -Dm644 "${PKG_BUILD}/share/turnip-env.sh" "${INSTALL}/usr/share/turnip/turnip-env.sh"
}
