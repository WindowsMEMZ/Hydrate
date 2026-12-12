#!/bin/sh
set -eu

project_directory=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
developer_directory=$(xcode-select -p)
platform_directory="$developer_directory/Platforms/MacOSX.platform/Developer"
test_directory=$(mktemp -d "${TMPDIR:-/tmp}/hydrate-queue-tests.XXXXXX")
trap 'rm -rf "$test_directory"' EXIT

xcrun swiftc \
    -module-cache-path "$test_directory/ModuleCache" \
    -F "$platform_directory/Library/Frameworks" \
    -I "$platform_directory/usr/lib" \
    -L "$platform_directory/usr/lib" \
    -Xlinker -rpath -Xlinker "$platform_directory/Library/Frameworks" \
    -Xlinker -rpath -Xlinker "$platform_directory/usr/lib" \
    "$project_directory/Hydrate/Core/PlaybackQueue.swift" \
    "$project_directory/Tests/PlaybackQueueTests.swift" \
    -o "$test_directory/PlaybackQueueTests"

"$test_directory/PlaybackQueueTests"
