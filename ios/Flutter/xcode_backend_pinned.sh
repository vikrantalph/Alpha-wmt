#!/bin/sh
# Xcode Archive was using a different Flutter than the one that resolved
# this project's packages, so the kernel snapshot compiled 3.50 framework
# code against an older dart:ui. Always use the SDK recorded in package_config.
set -e
CONFIG="${SRCROOT}/../.dart_tool/package_config.json"
if [ -f "$CONFIG" ]; then
  URI=$(awk '
    $0 ~ /"name": "flutter"/ { found = 1; next }
    found && $0 ~ /"rootUri"/ {
      sub(/.*"file:\/\//, "")
      sub(/".*/, "")
      print
      exit
    }
  ' "$CONFIG")
  if [ -n "$URI" ]; then
    FLUTTER_ROOT=$(cd "$URI/../.." && pwd)
    export FLUTTER_ROOT
  fi
fi
if [ -z "$FLUTTER_ROOT" ] || [ ! -x "$FLUTTER_ROOT/bin/flutter" ]; then
  echo "error: Could not resolve the Flutter SDK for this project." >&2
  exit 1
fi
exec /bin/sh "$FLUTTER_ROOT/packages/flutter_tools/bin/xcode_backend.sh" "$@"
