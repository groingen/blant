#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
SIGN_IDENTITY="${BLANT_SIGN_IDENTITY:?Укажите BLANT_SIGN_IDENTITY — сертификат Apple Development для приложения и виджетов}"
DEST="${1:-$ROOT/dist}"
APP="$DEST/blant.app"
"$ROOT/build-core.sh"
# Xcode supplies the extension entry point and complete bundle metadata.
xcodebuild -quiet -project "$ROOT/Briefing.xcodeproj" -scheme Briefing -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$ROOT/.build/Distribution" CODE_SIGNING_ALLOWED=NO build
mkdir -p "$DEST"
ditto "$ROOT/.build/Distribution/Build/Products/Release/blant.app" "$APP"
codesign --force --sign "$SIGN_IDENTITY" --entitlements "$ROOT/Config/Widgets.entitlements" "$APP/Contents/PlugIns/BriefingWidgets.appex"
codesign --force --sign "$SIGN_IDENTITY" --entitlements "$ROOT/Config/App.entitlements" --identifier ru.briefing.desktop "$APP"
codesign --verify --deep --strict "$APP"
print "Собрано: $APP"
