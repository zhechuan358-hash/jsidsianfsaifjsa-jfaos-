#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export PYTHONPATH="$HOME/Library/Application Support/FlowCloud/ConversionPython"
export PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1
export FLOWCLOUD_COMPRESSION_WORKER="$PWD/OfficeConversion/compress.py"
export FLOWCLOUD_OFFICE_MODULES="$PYTHONPATH"
/usr/bin/python3 Tests/check-compression.py
directory=$(mktemp -d)
trap 'rm -r "$directory"' EXIT
swiftc -module-cache-path /tmp/flowModules ConversionEngine.swift CompressionEngine.swift Tests/compression.swift -o "$directory/check"
"$directory/check"
