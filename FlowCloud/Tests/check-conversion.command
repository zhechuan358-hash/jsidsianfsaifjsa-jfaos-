#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -r "$d"' EXIT
swiftc -module-cache-path /tmp/flowModules -O ConversionEngine.swift Tests/conversion.swift -o "$d/check"
"$d/check"
