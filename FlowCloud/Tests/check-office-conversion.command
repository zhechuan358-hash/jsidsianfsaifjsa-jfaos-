#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export PYTHONPATH="$HOME/Library/Application Support/FlowCloud/ConversionPython"
export PYTHONNOUSERSITE=1
export PYTHONDONTWRITEBYTECODE=1
/usr/bin/python3 Tests/office_conversion.py
