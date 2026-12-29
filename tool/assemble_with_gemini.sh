#!/bin/sh
# Injects the local Gemini key into DART_DEFINES, then runs the Flutter assemble
# command Xcode would have run. Archive does not pass --dart-define itself.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
/bin/sh "$ROOT/tool/write_gemini_dart_defines.sh"

KEY="${GEMINI_API_KEY:-}"
if [ -z "$KEY" ] && [ -f "$ROOT/secrets/gemini_api_key" ]; then
  KEY=$(tr -d '\n\r' < "$ROOT/secrets/gemini_api_key")
fi

CLEAN=""
OLDIFS=$IFS
IFS=,
for part in ${DART_DEFINES:-}; do
  [ -n "$part" ] || continue
  if [ -n "$CLEAN" ]; then
    CLEAN="$CLEAN,$part"
  else
    CLEAN="$part"
  fi
done
IFS=$OLDIFS

if [ -n "$KEY" ]; then
  ENCODED=$(printf 'GEMINI_API_KEY=%s' "$KEY" | base64 | tr -d '\n')
  case ",$CLEAN," in
    *,"$ENCODED",*) ;;
    *)
      if [ -n "$CLEAN" ]; then
        CLEAN="$CLEAN,$ENCODED"
      else
        CLEAN="$ENCODED"
      fi
      ;;
  esac
fi

export DART_DEFINES="$CLEAN"

if [ "$#" -eq 0 ]; then
  echo "error: assemble_with_gemini.sh needs the Flutter assemble command." >&2
  exit 1
fi

exec "$@"
