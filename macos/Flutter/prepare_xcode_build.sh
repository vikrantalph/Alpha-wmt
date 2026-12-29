#!/bin/sh
set -eu

# Archive from Xcode does not pass --dart-define, so write the local Gemini key
# into Gemini.xcconfig before Flutter compiles the Dart code.
/bin/sh "$PROJECT_DIR/../tool/write_gemini_dart_defines.sh"

# Xcode reads these lists before the Flutter build phase can generate them.
ephemeral_dir="$PROJECT_DIR/Flutter/ephemeral"
mkdir -p "$ephemeral_dir"
for list in FlutterInputs.xcfilelist FlutterOutputs.xcfilelist; do
  if [ ! -e "$ephemeral_dir/$list" ]; then
    : > "$ephemeral_dir/$list"
  fi
done

exec /bin/sh "$PROJECT_DIR/../tool/assemble_with_gemini.sh" "$FLUTTER_ROOT/packages/flutter_tools/bin/macos_assemble.sh" prepare
