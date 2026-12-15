#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
directory=$(mktemp -d /tmp/flowcloud-recording-check.XXXXXX)
trap 'rm -r "$directory"' EXIT
cat ScreenRecorder.swift Tests/recording.swift > "$directory/main.swift"
swiftc -module-cache-path /tmp/flowModules "$directory/main.swift" -o "$directory/check"
"$directory/check" "$directory"
