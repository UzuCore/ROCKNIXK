#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later

armsx2_lsfg_refresh_rate() {
  local rate
  rate=
  if command -v kscreen-doctor >/dev/null && command -v jq >/dev/null; then
    rate=$(kscreen-doctor -j 2>/dev/null | jq -er '
      [.outputs[] | select(.connected != false and .enabled == true)] as $active
      | ($active | if length == 1 then .[0]
        else map(select(.primary == true or .priority == 1))
          | if length == 1 then .[0] else empty end end) as $out
      | $out.modes[] | select((.id | tostring) == ($out.currentModeId | tostring))
      | .refreshRate | select(type == "number") | round
    ' 2>/dev/null) || rate=
  fi
  if [ -z "$rate" ] && command -v wlr-randr >/dev/null; then
    rate=$(wlr-randr 2>/dev/null | awk '
      /Hz/ && /current/ {
        for (i=2; i<=NF; ++i) if ($i=="Hz" && $(i-1) ~ /^[0-9]+(\.[0-9]+)?$/) {
          rate=$(i-1); ++count; break
        }
      }
      END { if (count==1) printf "%d\n", rate+0.5 }')
  fi
  case "$rate" in ''|*[!0-9]*) return 1 ;; esac
  [ "$rate" -ge 24 ] && [ "$rate" -le 360 ] || return 1
  printf '%s\n' "$rate"
}

armsx2_lsfg_configure() {
  local ini="$1" dll="$2" requested="$3" multiplier="$4" flow="$5" target="$6" performance="$7"
  local enabled=false renderer tmp
  case "$multiplier" in 2|3|4) ;; *) multiplier=2 ;; esac
  case "$flow" in
    0.75|75) flow=75 ;; 0.50|50) flow=50 ;; 0.30|30) flow=30 ;; 0.25|25) flow=25 ;; *) flow=100 ;;
  esac
  case "$performance" in 0) performance=false ;; *) performance=true ;; esac
  [ -f "$ini" ] || return 1
  if [ "$requested" = 1 ]; then
    renderer=$(awk '
      /^\[/ { gs=($0 ~ /^\[EmuCore\/GS\][[:space:]]*$/) }
      gs && /^[[:space:]]*Renderer[[:space:]]*=/ { print $NF; exit }
    ' "$ini")
    if [ ! -f "$dll" ] || [ ! -r "$dll" ] || [ ! -s "$dll" ]; then
      echo "ARMSX2 LSFG: missing or unreadable $dll" >&2
    elif [ "$renderer" != 14 ]; then
      echo "ARMSX2 LSFG: select the Vulkan renderer in ES" >&2
    else
      enabled=true
    fi
  fi
  if [ "$enabled" = true ]; then
    case "$target" in
      ''|auto)
        if ! target=$(armsx2_lsfg_refresh_rate); then
          target=0
          echo "ARMSX2 LSFG: display refresh unknown, using fixed multiplier" >&2
        fi
        ;;
      0|60|90|120) ;;
      *) target=0 ;;
    esac
  else
    target=0
  fi

  tmp=$(mktemp "${ini}.lsfg.XXXXXX") || return 1
  if ! cp -p -- "$ini" "$tmp" || ! awk -v enabled="$enabled" -v dll="$dll" -v mult="$multiplier" \
      -v perf="$performance" -v flow="$flow" -v target="$target" '
      BEGIN {
        keys[1]="LsfgEnabled"; values[keys[1]]=enabled; count=1
        if (enabled=="true") {
          keys[2]="LsfgMultiplier"; values[keys[2]]=mult
          keys[3]="LsfgDllPath"; values[keys[3]]=dll
          keys[4]="LsfgPerformance"; values[keys[4]]=perf
          keys[5]="LsfgFlowScale"; values[keys[5]]=flow
          keys[6]="LsfgTargetRate"; values[keys[6]]=target
          count=6
        }
      }
      function finish( i, key) {
        for (i=1; i<=count; ++i) { key=keys[i]; if (!seen[key]) print key " = " values[key] }
      }
      /^\[/ {
        if (gs) finish()
        gs=($0 ~ /^\[EmuCore\/GS\][[:space:]]*$/)
        if (gs) { in_file=1; for (key in seen) delete seen[key] }
      }
      gs && index($0,"=") {
        key=substr($0,1,index($0,"=")-1)
        gsub(/^[[:space:]]+|[[:space:]]+$/,"",key)
        if (key in values) {
          if (!seen[key]++) print key " = " values[key]
          next
        }
      }
      { print }
      END {
        if (gs) finish()
        else if (!in_file) { print ""; print "[EmuCore/GS]"; finish() }
      }
    ' "$ini" >"$tmp" || ! mv -f -- "$tmp" "$ini"; then
    rm -f -- "$tmp"
    return 1
  fi
  if [ "$enabled" = true ]; then
    export DISABLE_LSFGVK=1
    unset LSFGVK_ENV LSFGVK_DLL_PATH LSFGVK_MULTIPLIER LSFGVK_FLOW_SCALE LSFGVK_PERFORMANCE_MODE LSFGVK_PACING
  fi
}
