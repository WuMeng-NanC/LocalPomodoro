#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p '.build/module-cache' '交付'
stage=$(mktemp -d "$PWD/.build/release.XXXXXX")
trap '[[ -z "$stage" ]] || /bin/rm -rf -- "$stage"' EXIT
bundle="$stage/本地番茄钟.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
sources=(Sources/**/*.swift(N))
if (( ${#sources} == 0 )); then
    print -u2 'Sources 目录没有 Swift 源文件。'
    exit 1
fi
# The CLT distribution of SDK 27 omits SwiftUI macro plug-ins. SDK 26 builds the
# same macOS 13 deployment target with the system framework interfaces.
sdk=$(xcrun --show-sdk-path)
sdk26="${sdk:h}/MacOSX26.sdk"
if [[ -d "$sdk26" ]]; then
    sdk="$sdk26"
fi
xcrun swiftc -sdk "$sdk" -swift-version 5 -target arm64-apple-macosx13.0 -Osize -whole-module-optimization \
    -module-cache-path "$PWD/.build/module-cache" -module-name LocalPomodoro \
    -Xlinker -dead_strip "${sources[@]}" -lsqlite3 -o "$bundle/Contents/MacOS/LocalPomodoro"
/usr/bin/strip -x "$bundle/Contents/MacOS/LocalPomodoro"
cp Resources/Info.plist "$bundle/Contents/"
cp Resources/{AppIcon.icns,StudyEnded.wav,RestEnded.wav,TomatoGuard.svg} "$bundle/Contents/Resources/"
/usr/bin/plutil -lint "$bundle/Contents/Info.plist"
/usr/bin/codesign --force --sign - --options runtime --timestamp=none "$bundle"
/usr/bin/codesign --verify --strict --deep "$bundle"
# Stage and verify before touching the existing release. Keep the previous copy if replacement fails.
destination="$PWD/交付/本地番茄钟.app"
if [[ -e "$destination" ]]; then
    mv "$destination" "$stage/previous.app"
    if ! mv "$bundle" "$destination"; then
        mv "$stage/previous.app" "$destination"
        exit 1
    fi
else
    mv "$bundle" "$destination"
fi
/usr/bin/codesign --verify --strict --deep "$destination"
/usr/bin/file "$destination/Contents/MacOS/LocalPomodoro"
print -r -- "$destination"
