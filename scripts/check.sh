#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
./scripts/lint.sh
swift test --package-path Packages/OobloKit
kit_build="$(swift build --package-path Packages/OobloKit --show-bin-path)"
xcrun swiftc -swift-version 6 -I "$kit_build/Modules" -o .build/account-settings-tests \
    Ooblo/Platform/KeychainCredentials.swift Ooblo/Platform/SystemNotifications.swift \
    Ooblo/App/ApplicationMenu.swift Ooblo/Settings/AccountSettings.swift OobloTests/AccountSettingsTests.swift \
    "$kit_build"/OobloCore.build/*.swift.o "$kit_build"/OobloGitHub.build/*.swift.o
.build/account-settings-tests
xcrun swiftc -swift-version 6 -o .build/menu-bar-animation-tests \
    Ooblo/MenuBar/MenuBarController.swift Ooblo/MenuBar/StatusIcon.swift OobloTests/MenuBarAnimationTests.swift
.build/menu-bar-animation-tests
xcodebuild -project Ooblo.xcodeproj -scheme Ooblo -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath .build/DerivedData \
    CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO build

app=.build/DerivedData/Build/Products/Release/Ooblo.app
info="$app/Contents/Info.plist"
test "$(plutil -extract LSUIElement raw "$info")" = true
test "$(plutil -extract LSMinimumSystemVersion raw "$info")" = 14.0
xcrun lipo "$app/Contents/MacOS/Ooblo" -verify_arch arm64 x86_64
