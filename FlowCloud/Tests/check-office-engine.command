#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -r "$d"' EXIT
export PYTHONPATH="$HOME/Library/Application Support/FlowCloud/ConversionPython"
export PYTHONNOUSERSITE=1
export PYTHONDONTWRITEBYTECODE=1
FLOWCLOUD_EXAMPLES="$d/examples.zip" /usr/bin/python3 Tests/office_conversion.py
unzip -q "$d/examples.zip" -d "$d/fixtures"
export FLOWCLOUD_OFFICE_WORKER="$PWD/OfficeConversion/worker.py"
export FLOWCLOUD_OFFICE_MODULES="$PYTHONPATH"
swiftc -module-cache-path /tmp/flowModules -O ConversionEngine.swift Tests/office-engine.swift -o "$d/check"
"$d/check" "$d/fixtures"
