#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
./scripts/lint.sh
swift test --package-path Packages/OobloKit
xcrun swiftc -swift-version 6 -o .build/menu-bar-animation-tests \
    Ooblo/MenuBar/MenuBarController.swift Ooblo/MenuBar/StatusIcon.swift OobloTests/MenuBarAnimationTests.swift
.build/menu-bar-animation-tests
xcodebuild -project Ooblo.xcodeproj -scheme Ooblo -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath .build/DerivedData \
    CODE_SIGNING_ALLOWED=NO build

info=.build/DerivedData/Build/Products/Release/Ooblo.app/Contents/Info.plist
test "$(plutil -extract LSUIElement raw "$info")" = true
