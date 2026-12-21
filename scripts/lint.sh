#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

# Include new source files locally, but skip deleted files and ignored build output.
files=()
while IFS= read -r -d '' file; do
    if [[ -f "$file" ]]; then
        files+=("./$file")
    fi
done < <(git ls-files -z --cached --others --exclude-standard -- '*.swift')

xcrun swift-format lint --strict --configuration .swift-format "${files[@]}"

# Use the same portable SwiftLint release locally and in CI.
version=0.65.1
sha256=c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0
tools=".build/tools/swiftlint-$version"
if [[ ! -x "$tools/swiftlint" ]]; then
    mkdir -p "$tools"
    archive="$tools/portable_swiftlint.zip"
    curl -fsSL --retry 3 "https://github.com/realm/SwiftLint/releases/download/$version/portable_swiftlint.zip" \
        -o "$archive"
    echo "$sha256  $archive" | shasum -a 256 -c -
    unzip -qo "$archive" swiftlint -d "$tools"
fi
"$tools/swiftlint" lint --strict --config .swiftlint.yml "${files[@]}"
