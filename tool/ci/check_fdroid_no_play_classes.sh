#!/usr/bin/env bash
# Fail if an F-Droid APK defines any class in com.google.android.play.
#
# The fdroid flavor must stay free of Google Play libraries, including the
# Play Age Signals artifact that only the play flavor depends on. This lists
# defined DEX classes (not mere type references) and exits non-zero when any
# Lcom/google/android/play/ class is present.
#
# Usage: check_fdroid_no_play_classes.sh <apk>
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <apk>" >&2
  exit 2
fi

APK="$1"
if [ ! -f "$APK" ]; then
  echo "APK not found: $APK" >&2
  exit 2
fi

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

unzip -q "$APK" -d "$WORKDIR"

shopt -s nullglob
DEX_FILES=("$WORKDIR"/classes*.dex)
if [ "${#DEX_FILES[@]}" -eq 0 ]; then
  echo "no classes*.dex in $APK" >&2
  exit 1
fi

find_dexdump() {
  if command -v dexdump >/dev/null 2>&1; then
    command -v dexdump
    return
  fi
  local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
  if [ -n "$sdk" ] && [ -d "$sdk/build-tools" ]; then
    local candidate
    candidate="$(find "$sdk/build-tools" -type f -name dexdump | sort | tail -n 1)"
    if [ -n "$candidate" ]; then
      echo "$candidate"
      return
    fi
  fi
  return 1
}

DEFINED_LIST="$WORKDIR/defined-classes.txt"
: > "$DEFINED_LIST"

if DEXDUMP="$(find_dexdump)"; then
  for dex in "${DEX_FILES[@]}"; do
    "$DEXDUMP" "$dex" | awk -F"'" '/Class descriptor/ { desc=$2; sub(/^L/, "", desc); sub(/;$/, "", desc); print desc }'
  done >> "$DEFINED_LIST"
else
  echo "dexdump not found; refusing to skip the class check" >&2
  exit 1
fi

MATCHES="$(grep -E '^com/google/android/play(/|$)' "$DEFINED_LIST" || true)"
if [ -n "$MATCHES" ]; then
  echo "fdroid APK defines com.google.android.play classes:" >&2
  echo "$MATCHES" >&2
  exit 1
fi

COUNT="$(grep -c . "$DEFINED_LIST" || true)"
echo "fdroid APK class check passed: $COUNT defined classes, zero com.google.android.play"
