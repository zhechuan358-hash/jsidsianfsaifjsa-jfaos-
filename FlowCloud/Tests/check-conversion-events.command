#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
directory=$(mktemp -d /tmp/flowcloud-conversion-events.XXXXXX)
trap 'rm -r "$directory"' EXIT
export FLOWCLOUD_COMPRESSION_WORKER="$PWD/OfficeConversion/compress.py"
export FLOWCLOUD_OFFICE_MODULES="$HOME/Library/Application Support/FlowCloud/ConversionPython"
sed '/^let conversionStore=ConversionStore()/,$d' Conversion.swift > "$directory/Conversion.swift"
swiftc -module-cache-path /tmp/flowModules ConversionEngine.swift CompressionEngine.swift "$directory/Conversion.swift" Tests/conversion-events.swift -o "$directory/check"
"$directory/check" "$directory"
