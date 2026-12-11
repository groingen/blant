#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
"$ROOT/build-core.sh"
mkdir -p "$ROOT/.build/module-cache"
xcrun swiftc -Xfrontend -disable-sandbox -swift-version 5 -parse-as-library -module-cache-path "$ROOT/.build/module-cache" "$ROOT/frontend/Sources/Models.swift" "$ROOT/frontend/Sources/WidgetData.swift" "$ROOT/frontend/Sources/Assistant.swift" "$ROOT/frontend/Sources/GoogleAuth.swift" "$ROOT/frontend/Sources/GoogleAPI.swift" "$ROOT/frontend/Sources/Store.swift" "$ROOT/frontend/Sources/Synchronization.swift" "$ROOT/frontend/Sources/Photos.swift" "$ROOT/frontend/Sources/PhotoScrollView.swift" "$ROOT/Tests/Tests.swift" -o "$ROOT/.build/BriefingTests" "$ROOT/.build/libblantcore.a" -lresolv -framework SwiftUI -framework AppKit -framework Network -framework CryptoKit -framework Security
"$ROOT/.build/BriefingTests"
