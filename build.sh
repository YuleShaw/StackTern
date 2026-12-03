#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")" && pwd)"
scratch="${STACKTERN_BUILD_DIR:-$project/.build}"
developer="$(xcode-select -p)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
args=(--package-path "$project" --scratch-path "$scratch")

# Some standalone Command Line Tools releases ship a newer SDK than the
# macOS host, with SwiftUI macros only installed by full Xcode.
if [[ "$developer" == */CommandLineTools ]]; then
    host_sdk="$developer/SDKs/MacOSX$(sw_vers -productVersion | cut -d. -f1).sdk"
    if [[ -d "$host_sdk" ]]; then sdk="$host_sdk"; fi
    args+=(--build-system native)
fi
args+=(--sdk "$sdk")

if [[ "${1:-}" == "--test" ]]; then
    frameworks="$developer/Library/Developer/Frameworks"
    testing_plugins="$developer/usr/lib/swift/host/plugins/testing"
    if [[ "$developer" == */CommandLineTools && -d "$testing_plugins" ]]; then
        args+=(--disable-xctest -Xswiftc "-F$frameworks" -Xswiftc -plugin-path -Xswiftc "$testing_plugins"
               -Xlinker "-F$frameworks" -Xlinker -rpath -Xlinker "$frameworks")
    fi
    exec swift test "${args[@]}"
fi

destination="${1:-$project/dist/StackTern.app}"
if [[ "$destination" != *.app ]]; then
    echo '输出目录应以 .app 结尾' >&2
    exit 2
fi
if [[ -d "$destination" ]]; then
    identifier="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$identifier" != local.stacktern.mac ]]; then
        echo '目标已有其他内容，请选择新的 .app 路径' >&2
        exit 2
    fi
fi
args+=(-Xswiftc -file-prefix-map -Xswiftc "$project=." -Xswiftc -debug-prefix-map -Xswiftc "$scratch=.build")
swift build "${args[@]}" -c release
bin="$(swift build "${args[@]}" -c release --show-bin-path)"
mkdir -p "$destination/Contents/MacOS" "$destination/Contents/Resources"
install -m 755 "$bin/StackTern" "$destination/Contents/MacOS/StackTern"
strip -S "$destination/Contents/MacOS/StackTern"
ditto "$bin/StackTern_CloudCore.bundle" "$destination/Contents/Resources/StackTern_CloudCore.bundle"
install -m 644 "$project/Resources/Info.plist" "$destination/Contents/Info.plist"
for language in en zh-Hans; do
    mkdir -p "$destination/Contents/Resources/$language.lproj"
    install -m 644 "$project/Resources/$language.lproj/InfoPlist.strings" "$destination/Contents/Resources/$language.lproj/InfoPlist.strings"
done
install -m 644 "$project/Resources/StackTern.icns" "$destination/Contents/Resources/StackTern.icns"
install -m 644 "$project/Resources/TernTemplate.png" "$destination/Contents/Resources/TernTemplate.png"
codesign --force --sign - "$destination"
codesign --verify --strict "$destination"
echo "$destination"
