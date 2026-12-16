#!/bin/sh
set -eu

project_directory=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
developer_directory=$(xcode-select -p)
platform_directory="$developer_directory/Platforms/MacOSX.platform/Developer"
mkdir -p /tmp/closure
test_directory=$(mktemp -d "/tmp/closure/hydrate-lyrics-tests.XXXXXX")
trap 'rm -rf "$test_directory"' EXIT

xcrun swiftc \
    -module-cache-path "$test_directory/ModuleCache" \
    -F "$platform_directory/Library/Frameworks" \
    -I "$platform_directory/usr/lib" \
    -L "$platform_directory/usr/lib" \
    -Xlinker -rpath -Xlinker "$platform_directory/Library/Frameworks" \
    -Xlinker -rpath -Xlinker "$platform_directory/usr/lib" \
    "$project_directory/LyricsUI/LyricTimeline.swift" \
    "$project_directory/Tests/LyricTimelineTests.swift" \
    -o "$test_directory/LyricTimelineTests"

"$test_directory/LyricTimelineTests"
