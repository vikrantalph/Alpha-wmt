
#!/bin/bash

APP_NAME="The Alpha Agency"
APP_PATH="build/macos/Build/Products/Release/$APP_NAME.app"
DMG_FOLDER="dmg_folder"
DMG_NAME="$APP_NAME.dmg"

echo "Building $APP_NAME..."

flutter clean
flutter pub get
flutter build macos --release || exit 1

if [ ! -d "$APP_PATH" ]; then
    echo "Error: Application not found!"
    exit 1
fi

echo "Preparing DMG installer..."

rm -rf "$DMG_FOLDER"
mkdir -p "$DMG_FOLDER"

cp -R "$APP_PATH" "$DMG_FOLDER/"

ln -s /Applications "$DMG_FOLDER/Applications"

echo "Creating DMG..."

rm -f "$DMG_NAME"

hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_FOLDER" \
    -ov \
    -format UDZO \
    "$DMG_NAME"

echo "================================"
echo "DMG created successfully!"
echo "$DMG_NAME"
echo "================================"
