#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")" && pwd)"
scratch="${EDGEDESK_BUILD_DIR:-$project/.build}"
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

destination="${1:-$project/dist/EdgeDesk.app}"
if [[ "$destination" != *.app ]]; then
    echo '输出目录应以 .app 结尾' >&2
    exit 2
fi
if [[ -d "$destination" ]]; then
    identifier="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$identifier" != local.edgedesk.mac ]]; then
        echo '目标已有其他内容，请选择新的 .app 路径' >&2
        exit 2
    fi
fi
args+=(-Xswiftc -file-prefix-map -Xswiftc "$project=." -Xswiftc -debug-prefix-map -Xswiftc "$scratch=.build")
swift build "${args[@]}" -c release
bin="$(swift build "${args[@]}" -c release --show-bin-path)"
mkdir -p "$destination/Contents/MacOS" "$destination/Contents/Resources"
install -m 755 "$bin/EdgeDesk" "$destination/Contents/MacOS/EdgeDesk"
strip -S "$destination/Contents/MacOS/EdgeDesk"
install -m 644 "$project/Resources/Info.plist" "$destination/Contents/Info.plist"
install -m 644 "$project/Resources/EdgeDesk.icns" "$destination/Contents/Resources/EdgeDesk.icns"
codesign --force --sign - "$destination"
codesign --verify --strict "$destination"
echo "$destination"
