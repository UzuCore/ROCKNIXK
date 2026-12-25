#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

set -e

id="${1:?Missing title ID}"
source_file=/usr/share/banananative/source
revision="$(awk '$1=="commit"{print $2; exit}' "${source_file}")"
[[ "${id}" =~ ^[0-9A-F]{16}$ && "${revision}" =~ ^[0-9a-f]{40}$ ]] || exit 2

config=/storage/.config/banananative
host_dir="${config}/hosts/${revision}"
name="nxhost_${id}"
mkdir -p "${host_dir}"
exec 9>"${host_dir}/.install.lock"
flock -x 9
local_dir="/storage/roms/bios/banananative/${revision}"
stage="$(mktemp -d "${host_dir}/.install.XXXXXX")"
trap 'rm -rf -- "${stage}"' EXIT
trap 'exit 1' HUP INT TERM

hash_from() {
  [ -f "$1" ] || return 1
  awk -v file="${name}" '$2==file && length($1)==64 && $1 !~ /[^0-9a-f]/ {print $1; exit}' "$1"
}

expected="$(hash_from /usr/share/banananative/hosts.sha256 || true)"
if [ -x "${host_dir}/${name}" ]; then
  if [ -z "${expected}" ] ||
     printf '%s  %s\n' "${expected}" "${host_dir}/${name}" | sha256sum -c - >/dev/null; then
    exit 0
  fi
fi
if [ -f "${local_dir}/${name}" ]; then
  [ -n "${expected}" ] || expected="$(hash_from "${local_dir}/SHA256SUMS" || true)"
  cp "${local_dir}/${name}" "${stage}/${name}"
else
  url_file="${config}/hosts.url"
  [ -r "${url_file}" ] || url_file=/usr/share/banananative/hosts.url
  if [ ! -r "${url_file}" ]; then
    echo "BananaNative: No host for ${id}; put ${name} in ${local_dir} or configure ${config}/hosts.url." >&2
    exit 2
  fi
  base="$(head -n 1 "${url_file}")"
  case "${base}" in https://*) ;; *) echo "BananaNative: hosts.url must be an HTTPS release download base." >&2; exit 2 ;; esac
  url="${base%/}/banananative-hosts-${revision}"
  [ -n "${expected}" ] || { echo "BananaNative: no image-pinned checksum for ${id} in release ${revision}." >&2; exit 2; }
  # The same upstream revision can produce different ROCKNIX binaries.
  # Distinct checksum-qualified assets let older images keep downloading their exact bytes.
  curl --fail --location --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 15 --max-time 180 -o "${stage}/${name}" "${url}/${name}-${expected}"
fi
[ -n "${expected}" ] || { echo "BananaNative: missing checksum for ${id}." >&2; exit 2; }
printf '%s  %s\n' "${expected}" "${stage}/${name}" | sha256sum -c -
chmod 755 "${stage}/${name}"
mv -f "${stage}/${name}" "${host_dir}/${name}"
