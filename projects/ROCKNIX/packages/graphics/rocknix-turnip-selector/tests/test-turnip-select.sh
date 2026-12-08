#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SELECTOR="$ROOT/sources/bin/turnip-select"
ENV_SCRIPT="$ROOT/sources/share/turnip-env.sh"
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT HUP INT TERM

mkdir -p "$TEMP/config" "$TEMP/drivers/rocknix" "$TEMP/drivers/elite" "$TEMP/drivers/armsx2"
for driver in rocknix elite armsx2; do
  printf 'test' > "$TEMP/drivers/$driver/libvulkan_freedreno.so"
  printf '{}\n' > "$TEMP/drivers/$driver/freedreno_icd.aarch64.json"
done

export TURNIP_SELECTION_DIR="$TEMP/config"
export TURNIP_DRIVER_ROOT="$TEMP/drivers"

sh "$SELECTOR" set rpcs3 elite >/dev/null
[ "$(sh "$SELECTOR" get rpcs3)" = elite ]

sh "$SELECTOR" run elite -- env |
  grep -Fq "VK_DRIVER_FILES=$TEMP/drivers/elite/freedreno_icd.aarch64.json"

. "$ENV_SCRIPT"
rocknix_turnip_apply rpcs3
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/elite/freedreno_icd.aarch64.json" ]

sh "$SELECTOR" set rpcs3 rocknix >/dev/null
rocknix_turnip_apply rpcs3
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/rocknix/freedreno_icd.aarch64.json" ]

sh "$SELECTOR" set steam elite >/dev/null
[ "$(sh "$SELECTOR" get steam)" = elite ]
rocknix_turnip_apply steam auto
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/elite/freedreno_icd.aarch64.json" ]
sh "$SELECTOR" reset steam >/dev/null

sh "$SELECTOR" set banananative rocknix >/dev/null
[ "$(sh "$SELECTOR" get banananative)" = rocknix ]
rocknix_turnip_apply banananative auto
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/rocknix/freedreno_icd.aarch64.json" ]
sh "$SELECTOR" reset banananative >/dev/null

rocknix_turnip_apply rpcs3 elite
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/elite/freedreno_icd.aarch64.json" ]
[ "$(sh "$SELECTOR" get rpcs3)" = rocknix ]

rocknix_turnip_apply rpcs3 auto
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/rocknix/freedreno_icd.aarch64.json" ]

rocknix_turnip_apply rpcs3 stock
[ -z "${VK_DRIVER_FILES:-}" ]
[ -z "${VK_ICD_FILENAMES:-}" ]

rocknix_turnip_apply rpcs3 rocknix
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/rocknix/freedreno_icd.aarch64.json" ]

sh "$SELECTOR" set rpcs3 stock 2>/dev/null && exit 1
sh "$SELECTOR" reset rpcs3 >/dev/null
[ "$(sh "$SELECTOR" get rpcs3)" = stock ]

rocknix_turnip_apply rpcs3 auto
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/rocknix/freedreno_icd.aarch64.json" ]

sh "$SELECTOR" set xenia elite >/dev/null
rm "$TEMP/drivers/elite/libvulkan_freedreno.so"
rocknix_turnip_apply xenia elite
[ -z "${VK_DRIVER_FILES:-}" ]

sh "$SELECTOR" set armsx2 armsx2 >/dev/null
[ "$(sh "$SELECTOR" get armsx2)" = armsx2 ]
sh "$SELECTOR" run armsx2 -- env |
  grep -Fq "VK_DRIVER_FILES=$TEMP/drivers/armsx2/freedreno_icd.aarch64.json"
rocknix_turnip_apply rpcs3 armsx2
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/armsx2/freedreno_icd.aarch64.json" ]
[ "$VK_ICD_FILENAMES" = "$VK_DRIVER_FILES" ]
rocknix_turnip_apply armsx2 auto
[ "$VK_DRIVER_FILES" = "$TEMP/drivers/armsx2/freedreno_icd.aarch64.json" ]
rocknix_turnip_apply armsx2 stock
[ -z "${VK_DRIVER_FILES:-}" ]
[ -z "${VK_ICD_FILENAMES:-}" ]
for emulator in peanuts-native hakux sm2-emu lichii hokkaido; do
  sh "$SELECTOR" set "$emulator" armsx2 >/dev/null
  [ "$(sh "$SELECTOR" get "$emulator")" = armsx2 ]
done
for emulator in lichii hokkaido; do
  rocknix_turnip_apply "$emulator" auto
  [ "$VK_DRIVER_FILES" = "$TEMP/drivers/armsx2/freedreno_icd.aarch64.json" ]
  rocknix_turnip_apply "$emulator" rocknix
  [ "$VK_DRIVER_FILES" = "$TEMP/drivers/rocknix/freedreno_icd.aarch64.json" ]
  [ "$(sh "$SELECTOR" get "$emulator")" = armsx2 ]
  rocknix_turnip_apply "$emulator" stock
  [ -z "${VK_DRIVER_FILES:-}" ]
  [ -z "${VK_ICD_FILENAMES:-}" ]
  sh "$SELECTOR" reset "$emulator" >/dev/null
  rocknix_turnip_apply "$emulator" auto
  [ -z "${VK_DRIVER_FILES:-}" ]
done
rm "$TEMP/drivers/armsx2/libvulkan_freedreno.so"
rocknix_turnip_apply rpcs3 armsx2
[ -z "${VK_DRIVER_FILES:-}" ]
sh "$SELECTOR" set bad-app rocknix >/dev/null 2>&1 && exit 1
echo "turnip-select test passed"
