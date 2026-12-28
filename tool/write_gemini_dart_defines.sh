#!/bin/sh
# Writes the Gemini dart-define into a local xcconfig so Xcode Archive can
# compile the key into the app. The key itself stays out of git.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
KEY_FILE="$ROOT/secrets/gemini_api_key"
KEY="${GEMINI_API_KEY:-}"

if [ -z "$KEY" ] && [ -f "$KEY_FILE" ]; then
  KEY=$(tr -d '\n\r' < "$KEY_FILE")
fi

write_xcconfig() {
  dest="$1"
  if [ -z "$KEY" ]; then
    rm -f "$dest"
    return
  fi
  encoded=$(printf 'GEMINI_API_KEY=%s' "$KEY" | base64 | tr -d '\n')
  cat > "$dest" <<EOF
// Generated from secrets/gemini_api_key. Do not commit.
DART_DEFINES=\$(DART_DEFINES),$encoded
EOF
}

mkdir -p "$ROOT/macos/Flutter" "$ROOT/ios/Flutter"
write_xcconfig "$ROOT/macos/Flutter/Gemini.xcconfig"
write_xcconfig "$ROOT/ios/Flutter/Gemini.xcconfig"
